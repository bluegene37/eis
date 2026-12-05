# EIS Desktop Accounting & POS Sync Agent

Lightweight local watcher for Philippine clients running **desktop / on-premise** accounting or POS software (QuickBooks Desktop, SAP Business One on-prem, QNE Optimum, Sage/Peachtree, Tally, Yahshua, or local SQL POS) while hosting the EIS Web UI on **Vercel + Supabase Cloud**.

## How It Works

1. The client's desktop accounting app or scheduled export script drops `.csv` or `.json` invoices into a local inbox folder (for example `C:\EIS\inbox`).
2. `eis_sync_agent` watches that folder and pushes each file over HTTPS to `<SUPABASE_URL>/functions/v1/eis-connectors` using a scoped `X-EIS-API-Key` created in the EIS Web UI (**ERP Connectors** tab), deterministic `Idempotency-Key` headers, and optional `X-EIS-Signature` (`HMAC-SHA256`).
3. Successful files move to `processed/` with `<filename>.receipt.json`. Permanent `4xx` schema errors move to `failed/` with `<filename>.error.json`. Temporary network / `5xx` outages stay in the inbox for automatic retry.

## Compile Native Binary (No Dart SDK Needed on Client PC)

```bash
cd tools/eis_sync_agent
dart pub get
# On Windows client target (run on Windows):
dart compile exe bin/eis_sync_agent.dart -o eis_sync_agent.exe
# On macOS / Linux:
dart compile exe bin/eis_sync_agent.dart -o eis_sync_agent
```

## Run on Client Machine

Pass credentials via environment variables (recommended so keys stay out of shell history):

```bash
export EIS_SUPABASE_URL="https://<your-project-ref>.supabase.co"
export EIS_API_KEY="eis_wh_<your-scoped-key>"
export EIS_INBOX_DIR="/path/to/eis-inbox"
export EIS_CONNECTOR="generic_pos"
./eis_sync_agent
```

Or run once in Task Scheduler / cron:

```bash
./eis_sync_agent --once
```
