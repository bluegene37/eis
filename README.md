<!-- Gene - Nov, 24, 2026: Updated README for Flutter + Supabase backend migration (retaining legacy Serverpod README archived in HTML comments below). -->
# EIS — Philippine Accounting Integration & BIR Electronic Invoicing System

> **Flutter + Supabase Platform** — Universal **BIR Electronic Invoicing System (EIS v2.01)** Middleware, **Computerized Accounting System (CAS)** Compliance Hub, and **Multi-Platform Invoicing/POS UI** supporting **Embedded Local Engine**, **Supabase** (Cloud or Self-Hosted PostgreSQL + Auth/RBAC + Edge Functions), and **Remote REST** execution modes.

**Repository:** `https://github.com/bluegene37/eis.git`

---

## Key Capabilities & BIR Regulatory Coverage

| Standard / Regulation | Implemented Coverage |
| :--- | :--- |
| **BIR EIS JSON Schema v2.01** (`RR 11-2025` / `RR 26-2025`) | `CAS` and `CRM/POS` schema profiles, 24-character `EisUniqueId` (`YYYYMMDD` + 8-char `EisCertId` + 8-digit atomic gapless sequence via Postgres row locking), Seller/Buyer TIN & 4-digit `BranchCd` validation, and `ACK-200` / `SYN004` / `VAL001` / `DUP001` / `SEC001` handling |
| **EOPT Act** (`RA 11976` & `RR No. 7-2024`) | Sales Invoice (`01`), Service Invoice (`02`), Credit Memo (`03`, `CorrYN = "Y"`), Debit Memo (`04`); exact integer-centavo 12% `VATABLE`, `VAT_EXEMPT` (including Senior Citizen & PWD 20% statutory discounts), and `ZERO_RATED` breakdowns; B2B buyer TIN validation |
<!--
Gene - Dec, 30, 2026: expanded Key Capabilities table for FX/FWT/settlements/COA/period close, PDF 1.4 exports, Web localStorage + Offline Outbox, Catalog + 3-Way Recon + ERP Pull:
| **Withholding Tax / CWT** (`RR No. 6-2026`) | Built-in BIR ATC catalog (`WI010`, `WI011`, `WC010`, `WC011`, `WI158`, `WC158`, `WI160`, `WC160`, `WC100`), line-item & invoice net payable math, and **BIR Form 2307** certificate generation |
| **BIR CAS Books of Accounts** (`RR No. 9-2009` & `PFRS`) | Automatic balanced double-entry posting (`numeric(18,2)`) across all **6 Mandatory Books**: `GJ`, `GL`, `SJ`, `PJ`, `CRJ`, and `CDJ`, backed by PostgreSQL append-only immutability triggers (`BEFORE UPDATE OR DELETE`) |
| **Statutory Exports & Annex B** (`RMC 5-2021` / `RMO 9-2021`) | BIR RELIEF **SLSP**, **SAWT**, **QAP 1601-EQ** `.DAT`/`.CSV`, **BIR Form 2307**, private `eis-exports` Storage archive bucket (10-year retention), and advisory-locked SHA-256 hash-chained **Annex B Immutable Audit Trail** |
-->
| **Withholding Tax (EWT & FWT)** (`RR No. 6-2026`) | Built-in BIR ATC catalog for EWT (`WI010`..`WC160`, account `2120`) and Final Withholding Tax (`WI260`, `WC260`, `WI202`, `WC202`, `WI340`, `WC340`, `WC410`, account `2130`), **BIR Form 2307** (EWT), **BIR Form 2306** (FWT), and annual **1604-E / 1604-F** alphalist `.DAT` exports |
| **Multi-Currency FX, Settlements & Period Close** (`PAS 21` & `PFRS`) | `CurCd`/`FxRate` conversion to PHP centavos, partial/full **CRJ** collections & **CDJ** disbursements with realized FX gain/loss (`4090`/`6090`), 5-bucket **AR/AP Aging**, manual **GJ** journals, custom Chart of Accounts, and fiscal period locks/closing to Retained Earnings (`3020`) |
| **BIR CAS Books & PDF 1.4 Generator** (`RR No. 9-2009` & `PFRS`) | Automatic double-entry posting across all **6 Mandatory Books** (`GJ`, `GL`, `SJ`, `PJ`, `CRJ`, `CDJ`) with PostgreSQL append-only triggers, plus pure-Dart PDF 1.4 vector exports (`pdf_document_writer.dart`, `bir_pdf_templates.dart`) for A4 EOPT invoices, 80mm thermal POS receipts, tax forms, and PFRS statements |
| **Statutory Exports, Offline Outbox & CAS Annex A-F** (`RMC 5-2021` / `RMO 9-2021`) | BIR RELIEF **SLSP**, **SAWT**, **QAP 1601-EQ**, **1604-E/F** `.DAT`/`.CSV`, CAS **Annex A-F** 7-point validator, private `eis-exports` archive, Web `localStorage` persistence, and **Offline POS Outbox** store-and-forward queue |
| **Private Key Vault & Cryptography** | Non-exposed `private.taxpayer_secrets` vault (AES-256-GCM master-key encrypted at rest), per-TIN RSA-2048 keys, **RFC 7515 JWS (`RS256`)**, and **AES-256-GCM** BIR payload envelopes |
| **3-Tier BIR Gateway & 3-Day Queue** | 1) Built-in Spec-Faithful BIR EIS Simulator (`MOCK_BIR_SIMULATOR`), 2) Certification Sandbox (`eis-cert.bir.gov.ph`), 3) Live Production (`eis.bir.gov.ph`) with optional `BIR_EGRESS_PROXY_URL` static-IP routing, plus `pg_cron` 3-calendar-day retry worker (`eis-retry-worker`) |
| **SKU Catalog, 3-Way Recon & ERP Pull** | Taxpayer SKU catalog with default tax/ATC rules, 3-way ERP Control CSV centavo reconciliation (`eis_invoices` vs CAS GL vs ERP register), and active ERP pull + Sync Agent heartbeat |
| **Multi-Tenant Auth & 5-Role RBAC** | Supabase Auth (Email/Password), Row-Level Security (RLS) on every `public` table, and workspace roles: `admin`, `accountant`, `cashier`, `auditor`, `security_officer` |

---

## Architecture & Workspace Structure

```text
eis/                                  # Flutter app root (`name: eis`)
├── pubspec.yaml                      # Root Flutter dependencies (`supabase_flutter`, `pointycastle`, etc.)
├── assets/config.json                # Non-secret Supabase placeholder config
<!-- Gene - Dec, 30, 2026: updated lib/ tree for PDF 1.4 writer/templates, Web localStorage, Offline POS Outbox, settlements, COA/period close, annual returns/FX, and catalog/recon (previous lib/ tree kept below):
├── lib/
│   ├── main.dart                     # 3-mode UI shell (Local / Supabase / REST) + Workspace RBAC dialog
│   ├── core/bir/                     # Embedded pure-Dart BIR EIS v2.01, EOPT, CAS & local JSON fallback
│   ├── models/                       # Compliance models (`ies_models.dart`) + RBAC models (`workspace_models.dart`)
│   ├── screens/                      # 6 compliance workspaces + `supabase_auth_screen.dart`
│   ├── services/                     # `IesApiClient` + `SupabaseEisTransport` (PostgREST + Edge Functions)
│   └── widgets/                      # Shared Soft UI 2.0 Material 3 components
-->
├── lib/
│   ├── main.dart                     # 3-mode UI shell (Local / Supabase / REST) + Offline Outbox chip + RBAC dialog
│   ├── core/bir/                     # Pure-Dart BIR EIS v2.01, FX, CAS, settlements, COA/period close, PDF 1.4 (`pdf_document_writer.dart`, `bir_pdf_templates.dart`), Annex A-F, recon/catalog, `persistence/` (`eis_store_persistence_web.dart`)
│   ├── models/                       # `ies_models.dart`, `middleware_models.dart`, `workspace_models.dart`
│   ├── screens/                      # 6 compliance workspaces + `supabase_auth_screen.dart`
│   ├── services/                     # `IesApiClient`, `OfflinePosOutboxService`, `SupabaseEisTransport`
│   ├── utils/                        # Conditional cross-platform file/PDF downloader (`file_downloader.dart`)
│   └── widgets/                      # Shared Soft UI 2.0 Material 3 components & CSV pre-flight dialog
├── supabase/
│   ├── config.toml                   # Local Supabase CLI project config (`project_id = "eis"`)
│   ├── .env.example                  # Secret template (`EIS_VAULT_MASTER_KEY`, `EIS_CRON_SECRET`, etc.)
<!-- Gene - Dec, 25, 2026: updated tree to include all 6 SQL migrations and 7 Edge Functions (previous 2-migration / 6-function tree kept below):
│   ├── migrations/
│   │   ├── 20261124000001_initial_eis_schema.sql
│   │   └── 20261124000002_storage_and_retry_cron.sql
│   └── functions/                    # 6 Deno Edge Functions + `_shared/` BIR compliance engine
│       ├── eis-workspace/            # Workspace bootstrap, RBAC roster, dashboard, gateway config, webhook keys
│       ├── eis-taxpayers/            # Multi-TIN registration, branches, RSA/AES key rotation
│       ├── eis-invoices/             # Invoice ingestion, Credit Memo (DocType 03), manual retry flush
│       ├── eis-connectors/           # Xero, QuickBooks, Odoo & CSV ingestion (JWT or X-EIS-API-Key)
│       ├── eis-reports/              # SLSP, SAWT, QAP 1601-EQ, Form 2307 + Storage archival
│       └── eis-retry-worker/         # Scheduled 3-day SLA retry worker (pg_cron + EIS_CRON_SECRET)
-->
<!-- Gene - Dec, 25, 2026: updated tree for 7th migration, Deno Edge Function unit tests, and new UI/state/compliance modules (previous 6-migration tree kept below):
│   ├── migrations/
│   │   ├── 20261124000001_initial_eis_schema.sql
│   │   ├── 20261124000002_storage_and_retry_cron.sql
│   │   ├── 20261205000001_middleware_security_and_erp.sql
│   │   ├── 20261223000001_production_hardening.sql
│   │   ├── 20261224000001_security_hardening.sql
│   │   └── 20261225000001_workspace_invites_and_qa_hardening.sql
-->
<!-- Gene - Dec, 30, 2026: updated tree for 8th migration, 5 Edge Function test suites, Sync Agent, and expanded Flutter tests (previous 7-migration tree kept below):
│   ├── migrations/
│   │   ├── 20261124000001_initial_eis_schema.sql
│   │   ├── 20261124000002_storage_and_retry_cron.sql
│   │   ├── 20261205000001_middleware_security_and_erp.sql
│   │   ├── 20261223000001_production_hardening.sql
│   │   ├── 20261224000001_security_hardening.sql
│   │   ├── 20261225000001_workspace_invites_and_qa_hardening.sql
│   │   └── 20261225000002_enterprise_perf_locking_mfa_and_rpcs.sql
│   └── functions/                    # 7 Deno Edge Functions + `_shared/` BIR engine + `_tests/` Deno unit suite
│       ├── eis-workspace/            # Workspace bootstrap, RBAC roster & invites, dashboard, gateway config, webhook keys
│       ├── eis-taxpayers/            # Multi-TIN registration, branches, RSA/AES key rotation
│       ├── eis-invoices/             # Invoice ingestion, Credit/Debit Memos (DocType 03/04), manual retry flush
│       ├── eis-connectors/           # 11 ERP connectors (SAP B1, NetSuite, D365, Zoho, QNE, Xero, QBO, Odoo, CSV, POS)
│       ├── eis-reports/              # SLSP, SAWT, QAP 1601-EQ, Form 2307 + Storage archival
│       ├── eis-retry-worker/         # Scheduled 3-day SLA retry worker (pg_cron + EIS_CRON_SECRET)
│       └── eis-middleware/           # ERP connections, tax mappings, counterparties, DLQ, webhooks, recon, permits, alerts
├── test/                             # `eis_engine_test.dart`, `widget_test.dart`, `supabase_client_test.dart`
-->
│   ├── migrations/
│   │   ├── 20261124000001_initial_eis_schema.sql
│   │   ├── 20261124000002_storage_and_retry_cron.sql
│   │   ├── 20261205000001_middleware_security_and_erp.sql
│   │   ├── 20261223000001_production_hardening.sql
│   │   ├── 20261224000001_security_hardening.sql
│   │   ├── 20261225000001_workspace_invites_and_qa_hardening.sql
│   │   ├── 20261225000002_enterprise_perf_locking_mfa_and_rpcs.sql
│   │   └── 20261230000001_enterprise_accounting_fx_catalog_and_locks.sql
│   └── functions/                    # 7 Edge Functions + `_shared/` BIR/CAS/recon engine + `_tests/` (5 suites)
│       ├── eis-workspace/            # Workspace bootstrap, RBAC/invites, dashboard, COA & period close, gateway config
│       ├── eis-taxpayers/            # Multi-TIN registration, branches, RSA/AES key rotation
│       ├── eis-invoices/             # Invoice ingestion, Credit/Debit Memos (03/04), CRJ/CDJ settlements, AR/AP aging, manual GJ
│       ├── eis-connectors/           # 11 ERP connectors (SAP B1, NetSuite, D365, Zoho, QNE, Xero, QBO, Odoo, CSV, POS)
│       ├── eis-reports/              # SLSP, SAWT, QAP, Forms 2550Q/1601-EQ/2306/2307, Annual 1604-E/F, CAS Annex A-F, PDF archival
│       ├── eis-retry-worker/         # Scheduled 3-day SLA retry worker (pg_cron + EIS_CRON_SECRET)
│       └── eis-middleware/           # ERP connections, SKU catalog, active ERP pull, heartbeat, 3-way CSV recon, DLQ, webhooks
├── tools/eis_sync_agent/             # Desktop/POS folder watcher (`--batch-size`, `.eis_sync_ledger.jsonl`, `--heartbeat`)
├── test/                             # 10 Flutter test suites (`enterprise_accounting_fx_test.dart`, `pdf_and_offline_outbox_test.dart`, `catalog_and_three_way_recon_test.dart`, `enterprise_ui_workflows_test.dart`, etc.)
└── server/                           # Archived legacy Serverpod 4.1.2 backend (unlinked from pubspec.yaml)
```

---

## 3 Execution Modes

Switch modes anytime via the top-right **Backend Mode** chip (`Local Engine`, `Supabase`, or `REST API`), or pass `--dart-define` launch flags:

| Mode | How to Activate | Transport & Storage |
| :--- | :--- | :--- |
<!-- Gene - Dec, 30, 2026: updated Local Embedded Engine description for Web localStorage + Offline POS Outbox:
| **Local Embedded Engine** *(default)* | `flutter run` | Runs the pure-Dart BIR EIS & CAS engine directly inside Flutter (`eis_store.json` on native, in-memory on Web) for offline demos/tests. |
-->
| **Local Embedded Engine** *(default)* | `flutter run` | Runs the pure-Dart BIR EIS & CAS engine directly inside Flutter (`eis_store.json` on native, Web `localStorage` persistence on browsers, plus `OfflinePosOutboxService` store-and-forward queuing). |
| **Supabase** *(Recommended for clients)* | `flutter run --dart-define=SUPABASE_URL=https://<your-project-ref>.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=<your-publishable-key>` | Connects to Supabase Auth, RLS-protected PostgreSQL, encrypted private key vault, Storage archive, and Edge Functions. |
| **Remote REST Bridge** | `flutter run --dart-define=EIS_REST_URL=http://localhost:4000` | Connects to an external JSON REST bridge exposing `/api/*`. |

---

## Quick Start, Local Supabase Dev & Client Deployment

### 1. Run Flutter Tests & App Locally
```bash
git clone https://github.com/bluegene37/eis.git
cd eis
flutter pub get
flutter analyze
flutter test
flutter run
```

### 2. Local Supabase Stack (Requires Docker Desktop / OrbStack)
```bash
# 1) Create local Edge Function secrets from template (never commit supabase/.env)
cp supabase/.env.example supabase/.env
# Edit supabase/.env and generate real random hex keys:
#   EIS_VAULT_MASTER_KEY=$(openssl rand -hex 32)
#   EIS_CRON_SECRET=$(openssl rand -hex 24)

# 2) Start local Postgres, Auth, Storage, Studio, and Edge Runtime
supabase start
supabase db reset

# 3) Serve Edge Functions locally
supabase functions serve --env-file supabase/.env
```
Then launch Flutter pointing at local Supabase (`supabase status` prints your local publishable/anon key):
```bash
flutter run \
  --dart-define=SUPABASE_URL=http://127.0.0.1:54321 \
  --dart-define=SUPABASE_PUBLISHABLE_KEY=<your-local-publishable-key>
```

### 3. Deploy to Supabase Cloud (or Self-Hosted Client Server)
For **Supabase Cloud**:
```bash
supabase login
supabase link --project-ref <your-project-ref>

# Configure required production secrets (omit EIS_ALLOW_DEV_VAULT_FALLBACK in production!)
supabase secrets set \
  EIS_VAULT_MASTER_KEY=<64-hex-char-master-key> \
  EIS_CRON_SECRET=<random-cron-bearer-secret>

# Push database migrations & deploy all 7 Edge Functions
supabase db push
supabase functions deploy eis-workspace eis-taxpayers eis-invoices eis-connectors eis-reports eis-retry-worker eis-middleware
```
To activate the automatic 5-minute `pg_cron` 3-day SLA retry worker in Supabase Cloud / Self-Hosted Postgres, add two **Vault** secrets in Supabase Dashboard → Integrations → Vault:
- `supabase_url`: `https://<your-project-ref>.supabase.co`
- `eis_cron_secret`: exact same `<random-cron-bearer-secret>` set above.

For **On-Premise Client Installations** (offline-resilient POS / LAN servers): run the official **Self-Hosted Supabase Docker** stack on the client's Linux/Windows server, run the SQL files in `supabase/migrations/` and deploy `supabase/functions/` to the local Edge Runtime. When a client activates a live BIR PTT (`BIR_CERT_SANDBOX` / `BIR_PRODUCTION`), configure `BIR_EGRESS_PROXY_URL` if outbound traffic must pass through a whitelisted static-IP VPN/proxy.

### 4. Deploy Browser UI to Vercel (`EIS_CLOUD_ONLY=true`)
The root [vercel.json](vercel.json) and [scripts/vercel_build.sh](scripts/vercel_build.sh) build Flutter Web directly on Vercel or via GitHub Actions ([.github/workflows/deploy-vercel.yml](.github/workflows/deploy-vercel.yml)):
- **Required Vercel Environment Variables:**
  - `SUPABASE_URL`: `https://<your-project-ref>.supabase.co`
  - `SUPABASE_PUBLISHABLE_KEY`: `<your-supabase-publishable-or-anon-key>`
  - `EIS_CLOUD_ONLY`: `true` (locks the browser app to Cloud EIS and hides Local Engine fallback)
- **Supabase Cloud Production Checklist:**
  - Set Edge Function secrets: `EIS_VAULT_MASTER_KEY`, `EIS_CRON_SECRET`, `EIS_ALLOWED_ORIGINS` (e.g. `https://eis.example.com,https://your-eis-app.vercel.app`), and optional `BIR_EGRESS_PROXY_URL`. Omit `EIS_ALLOW_DEV_VAULT_FALLBACK` in production.
  - Set **Supabase Auth -> URL Configuration -> Site URL & Redirect URLs** to your Vercel domain.
  - Add Supabase Vault secrets `supabase_url` and `eis_cron_secret` so `pg_cron` flushes the 3-day SLA retry queue every 5 minutes.

### 5. Connect Philippine Desktop Accounting & POS Apps (`tools/eis_sync_agent`)
Clients running **QuickBooks Desktop**, **SAP Business One on-prem**, **QNE Optimum**, **Sage**, **Tally**, or local POS keep using the EIS website in their browser while running the lightweight watcher in [tools/eis_sync_agent](tools/eis_sync_agent/README.md) on their office/POS machine. Generate a scoped `X-EIS-API-Key` from the **ERP Connectors** tab (`sap_b1`, `netsuite`, `dynamics365`, `zoho_books`, `qne`, `generic_pos`, or `csv`) and point the agent at the local export folder. Large exports can be split with `--batch-size` (default `200` rows per request), uploaded files are recorded in `.eis_sync_ledger.jsonl` to skip duplicates across restarts, and `--heartbeat` reports online status and pending file counts to `eis-middleware`.

### 6. Middleware & ERP Integrations Overview
- **Supported ERPs (11 Connectors)**:
  - **Enterprise**: `sap_b1` (SAP Business One Service Layer), `netsuite` (Oracle NetSuite SuiteTalk PH), `dynamics365` (Microsoft Dynamics 365 Business Central).
  - **SME & Local PH**: `zoho_books` (Zoho Books PH), `qne` (QNE Optimum PH), `xero`, `quickbooks`, `odoo` (`l10n_ph`), `csv` (up to 100 invoices/batch), `desktop`, `generic_pos`.
- **Database & Reference Seed**: Migration `20261205000001_middleware_security_and_erp.sql` adds `erp_connections`, `tax_code_mappings`, `counterparties`, `dead_letter_queue`, `outbound_webhook_deliveries`, `reconciliation_runs`, `compliance_permits`, `compliance_alerts`, `taxpayer_key_history`, immutable `invoices`/`transmission_attempts` triggers, and atomic rate limiting; `20261223000001_production_hardening.sql` adds AAL2 MFA enforcement inside RLS, last-admin demotion protection, and atomic idempotency claims; `20261225000001_workspace_invites_and_qa_hardening.sql` adds consent-based workspace invitations; `20261225000002_enterprise_perf_locking_mfa_and_rpcs.sql` adds deadlock-free sequence locking, compound retry/reporting indexes, workspace-enforced MFA (`workspaces.require_mfa`), strict storage traversal checks, and server-side dashboard/trial-balance RPCs; `20261230000001_enterprise_accounting_fx_catalog_and_locks.sql` adds `invoice_settlements`, `workspace_chart_of_accounts`, `fiscal_period_locks`, `product_catalog`, `private.erp_connection_secrets`, `private.enforce_fiscal_period_lock()`, FWT ATC seeds (`WI260`, `WC260`, `WI202`, `WC202`, `WI340`, `WC340`, `WC410`), FX and settlement columns (`currency_code`, `fx_rate`, `foreign_total_due`, `amount_paid`, `payment_status`, `due_date`), ERP pull/heartbeat telemetry columns, and 3-way reconciliation variance columns; `supabase/seed.sql` seeds the `bir_atc_catalog` and `bir_error_codes`.
- **BIR Compliance, Accounting & Operator Tooling**: Exact integer-centavo math (`centavo_math.dart` / `centavo_math.ts`), pure-Dart PDF 1.4 vector generator (`pdf_document_writer.dart` / `bir_pdf_templates.dart`) for printable A4 EOPT Sales/Service Invoices and 80mm thermal POS receipts with ISO QR codes, `CRJ`/`CDJ` partial and full invoice settlements with late 2307 CWT, `AR`/`AP` 5-bucket aging, custom Chart of Accounts with fiscal period locks and closing to Retained Earnings (`3020`), PAS 21 multi-currency FX (`CurCd`/`FxRate` and realized FX gain/loss on `4090`/`6090`), partial/line-level Credit & Debit Memos with over-credit guards, BIR Form 2306 (FWT), Form 2307 (EWT), Form 2550Q (Quarterly VAT), Form 1601-EQ (Quarterly EWT), Annual Forms 1604-E / 1604-F `.DAT` returns, CAS Annex A-F 7-point readiness validator, PFRS Income Statement & Balance Sheet from CAS 6 Books, SKU Catalog (`reconciliation_catalog_service.dart`), 3-Way ERP Control CSV centavo reconciliation, Active ERP Pull (`pull_erp_invoices`), Web `localStorage` persistence (`eis_store_persistence_web.dart`) + Offline POS Outbox (`OfflinePosOutboxService`), CSV Batch Pre-Flight validation workbench, Guided Taxpayer Onboarding Wizard, `Cmd/Ctrl+K` Command Palette, BIR ORUS OAuth2 JWT + status inquiry support, and Sync Agent partial-write/max-retry guards with macOS/Windows service templates.
- **Android Release Signing**: Add a gitignored `android/key.properties` file (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`) before building signed release APKs or App Bundles. Without it, Gradle falls back to debug signing.
- **Webhook Security Headers**: Outbound ERP webhooks and signed inbound requests carry `X-EIS-Signature: sha256=<hmac_sha256_hex>`, `X-EIS-Timestamp`, and deterministic `Idempotency-Key` headers (configured via Supabase secrets / connection settings UI without hardcoding keys in code).

<!--
Gene - Nov, 24, 2026: Previous Serverpod 4.1.2 README preserved below per Code Modification & Deprecation Policy:

# EIS — Philippine Accounting Integration & BIR Electronic Invoicing System

> **Pure-Dart Flutter + Serverpod 4.1.2 Platform** — Universal **BIR Electronic Invoicing System (EIS v2.01)** Middleware, **Computerized Accounting System (CAS)** Compliance Hub, and **Multi-Platform Invoicing/POS UI** supporting **Embedded Local**, **Serverpod RPC (`:8080`)**, and **REST Webhook (`:4000`)** execution modes.

**Repository:** `https://github.com/bluegene37/eis.git`

## Architecture & Workspace Structure
- `server/eis_server/`: Serverpod 4.1.2 backend (:8080 RPC + :4000 REST webhook bridge)
- `server/eis_client/`: Auto-generated Serverpod RPC client (`client.eis.*`)
- `server/docker-compose.yml`: Optional PostgreSQL 16 + Redis 7

## Serverpod 3 Execution Modes (Legacy)
- Embedded Local Engine (`flutter run`)
- Serverpod RPC (`flutter run --dart-define=EIS_SERVERPOD_URL=http://localhost:8080`)
- Remote REST Bridge (`flutter run --dart-define=EIS_REST_URL=http://localhost:4000`)
-->
<!--
Gene - Nov, 20, 2026: Previous standalone eis_v2 README preserved in git history prior to Nov 24, 2026.
-->
