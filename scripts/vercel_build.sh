#!/usr/bin/env bash
# Gene - Dec, 4, 2026: install Flutter if missing and build Web release bundle for Vercel
set -euo pipefail

FLUTTER_CHANNEL="${FLUTTER_CHANNEL:-stable}"
FLUTTER_DIR="${HOME}/.flutter-sdk"

if ! command -v flutter >/dev/null 2>&1; then
  if [ ! -x "${FLUTTER_DIR}/bin/flutter" ]; then
    echo "Installing Flutter SDK (${FLUTTER_CHANNEL})..."
    rm -rf "${FLUTTER_DIR}"
    git clone --depth 1 -b "${FLUTTER_CHANNEL}" https://github.com/flutter/flutter.git "${FLUTTER_DIR}"
  fi
  export PATH="${FLUTTER_DIR}/bin:${PATH}"
fi

flutter config --enable-web --no-analytics >/dev/null
flutter pub get

CLOUD_ONLY="${EIS_CLOUD_ONLY:-}"
SUPABASE_URL_VAL="${SUPABASE_URL:-}"
SUPABASE_KEY_VAL="${SUPABASE_PUBLISHABLE_KEY:-}"

# if [ "${CLOUD_ONLY}" = "true" ]; then
#   if [ -z "${SUPABASE_URL_VAL}" ] || [ -z "${SUPABASE_KEY_VAL}" ]; then
#     echo "Error: EIS_CLOUD_ONLY=true requires SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY in Vercel Environment Variables." >&2
#     exit 1
#   fi
# fi
# Gene - Dec, 25, 2026: fail production Vercel builds when Supabase env vars are missing instead of shipping Local Engine
VERCEL_ENV_VAL="${VERCEL_ENV:-}"
if [ "${CLOUD_ONLY}" = "true" ] || [ "${VERCEL_ENV_VAL}" = "production" ]; then
  if [ -z "${SUPABASE_URL_VAL}" ] || [ -z "${SUPABASE_KEY_VAL}" ]; then
    echo "Error: Production / EIS_CLOUD_ONLY builds require SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY in Vercel Environment Variables." >&2
    exit 1
  fi
fi

BUILD_ARGS=(build web --release --no-wasm-dry-run)

if [ -n "${SUPABASE_URL_VAL}" ] && [ -n "${SUPABASE_KEY_VAL}" ]; then
  EFFECTIVE_CLOUD_ONLY="${CLOUD_ONLY:-true}"
  BUILD_ARGS+=(
    "--dart-define=SUPABASE_URL=${SUPABASE_URL_VAL}"
    "--dart-define=SUPABASE_PUBLISHABLE_KEY=${SUPABASE_KEY_VAL}"
    "--dart-define=EIS_CLOUD_ONLY=${EFFECTIVE_CLOUD_ONLY}"
  )
  echo "Building Flutter Web release with Supabase Cloud config (EIS_CLOUD_ONLY=${EFFECTIVE_CLOUD_ONLY})."
else
  echo "Warning: SUPABASE_URL or SUPABASE_PUBLISHABLE_KEY is not set; building default Local Engine Web bundle."
fi

flutter "${BUILD_ARGS[@]}"
