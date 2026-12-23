// Gene - Dec, 5, 2026: Shared security helpers for SSRF prevention, bounded JSON parsing,
// HMAC-SHA256 webhook signature verification, rate limiting, and sanitized HTTP 500 errors.
import type { SupabaseClient } from '@supabase/supabase-js';
import { errorResponse } from './cors.ts';

export class HttpSecurityError extends Error {
  readonly status: number;
  constructor(message: string, status = 400) {
    super(message);
    this.status = status;
  }
}

export function timingSafeEqualStr(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  if (ab.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < ab.length; i++) {
    diff |= ab[i] ^ bb[i];
  }
  return diff === 0;
}

// Gene - Dec, 23, 2026: block IPv6-mapped IPv4, link-local, metadata, reserved IPv4, and check CIDR allowlists
function isPrivateOrBlockedHost(hostname: string): boolean {
  const h = hostname.trim().toLowerCase().replace(/^\[|\]$/g, '');
  if (!h) return true;
  if (
    h === 'localhost' ||
    h.endsWith('.localhost') ||
    h.endsWith('.local') ||
    h.endsWith('.internal') ||
    h === 'metadata' ||
    h === 'metadata.google.internal' ||
    h === '0.0.0.0' ||
    h === '::' ||
    h === '::1'
  ) {
    return true;
  }

  // IPv4 private, loopback, link-local, carrier-grade NAT, benchmark, and reserved ranges
  const ipv4Match = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(h);
  if (ipv4Match) {
    const a = Number(ipv4Match[1]);
    const b = Number(ipv4Match[2]);
    const c = Number(ipv4Match[3]);
    const d = Number(ipv4Match[4]);
    if (a > 255 || b > 255 || c > 255 || d > 255) return true;
    if (a === 10 || a === 127 || a === 0 || a >= 224) return true;
    if (a === 169 && b === 254) return true;
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 198 && (b === 18 || b === 19)) return true;
    if (a === 100 && b >= 64 && b <= 127) return true;
  }

  // Block IPv6-mapped IPv4, ULA, link-local fe80::/10, and multicast ff00::/8
  if (
    h.startsWith('::ffff:') ||
    h.startsWith('0:0:0:0:0:ffff:') ||
    h.startsWith('fc') ||
    h.startsWith('fd') ||
    /^fe[89ab][0-9a-f]:/i.test(h) ||
    h.startsWith('ff')
  ) {
    return true;
  }
  return false;
}

function ipv4ToInt(ip: string): number | null {
  const m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(ip.trim());
  if (!m) return null;
  const parts = [Number(m[1]), Number(m[2]), Number(m[3]), Number(m[4])];
  if (parts.some((p) => p < 0 || p > 255)) return null;
  return (((parts[0] << 24) >>> 0) + (parts[1] << 16) + (parts[2] << 8) + parts[3]) >>> 0;
}

export function isIpAllowedByCidrs(
  clientIp: string,
  allowedCidrs: string[],
): boolean {
  const rules = allowedCidrs.map((c) => c.trim()).filter(Boolean);
  if (rules.length === 0) return true;
  const ip = clientIp.trim().toLowerCase();
  if (!ip) return false;
  const ipInt = ipv4ToInt(ip);

  for (const rule of rules) {
    const cleanRule = rule.toLowerCase();
    if (!cleanRule.includes('/')) {
      if (ip === cleanRule) return true;
      continue;
    }
    const [baseIp, prefixStr] = cleanRule.split('/');
    const prefix = Number(prefixStr);
    const baseInt = ipv4ToInt(baseIp ?? '');
    if (
      ipInt !== null &&
      baseInt !== null &&
      Number.isInteger(prefix) &&
      prefix >= 0 &&
      prefix <= 32
    ) {
      const mask = prefix === 0 ? 0 : ((0xffffffff << (32 - prefix)) >>> 0);
      if ((ipInt & mask) === (baseInt & mask)) return true;
    }
  }
  return false;
}

/*
function isPrivateOrBlockedHost(hostname: string): boolean {
  const h = hostname.trim().toLowerCase().replace(/^\[|\]$/g, '');
  if (!h) return true;
  if (
    h === 'localhost' ||
    h.endsWith('.localhost') ||
    h.endsWith('.local') ||
    h.endsWith('.internal') ||
    h === '0.0.0.0' ||
    h === '::' ||
    h === '::1'
  ) {
    return true;
  }

  // IPv4 private, loopback, link-local, carrier-grade NAT checks
  const ipv4Match = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(h);
  if (ipv4Match) {
    const a = Number(ipv4Match[1]);
    const b = Number(ipv4Match[2]);
    if (a === 10 || a === 127 || a === 0) return true;
    if (a === 169 && b === 254) return true;
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 192 && b === 168) return true;
    if (a === 100 && b >= 64 && b <= 127) return true;
  }

  // IPv6 ULA / link-local
  if (h.startsWith('fc') || h.startsWith('fd') || h.startsWith('fe80:')) {
    return true;
  }
  return false;
}
*/

export function assertSafeOutboundUrl(
  rawUrl: string,
  options?: { allowBirOnly?: boolean },
): URL {
  let parsed: URL;
  try {
    parsed = new URL(rawUrl.trim());
  } catch {
    throw new HttpSecurityError('Invalid outbound URL format.', 400);
  }

  if (parsed.protocol !== 'https:') {
    throw new HttpSecurityError(
      'Outbound URLs must use HTTPS.',
      400,
    );
  }
  if (parsed.username || parsed.password) {
    throw new HttpSecurityError(
      'Outbound URLs must not contain embedded credentials.',
      400,
    );
  }
  if (isPrivateOrBlockedHost(parsed.hostname)) {
    throw new HttpSecurityError(
      `Blocked outbound host (${parsed.hostname}) for SSRF protection.`,
      400,
    );
  }
  if (options?.allowBirOnly) {
    const host = parsed.hostname.toLowerCase();
    if (host !== 'bir.gov.ph' && !host.endsWith('.bir.gov.ph')) {
      throw new HttpSecurityError(
        `Direct BIR transmission host must be *.bir.gov.ph (got ${host}).`,
        400,
      );
    }
  }
  return parsed;
}

export async function readBoundedJsonBody(
  req: Request,
  maxBytes = 2 * 1024 * 1024,
): Promise<{ rawText: string; body: Record<string, unknown> }> {
  const contentLength = Number(req.headers.get('content-length') ?? '0');
  if (Number.isFinite(contentLength) && contentLength > maxBytes) {
    throw new HttpSecurityError(
      `Request body exceeds ${maxBytes} byte limit.`,
      413,
    );
  }

  const rawText = await req.text();
  const byteLen = new TextEncoder().encode(rawText).byteLength;
  if (byteLen > maxBytes) {
    throw new HttpSecurityError(
      `Request body exceeds ${maxBytes} byte limit.`,
      413,
    );
  }

  if (!rawText.trim()) {
    return { rawText: '', body: {} };
  }

  try {
    const parsed = JSON.parse(rawText);
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
      return { rawText, body: parsed as Record<string, unknown> };
    }
    return { rawText, body: { payload: parsed } };
  } catch {
    throw new HttpSecurityError('Invalid JSON request payload.', 400);
  }
}

async function importHmacKey(secret: string): Promise<CryptoKey> {
  return await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secret).buffer,
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
}

export async function computeHmacSha256Hex(
  secret: string,
  message: string,
): Promise<string> {
  const key = await importHmacKey(secret);
  const sig = await crypto.subtle.sign(
    'HMAC',
    key,
    new TextEncoder().encode(message).buffer,
  );
  return Array.from(new Uint8Array(sig))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export async function computeHmacSha256Base64(
  secret: string,
  message: string,
): Promise<string> {
  const key = await importHmacKey(secret);
  const sig = await crypto.subtle.sign(
    'HMAC',
    key,
    new TextEncoder().encode(message).buffer,
  );
  let binary = '';
  for (const b of new Uint8Array(sig)) {
    binary += String.fromCharCode(b);
  }
  return btoa(binary);
}

export async function verifyInboundWebhookSignature(params: {
  req: Request;
  rawText: string;
  connector: string;
  secret: string;
  required: boolean;
}): Promise<void> {
  const { req, rawText, connector, secret, required } = params;
  const eisSig = req.headers.get('x-eis-signature')?.trim() ?? '';
  const eisTs = req.headers.get('x-eis-timestamp')?.trim() ?? '';
  const xeroSig = req.headers.get('x-xero-signature')?.trim() ?? '';
  const intuitSig = req.headers.get('intuit-signature')?.trim() ?? '';

  const hasAnySig = Boolean(eisSig || xeroSig || intuitSig);
  if (!hasAnySig) {
    if (required) {
      throw new HttpSecurityError(
        'Missing required webhook HMAC signature header (X-EIS-Signature / X-EIS-Timestamp).',
        401,
      );
    }
    return;
  }

  if (eisSig) {
    if (!eisTs) {
      throw new HttpSecurityError(
        'X-EIS-Timestamp header is required with X-EIS-Signature.',
        401,
      );
    }
    const tsNum = Number(eisTs);
    if (!Number.isFinite(tsNum)) {
      throw new HttpSecurityError('Invalid X-EIS-Timestamp value.', 401);
    }
    // Gene - Dec, 23, 2026: read HMAC clock skew window from EIS_HMAC_CLOCK_SKEW_SEC
    const envSkew = Number(Deno.env.get('EIS_HMAC_CLOCK_SKEW_SEC') ?? '300');
    const maxSkewSec = Number.isFinite(envSkew)
      ? Math.max(30, Math.min(900, Math.trunc(envSkew)))
      : 300;
    const nowSec = Math.floor(Date.now() / 1000);
    // if (Math.abs(nowSec - tsNum) > 300) {
    if (Math.abs(nowSec - tsNum) > maxSkewSec) {
      throw new HttpSecurityError(
        `Webhook timestamp outside ${maxSkewSec}-second replay window.`,
        401,
      );
    }
    const expectedHex = await computeHmacSha256Hex(
      secret,
      `${eisTs}.${rawText}`,
    );
    const normalized = eisSig.startsWith('sha256=')
      ? eisSig.slice('sha256='.length).toLowerCase()
      : eisSig.toLowerCase();
    if (!timingSafeEqualStr(normalized, expectedHex)) {
      throw new HttpSecurityError('Invalid X-EIS-Signature.', 401);
    }
    return;
  }

  if (connector === 'xero' && xeroSig) {
    const expectedB64 = await computeHmacSha256Base64(secret, rawText);
    if (!timingSafeEqualStr(xeroSig, expectedB64)) {
      throw new HttpSecurityError('Invalid x-xero-signature.', 401);
    }
    return;
  }

  if (connector === 'quickbooks' && intuitSig) {
    const expectedB64 = await computeHmacSha256Base64(secret, rawText);
    if (!timingSafeEqualStr(intuitSig, expectedB64)) {
      throw new HttpSecurityError('Invalid intuit-signature.', 401);
    }
    return;
  }

  throw new HttpSecurityError('Unsupported webhook signature header.', 401);
}

export async function enforceRateLimit(
  serviceClient: SupabaseClient,
  bucketKey: string,
  limitPerMin = 120,
): Promise<void> {
  const { data, error } = await serviceClient.rpc('check_rate_limit', {
    p_bucket_key: bucketKey,
    p_limit: limitPerMin,
    p_window_seconds: 60,
  });
  if (error) {
    // Log rate-limit check failures server-side without breaking legitimate traffic on transient DB errors.
    console.error('[rate-limit] RPC check failed:', error.message);
    return;
  }
  const result = (data ?? {}) as Record<string, unknown>;
  if (result['allowed'] === false) {
    throw new HttpSecurityError(
      `Rate limit exceeded (${limitPerMin} requests/min). Retry after ${result['resetAt'] ?? '1m'}.`,
      429,
    );
  }
}

export function safeInternalError(err: unknown, context: string): Response {
  const requestId = crypto.randomUUID().slice(0, 8);
  console.error(`[${context}] requestId=${requestId}`, err);
  return errorResponse(
    `Internal server error (ref: ${requestId}). Check Edge Function logs for details.`,
    500,
    { requestId },
  );
}
