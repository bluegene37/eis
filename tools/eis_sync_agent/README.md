# EIS Desktop Accounting & POS Sync Agent

Lightweight local watcher for Philippine clients running **desktop / on-premise** accounting or POS software (QuickBooks Desktop, SAP Business One on-prem, QNE Optimum, Sage/Peachtree, Tally, Yahshua, or local SQL POS) while hosting the EIS Web UI on **Vercel + Supabase Cloud**.

## How It Works

1. The client's desktop accounting app or scheduled export script drops `.csv` or `.json` invoices into a local inbox folder (for example `C:\EIS\inbox`).
2. `eis_sync_agent` watches that folder and pushes each file over HTTPS to `<SUPABASE_URL>/functions/v1/eis-connectors` using a scoped `X-EIS-API-Key` created in the EIS Web UI (**ERP Connectors** tab), deterministic `Idempotency-Key` headers, and optional `X-EIS-Signature` (`HMAC-SHA256`).
3. Successful files move to `processed/` with `<filename>.receipt.json`. Permanent `4xx` schema errors move to `failed/` with `<filename>.error.json`. Temporary network / `5xx` outages stay in the inbox for automatic retry with exponential backoff until `--max-retries` is reached, then move to `failed/` with an `.error.json` sidecar.
4. Temp and in-progress files (`.tmp`, `.part`, `.crdownload`, `.partial`, `~$*`, and dot-files) are ignored, and eligible files must pass a stability check (`--settle-ms`, default `300` ms) before upload.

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
export EIS_SUPABASE_URL="https://<YOUR_PROJECT_REF>.supabase.co"
export EIS_API_KEY="<YOUR_EIS_API_KEY>"
export EIS_INBOX_DIR="/opt/eis/inbox"
export EIS_CONNECTOR="generic_pos"
./eis_sync_agent
```

Verify configuration, HTTPS rules, and directory write permissions before starting the service:

```bash
./eis_sync_agent --check
```

Or run once in Task Scheduler / cron:

```bash
./eis_sync_agent --once
```

## CLI Flags & Environment Variables

- `--url` / `EIS_SUPABASE_URL`: Cloud EIS Supabase project URL (`https://` required for remote hosts unless `--allow-insecure-http` is set).
- `--api-key` / `EIS_API_KEY`: Scoped `X-EIS-API-Key` created in the EIS Web UI.
- `--inbox` / `EIS_INBOX_DIR`: Local folder to watch (for example `C:\EIS\inbox` or `/opt/eis/inbox`).
- `--connector` / `EIS_CONNECTOR`: Connector action (`generic_pos`, `sap_b1`, `qne`, `zoho_books`, `csv`, etc.).
- `--taxpayer-id` / `EIS_TAXPAYER_ID`: Optional taxpayer UUID fallback.
- `--hmac-secret` / `EIS_HMAC_SECRET`: Optional HMAC-SHA256 signing secret (`X-EIS-Signature`).
- `--interval` / `EIS_POLL_SECONDS`: Poll interval in seconds (default `5`, minimum `1`).
- `--max-retries` / `EIS_MAX_RETRIES`: Max transient retry attempts before moving a file to `failed/` (default `5`, minimum `1`).
- `--settle-ms` / `EIS_SETTLE_MS`: Wait window in milliseconds to confirm file size and modified time stopped changing before upload (default `300`, minimum `0`).
- `--log-file` / `EIS_LOG_FILE`: Optional persistent log file path.
- `--check`: Runs preflight checks (config, HTTPS rule, and read/write check on `inbox/`, `processed/`, and `failed/`), prints a JSON readiness summary, and exits `0` without uploading files.
- `--once`: Processes pending files once and exits.

## OS Service Templates

### macOS (`launchd`)

1. Copy the compiled `eis_sync_agent` binary to `/opt/eis/bin/eis_sync_agent` and create `/opt/eis/inbox` and `/opt/eis/logs`.
2. Copy `deploy/com.eis.sync-agent.plist` to `/Library/LaunchDaemons/com.eis.sync-agent.plist` (or `~/Library/LaunchAgents/com.eis.sync-agent.plist` for a user session) and replace `<YOUR_PROJECT_REF>`, `<YOUR_EIS_API_KEY>`, `<YOUR_TAXPAYER_ID>`, and `<YOUR_HMAC_SECRET>`.
3. Test readiness first, then load the service:

```bash
/opt/eis/bin/eis_sync_agent --check
sudo launchctl bootstrap system /Library/LaunchDaemons/com.eis.sync-agent.plist
```

### Windows (Scheduled Task)

Run PowerShell as Administrator after placing `eis_sync_agent.exe` at `C:\EIS\bin\eis_sync_agent.exe`:

```powershell
.\deploy\install-windows-task.ps1 `
  -SupabaseUrl "https://<YOUR_PROJECT_REF>.supabase.co" `
  -ApiKey "<YOUR_EIS_API_KEY>" `
  -InboxDir "C:\EIS\inbox" `
  -Connector "generic_pos" `
  -HmacSecret "<YOUR_HMAC_SECRET>" `
  -MaxRetries 5 `
  -SettleMs 300
```

The script checks parameters for unreplaced placeholders, runs `eis_sync_agent.exe --check`, stores credentials in Machine environment variables instead of task arguments, and registers `EIS-Sync-Agent` to run at startup with automatic restarts.
