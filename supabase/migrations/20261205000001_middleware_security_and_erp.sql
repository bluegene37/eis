-- Gene - Dec, 5, 2026: Middleware ERP integration tables, BIR reference catalogs,
-- atomic idempotency, DLQ, outbound webhooks, 3-way reconciliation, permits, alerts,
-- rate limiting, and invoice immutability triggers.

-- ---------------------------------------------------------------------------
-- 1. Global BIR Reference Tables (ATC Catalog & EIS Error Codes)
-- ---------------------------------------------------------------------------
create table if not exists public.bir_atc_catalog (
  code text primary key,
  description text not null,
  rate numeric(6,4) not null,
  nature text not null,
  entity_type text not null check (entity_type in ('INDIVIDUAL', 'CORPORATE', 'BOTH')),
  bir_form text not null default '1601-EQ',
  effective_from date not null default '2026-01-01',
  is_active boolean not null default true
);

create table if not exists public.bir_error_codes (
  code text primary key,
  category text not null check (category in ('SUCCESS', 'SYNTAX', 'VALIDATION', 'SECURITY', 'DUPLICATE', 'NETWORK')),
  retryable boolean not null default false,
  http_status integer not null default 400,
  description text not null,
  remediation_hint text not null
);

insert into public.bir_atc_catalog (code, description, rate, nature, entity_type, bir_form)
values
  ('WI010', 'Professional / Talent Fees (Individual <= 3M gross)', 0.0500, 'PROFESSIONALS', 'INDIVIDUAL', '1601-EQ'),
  ('WI011', 'Professional / Talent Fees (Individual > 3M gross)', 0.1000, 'PROFESSIONALS', 'INDIVIDUAL', '1601-EQ'),
  ('WC010', 'Professional / Management / Consultancy Fees (Corporate)', 0.1000, 'PROFESSIONALS', 'CORPORATE', '1601-EQ'),
  ('WC011', 'Professional / Management Fees (Corporate > 720k)', 0.1500, 'PROFESSIONALS', 'CORPORATE', '1601-EQ'),
  ('WI100', 'Rentals - Real or Personal Property (Individual)', 0.0500, 'RENTALS', 'INDIVIDUAL', '1601-EQ'),
  ('WC100', 'Rentals - Real or Personal Property (Corporate)', 0.0500, 'RENTALS', 'CORPORATE', '1601-EQ'),
  ('WI120', 'Contractors - General / Sub-contractors (Individual)', 0.0200, 'CONTRACTORS', 'INDIVIDUAL', '1601-EQ'),
  ('WC120', 'Contractors - General / Sub-contractors (Corporate)', 0.0200, 'CONTRACTORS', 'CORPORATE', '1601-EQ'),
  ('WI140', 'Brokers / Commissions / Agents (Individual)', 0.1000, 'COMMISSIONS', 'INDIVIDUAL', '1601-EQ'),
  ('WC140', 'Brokers / Commissions / Agents (Corporate)', 0.1000, 'COMMISSIONS', 'CORPORATE', '1601-EQ'),
  ('WI158', 'Top Withholding Agent - Goods (Individual)', 0.0100, 'GOODS', 'INDIVIDUAL', '1601-EQ'),
  ('WC158', 'Top Withholding Agent - Goods (Corporate)', 0.0100, 'GOODS', 'CORPORATE', '1601-EQ'),
  ('WI160', 'Top Withholding Agent - Services (Individual)', 0.0200, 'SERVICES', 'INDIVIDUAL', '1601-EQ'),
  ('WC160', 'Top Withholding Agent - Services (Corporate)', 0.0200, 'SERVICES', 'CORPORATE', '1601-EQ'),
  ('WC515', 'Commission / Service Fees - Advertising Agencies (Corporate)', 0.0200, 'SERVICES', 'CORPORATE', '1601-EQ'),
  ('WC640', 'Tolling / Logistics / Transport Services (Corporate)', 0.0200, 'SERVICES', 'CORPORATE', '1601-EQ')
on conflict (code) do update
  set description = excluded.description,
      rate = excluded.rate,
      nature = excluded.nature,
      entity_type = excluded.entity_type,
      bir_form = excluded.bir_form,
      is_active = true;

insert into public.bir_error_codes (code, category, retryable, http_status, description, remediation_hint)
values
  ('SUC001', 'SUCCESS', false, 200, 'Accepted by BIR EIS portal.', 'No action needed.'),
  ('ACK-200', 'SUCCESS', false, 200, 'Accepted and verified by BIR EIS gateway.', 'No action needed.'),
  ('SYN001', 'SYNTAX', false, 400, 'Malformed JSON or invalid field types.', 'Verify JSON v2.01 structure, string nulls, and numeric 2-decimal precision.'),
  ('SYN002', 'SECURITY', false, 401, 'Invalid or expired JWS certificate/signature.', 'Check active RSA key pair and ORUS certificate expiry in Vault.'),
  ('SYN004', 'SYNTAX', false, 400, 'Missing mandatory BIR EIS v2.01 field (e.g., B2B Buyer TIN or RefEisUniqueId).', 'Populate missing Buyer TIN (9 digits), BranchCd (4 digits), or RefEisUniqueId and reprocess from DLQ.'),
  ('VAL001', 'VALIDATION', false, 422, 'Arithmetic or tax classification mismatch.', 'Recalculate line item VAT, CWT, and Summary.TotalAmountDue.'),
  ('ERR001', 'VALIDATION', false, 400, 'TIN formatting error (dashes or wrong length).', 'Normalize TIN to 9 plain digits and pass branch code separately.'),
  ('ERR002', 'VALIDATION', false, 400, 'EisUniqueId date prefix does not match IssueDtm.', 'Ensure YYYYMMDD prefix of EisUniqueId matches IssueDtm date.'),
  ('DUP001', 'DUPLICATE', false, 409, 'EisUniqueId was already transmitted to BIR EIS.', 'Verify existing BIR receipt; do not reuse sequence numbers.'),
  ('SEC001', 'SECURITY', false, 401, 'AES-256-GCM decryption or RS256 JWS signature check failed.', 'Rotate taxpayer keys or verify EIS_VAULT_MASTER_KEY configuration.'),
  ('NET503', 'NETWORK', true, 503, 'BIR EIS gateway unreachable or timed out.', 'Retained in 3-day SLA retry queue for automatic backoff flush.')
on conflict (code) do update
  set category = excluded.category,
      retryable = excluded.retryable,
      http_status = excluded.http_status,
      description = excluded.description,
      remediation_hint = excluded.remediation_hint;

-- ---------------------------------------------------------------------------
-- 2. Per-Workspace Master Data: Chart of Accounts, Tax Mappings, Counterparties
-- ---------------------------------------------------------------------------
create table if not exists public.chart_of_accounts (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  code text not null,
  name text not null,
  category text not null check (category in ('ASSET', 'LIABILITY', 'EQUITY', 'REVENUE', 'EXPENSE')),
  normal_balance text not null check (normal_balance in ('DEBIT', 'CREDIT')),
  is_system boolean not null default true,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (workspace_id, code)
);

create index if not exists chart_of_accounts_workspace_idx
  on public.chart_of_accounts (workspace_id, code);

create table if not exists public.tax_code_mappings (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  connector text not null,
  external_tax_code text not null,
  bir_tax_classification text not null check (bir_tax_classification in ('VATABLE', 'VAT_EXEMPT', 'ZERO_RATED')),
  default_atc_code text references public.bir_atc_catalog (code),
  description text not null default '',
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (workspace_id, connector, external_tax_code)
);

create index if not exists tax_code_mappings_workspace_connector_idx
  on public.tax_code_mappings (workspace_id, connector);

create table if not exists public.counterparties (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  kind text not null default 'BOTH' check (kind in ('BUYER', 'SUPPLIER', 'BOTH')),
  tin text check (tin is null or tin ~ '^\d{9}$'),
  branch_cd text not null default '0000' check (branch_cd ~ '^\d{4}$'),
  registered_name text not null,
  business_name text,
  buyer_category text not null default 'REGULAR',
  default_atc_code text references public.bir_atc_catalog (code),
  address jsonb not null default '{}'::jsonb,
  external_ids jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists counterparties_workspace_tin_idx
  on public.counterparties (workspace_id, tin);
create index if not exists counterparties_workspace_name_idx
  on public.counterparties (workspace_id, registered_name);

-- ---------------------------------------------------------------------------
-- 3. ERP Connections & Private Secrets Vault
-- ---------------------------------------------------------------------------
create table if not exists public.erp_connections (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  taxpayer_id uuid references public.taxpayers (id) on delete set null,
  connector text not null check (
    connector in (
      'sap_b1', 'netsuite', 'dynamics365', 'odoo',
      'xero', 'quickbooks', 'zoho_books', 'qne',
      'csv', 'generic_pos', 'desktop'
    )
  ),
  tier text not null check (tier in ('enterprise', 'sme', 'local_ph', 'desktop')),
  display_name text not null,
  auth_mode text not null default 'api_key'
    check (auth_mode in ('api_key', 'hmac_webhook', 'oauth2', 'desktop_agent')),
  status text not null default 'ACTIVE' check (status in ('ACTIVE', 'PAUSED', 'ERROR')),
  config jsonb not null default '{}'::jsonb,
  outbound_webhook_url text,
  auto_transmit boolean not null default true,
  require_hmac boolean not null default false,
  last_synced_at timestamptz,
  synced_count bigint not null default 0,
  failed_count bigint not null default 0,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists erp_connections_workspace_idx
  on public.erp_connections (workspace_id, connector);

create table if not exists private.erp_connection_secrets (
  connection_id uuid primary key references public.erp_connections (id) on delete cascade,
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  encrypted_webhook_secret text,
  encrypted_outbound_secret text,
  encrypted_oauth_json text,
  secret_version integer not null default 1,
  updated_at timestamptz not null default now()
);

create index if not exists erp_connection_secrets_workspace_idx
  on private.erp_connection_secrets (workspace_id);

revoke all on table private.erp_connection_secrets from PUBLIC, anon, authenticated;
grant select, insert, update, delete on table private.erp_connection_secrets to service_role;

-- ---------------------------------------------------------------------------
-- 4. Middleware Batches, Atomic Idempotency, Transmission Attempts, DLQ, Webhooks, Recon
-- ---------------------------------------------------------------------------
create table if not exists public.ingestion_batches (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  taxpayer_id uuid references public.taxpayers (id) on delete set null,
  connection_id uuid references public.erp_connections (id) on delete set null,
  source_system text not null,
  idempotency_key text,
  payload_sha256 text not null,
  total_count integer not null default 0,
  accepted_count integer not null default 0,
  queued_count integer not null default 0,
  rejected_count integer not null default 0,
  duplicate_count integer not null default 0,
  status text not null check (status in ('PROCESSING', 'COMPLETED', 'PARTIAL', 'FAILED')),
  error_summary text,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  completed_at timestamptz
);

create index if not exists ingestion_batches_workspace_created_idx
  on public.ingestion_batches (workspace_id, created_at desc);

create table if not exists public.idempotency_keys (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  scope text not null,
  idempotency_key text not null,
  request_hash text not null,
  response_status integer,
  response_body jsonb,
  invoice_id uuid references public.invoices (id) on delete set null,
  expires_at timestamptz not null default (now() + interval '30 days'),
  created_at timestamptz not null default now(),
  unique (workspace_id, scope, idempotency_key)
);

create index if not exists idempotency_keys_expires_idx
  on public.idempotency_keys (expires_at);

create table if not exists public.transmission_attempts (
  id bigint generated always as identity primary key,
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  invoice_id uuid not null references public.invoices (id) on delete restrict,
  eis_unique_id text not null,
  attempt_no integer not null,
  gateway_tier text not null,
  http_status integer,
  ack_code text not null,
  bir_ack_id text,
  latency_ms integer not null default 0,
  errors jsonb not null default '[]'::jsonb,
  attempted_at timestamptz not null default now()
);

create index if not exists transmission_attempts_invoice_idx
  on public.transmission_attempts (invoice_id, attempt_no);
create index if not exists transmission_attempts_workspace_idx
  on public.transmission_attempts (workspace_id, attempted_at desc);

drop trigger if exists transmission_attempts_immutable on public.transmission_attempts;
create trigger transmission_attempts_immutable
  before update or delete on public.transmission_attempts
  for each row execute function private.prevent_immutable_mutation();

create table if not exists public.dead_letter_queue (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  taxpayer_id uuid references public.taxpayers (id) on delete set null,
  invoice_id uuid references public.invoices (id) on delete set null,
  connection_id uuid references public.erp_connections (id) on delete set null,
  source_system text not null,
  external_ref_id text,
  error_code text not null,
  error_messages jsonb not null default '[]'::jsonb,
  raw_source_payload jsonb not null default '{}'::jsonb,
  canonical_payload jsonb not null default '{}'::jsonb,
  status text not null default 'OPEN' check (status in ('OPEN', 'REPROCESSED', 'RESOLVED', 'DISMISSED')),
  resolution_note text,
  reprocessed_invoice_id uuid references public.invoices (id) on delete set null,
  resolved_by uuid references auth.users (id) on delete set null,
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists dead_letter_queue_workspace_status_idx
  on public.dead_letter_queue (workspace_id, status, created_at desc);

create table if not exists public.outbound_webhook_deliveries (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  connection_id uuid references public.erp_connections (id) on delete set null,
  invoice_id uuid references public.invoices (id) on delete set null,
  event_type text not null check (
    event_type in (
      'invoice.transmitted',
      'invoice.rejected',
      'invoice.queued_retry',
      'invoice.sla_warning',
      'credit_memo.transmitted',
      'debit_memo.transmitted'
    )
  ),
  target_url text not null,
  payload jsonb not null,
  status text not null default 'PENDING' check (status in ('PENDING', 'DELIVERED', 'FAILED', 'DEAD')),
  attempt_count integer not null default 0,
  last_http_status integer,
  last_error text,
  next_attempt_at timestamptz not null default now(),
  delivered_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists outbound_webhook_deliveries_due_idx
  on public.outbound_webhook_deliveries (next_attempt_at)
  where status in ('PENDING', 'FAILED');
create index if not exists outbound_webhook_deliveries_workspace_idx
  on public.outbound_webhook_deliveries (workspace_id, created_at desc);

create table if not exists public.reconciliation_runs (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  taxpayer_id uuid references public.taxpayers (id) on delete set null,
  period_label text not null,
  erp_count integer not null default 0,
  middleware_count integer not null default 0,
  bir_transmitted_count integer not null default 0,
  queued_count integer not null default 0,
  rejected_count integer not null default 0,
  dlq_open_count integer not null default 0,
  sla_at_risk_count integer not null default 0,
  erp_net_sales numeric(18,2) not null default 0,
  bir_net_sales numeric(18,2) not null default 0,
  cas_sales_total numeric(18,2) not null default 0,
  variance_amt numeric(18,2) not null default 0,
  status text not null check (status in ('MATCHED', 'VARIANCE_DETECTED')),
  summary jsonb not null default '{}'::jsonb,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists reconciliation_runs_workspace_idx
  on public.reconciliation_runs (workspace_id, created_at desc);

-- ---------------------------------------------------------------------------
-- 5. Key History, BIR Permits / ESP Accreditation & Compliance Alerts
-- ---------------------------------------------------------------------------
create table if not exists public.taxpayer_key_history (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  taxpayer_id uuid not null references public.taxpayers (id) on delete cascade,
  key_id text not null,
  key_version integer not null default 1,
  public_key_json text not null,
  cert_serial text,
  cert_issuer text not null default 'BIR-ORUS-CA',
  valid_from timestamptz not null default now(),
  valid_until timestamptz not null default (now() + interval '365 days'),
  status text not null default 'ACTIVE' check (status in ('ACTIVE', 'ROTATED', 'REVOKED')),
  rotated_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists taxpayer_key_history_taxpayer_idx
  on public.taxpayer_key_history (taxpayer_id, created_at desc);

create table if not exists public.compliance_permits (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  taxpayer_id uuid references public.taxpayers (id) on delete cascade,
  permit_type text not null check (permit_type in ('PTI', 'EIS_CERT', 'PTT', 'CAS_AC', 'ESP_ACCREDITATION')),
  permit_number text not null,
  rdo_code text not null default '044',
  status text not null default 'ACTIVE' check (status in ('PENDING', 'ACTIVE', 'EXPIRING_SOON', 'EXPIRED', 'REVOKED')),
  issued_at date,
  expires_at date,
  officer_name text,
  officer_email text,
  notes text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists compliance_permits_workspace_idx
  on public.compliance_permits (workspace_id, taxpayer_id);

create table if not exists public.compliance_alerts (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  taxpayer_id uuid references public.taxpayers (id) on delete set null,
  severity text not null check (severity in ('INFO', 'WARNING', 'CRITICAL')),
  alert_type text not null check (
    alert_type in (
      'SLA_24H',
      'SLA_48H',
      'SLA_60H',
      'SLA_BREACHED',
      'CERT_EXPIRING',
      'DLQ_OPEN',
      'WEBHOOK_FAILED',
      'AUDIT_ALERT'
    )
  ),
  entity_id text,
  message text not null,
  is_resolved boolean not null default false,
  resolved_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists compliance_alerts_workspace_open_idx
  on public.compliance_alerts (workspace_id, is_resolved, created_at desc);

-- ---------------------------------------------------------------------------
-- 6. Private Rate-Limit Table & Atomic Sliding-Window RPC
-- ---------------------------------------------------------------------------
create table if not exists private.api_rate_limits (
  bucket_key text not null,
  window_start timestamptz not null,
  hit_count integer not null default 1,
  primary key (bucket_key, window_start)
);

revoke all on table private.api_rate_limits from PUBLIC, anon, authenticated;
grant select, insert, update, delete on table private.api_rate_limits to service_role;

create or replace function private.check_rate_limit(
  p_bucket_key text,
  p_limit integer default 120,
  p_window_seconds integer default 60
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_window_sec integer := greatest(1, coalesce(p_window_seconds, 60));
  v_limit integer := greatest(1, coalesce(p_limit, 120));
  v_epoch bigint := floor(extract(epoch from now()))::bigint;
  v_bucket_epoch bigint := (v_epoch / v_window_sec) * v_window_sec;
  v_window_start timestamptz := to_timestamp(v_bucket_epoch);
  v_reset_at timestamptz := to_timestamp(v_bucket_epoch + v_window_sec);
  v_count integer;
begin
  delete from private.api_rate_limits
  where window_start < now() - interval '2 hours';

  insert into private.api_rate_limits (bucket_key, window_start, hit_count)
  values (p_bucket_key, v_window_start, 1)
  on conflict (bucket_key, window_start) do update
    set hit_count = private.api_rate_limits.hit_count + 1
  returning hit_count into v_count;

  return jsonb_build_object(
    'allowed', v_count <= v_limit,
    'currentCount', v_count,
    'remaining', greatest(0, v_limit - v_count),
    'resetAt', v_reset_at
  );
end;
$$;

revoke execute on function private.check_rate_limit(text, integer, integer) from PUBLIC, anon, authenticated;
grant execute on function private.check_rate_limit(text, integer, integer) to service_role;

create or replace function public.check_rate_limit(
  p_bucket_key text,
  p_limit integer default 120,
  p_window_seconds integer default 60
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if current_user not in ('service_role', 'postgres', 'supabase_admin') then
    raise exception 'Forbidden: service_role required.';
  end if;
  return private.check_rate_limit(p_bucket_key, p_limit, p_window_seconds);
end;
$$;

revoke execute on function public.check_rate_limit(text, integer, integer) from PUBLIC, anon, authenticated;
grant execute on function public.check_rate_limit(text, integer, integer) to service_role;

-- Vault RPCs for private.erp_connection_secrets
create or replace function private.upsert_erp_connection_secret(
  p_connection_id uuid,
  p_workspace_id uuid,
  p_encrypted_webhook_secret text default null,
  p_encrypted_outbound_secret text default null,
  p_encrypted_oauth_json text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into private.erp_connection_secrets (
    connection_id,
    workspace_id,
    encrypted_webhook_secret,
    encrypted_outbound_secret,
    encrypted_oauth_json,
    secret_version,
    updated_at
  ) values (
    p_connection_id,
    p_workspace_id,
    p_encrypted_webhook_secret,
    p_encrypted_outbound_secret,
    p_encrypted_oauth_json,
    1,
    now()
  )
  on conflict (connection_id) do update
    set encrypted_webhook_secret = coalesce(excluded.encrypted_webhook_secret, private.erp_connection_secrets.encrypted_webhook_secret),
        encrypted_outbound_secret = coalesce(excluded.encrypted_outbound_secret, private.erp_connection_secrets.encrypted_outbound_secret),
        encrypted_oauth_json = coalesce(excluded.encrypted_oauth_json, private.erp_connection_secrets.encrypted_oauth_json),
        secret_version = private.erp_connection_secrets.secret_version + 1,
        updated_at = now();
end;
$$;

revoke execute on function private.upsert_erp_connection_secret(uuid, uuid, text, text, text) from PUBLIC, anon, authenticated;
grant execute on function private.upsert_erp_connection_secret(uuid, uuid, text, text, text) to service_role;

create or replace function private.get_erp_connection_secret(p_connection_id uuid)
returns table (
  connection_id uuid,
  workspace_id uuid,
  encrypted_webhook_secret text,
  encrypted_outbound_secret text,
  encrypted_oauth_json text,
  secret_version integer
)
language sql
security definer
set search_path = ''
as $$
  select
    s.connection_id,
    s.workspace_id,
    s.encrypted_webhook_secret,
    s.encrypted_outbound_secret,
    s.encrypted_oauth_json,
    s.secret_version
  from private.erp_connection_secrets s
  where s.connection_id = p_connection_id;
$$;

revoke execute on function private.get_erp_connection_secret(uuid) from PUBLIC, anon, authenticated;
grant execute on function private.get_erp_connection_secret(uuid) to service_role;

create or replace function public.upsert_erp_connection_secret(
  p_connection_id uuid,
  p_workspace_id uuid,
  p_encrypted_webhook_secret text default null,
  p_encrypted_outbound_secret text default null,
  p_encrypted_oauth_json text default null
)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if current_user not in ('service_role', 'postgres', 'supabase_admin') then
    raise exception 'Forbidden: service_role required.';
  end if;
  perform private.upsert_erp_connection_secret(
    p_connection_id,
    p_workspace_id,
    p_encrypted_webhook_secret,
    p_encrypted_outbound_secret,
    p_encrypted_oauth_json
  );
end;
$$;

revoke execute on function public.upsert_erp_connection_secret(uuid, uuid, text, text, text) from PUBLIC, anon, authenticated;
grant execute on function public.upsert_erp_connection_secret(uuid, uuid, text, text, text) to service_role;

create or replace function public.get_erp_connection_secret(p_connection_id uuid)
returns table (
  connection_id uuid,
  workspace_id uuid,
  encrypted_webhook_secret text,
  encrypted_outbound_secret text,
  encrypted_oauth_json text,
  secret_version integer
)
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if current_user not in ('service_role', 'postgres', 'supabase_admin') then
    raise exception 'Forbidden: service_role required.';
  end if;
  return query select * from private.get_erp_connection_secret(p_connection_id);
end;
$$;

revoke execute on function public.get_erp_connection_secret(uuid) from PUBLIC, anon, authenticated;
grant execute on function public.get_erp_connection_secret(uuid) to service_role;

-- ---------------------------------------------------------------------------
-- 7. Upgrade Existing Tables, Constraints & Invoice Immutability Trigger
-- ---------------------------------------------------------------------------
do $$
declare
  v_con record;
begin
  for v_con in
    select conname
    from pg_constraint
    where conrelid = 'public.erp_webhook_keys'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%connector%'
  loop
    execute format('alter table public.erp_webhook_keys drop constraint %I', v_con.conname);
  end loop;
end;
$$;

alter table public.erp_webhook_keys
  add constraint erp_webhook_keys_connector_check check (
    connector in (
      'sap_b1', 'netsuite', 'dynamics365', 'odoo',
      'xero', 'quickbooks', 'zoho_books', 'qne',
      'csv', 'generic_pos', 'desktop'
    )
  );

alter table public.erp_webhook_keys
  add column if not exists connection_id uuid references public.erp_connections (id) on delete set null,
  add column if not exists expires_at timestamptz,
  add column if not exists last_used_at timestamptz,
  add column if not exists rate_limit_per_min integer not null default 120,
  add column if not exists allowed_cidrs text[] not null default '{}'::text[];

alter table public.taxpayers
  add column if not exists rdo_code text not null default '044',
  add column if not exists cert_expires_at timestamptz not null default (now() + interval '365 days'),
  add column if not exists dpo_name text,
  add column if not exists dpo_email text;

alter table public.invoices
  add column if not exists connection_id uuid references public.erp_connections (id) on delete set null,
  add column if not exists batch_id uuid references public.ingestion_batches (id) on delete set null,
  add column if not exists correction_cd text,
  add column if not exists sla_alert_level text not null default 'NONE';

create unique index if not exists invoices_idempotent_external_ref_idx
  on public.invoices (workspace_id, taxpayer_id, source_system, external_ref_id)
  where external_ref_id is not null and status <> 'REJECTED';

create or replace function private.prevent_invoice_tampering()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'BIR EIS Compliance Violation: invoices cannot be deleted; issue Credit/Debit Memo instead.';
  end if;

  if new.workspace_id is distinct from old.workspace_id
     or new.taxpayer_id is distinct from old.taxpayer_id
     or new.branch_cd is distinct from old.branch_cd
     or new.eis_unique_id is distinct from old.eis_unique_id
     or new.comp_invoice_id is distinct from old.comp_invoice_id
     or new.issue_dtm is distinct from old.issue_dtm
     or new.doc_type is distinct from old.doc_type
     or new.trans_class is distinct from old.trans_class
     or new.direction is distinct from old.direction
     or new.payload is distinct from old.payload
     or new.jws_token is distinct from old.jws_token
     or new.aes_envelope is distinct from old.aes_envelope
     or new.gross_sales_amt is distinct from old.gross_sales_amt
     or new.net_sales is distinct from old.net_sales
     or new.vat_amt is distinct from old.vat_amt
     or new.withholding_tax_amt is distinct from old.withholding_tax_amt
     or new.total_amount_due is distinct from old.total_amount_due then
    raise exception 'BIR EIS Compliance Violation: signed invoice payload and monetary fields are immutable.';
  end if;

  if old.status = 'TRANSMITTED' and new.status <> 'TRANSMITTED' then
    raise exception 'BIR EIS Compliance Violation: transmitted invoice status cannot be reverted.';
  end if;

  return new;
end;
$$;

drop trigger if exists invoices_immutable_fields on public.invoices;
create trigger invoices_immutable_fields
  before update or delete on public.invoices
  for each row execute function private.prevent_invoice_tampering();

-- ---------------------------------------------------------------------------
-- 8. Row-Level Security (RLS) on All New Tables
-- ---------------------------------------------------------------------------
alter table public.bir_atc_catalog enable row level security;
alter table public.bir_error_codes enable row level security;
alter table public.chart_of_accounts enable row level security;
alter table public.tax_code_mappings enable row level security;
alter table public.counterparties enable row level security;
alter table public.erp_connections enable row level security;
alter table private.erp_connection_secrets enable row level security;
alter table public.ingestion_batches enable row level security;
alter table public.idempotency_keys enable row level security;
alter table public.transmission_attempts enable row level security;
alter table public.dead_letter_queue enable row level security;
alter table public.outbound_webhook_deliveries enable row level security;
alter table public.reconciliation_runs enable row level security;
alter table public.taxpayer_key_history enable row level security;
alter table public.compliance_permits enable row level security;
alter table public.compliance_alerts enable row level security;
alter table private.api_rate_limits enable row level security;

drop policy if exists bir_atc_catalog_read on public.bir_atc_catalog;
create policy bir_atc_catalog_read
  on public.bir_atc_catalog for select
  to authenticated
  using (true);

drop policy if exists bir_error_codes_read on public.bir_error_codes;
create policy bir_error_codes_read
  on public.bir_error_codes for select
  to authenticated
  using (true);

drop policy if exists chart_of_accounts_member_select on public.chart_of_accounts;
create policy chart_of_accounts_member_select
  on public.chart_of_accounts for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists tax_code_mappings_member_select on public.tax_code_mappings;
create policy tax_code_mappings_member_select
  on public.tax_code_mappings for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists counterparties_member_select on public.counterparties;
create policy counterparties_member_select
  on public.counterparties for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists erp_connections_member_select on public.erp_connections;
create policy erp_connections_member_select
  on public.erp_connections for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists ingestion_batches_member_select on public.ingestion_batches;
create policy ingestion_batches_member_select
  on public.ingestion_batches for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists idempotency_keys_admin_select on public.idempotency_keys;
create policy idempotency_keys_admin_select
  on public.idempotency_keys for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, array['admin', 'security_officer'])));

drop policy if exists transmission_attempts_member_select on public.transmission_attempts;
create policy transmission_attempts_member_select
  on public.transmission_attempts for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists dead_letter_queue_member_select on public.dead_letter_queue;
create policy dead_letter_queue_member_select
  on public.dead_letter_queue for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists outbound_webhook_deliveries_member_select on public.outbound_webhook_deliveries;
create policy outbound_webhook_deliveries_member_select
  on public.outbound_webhook_deliveries for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, array['admin', 'accountant', 'security_officer', 'auditor'])));

drop policy if exists reconciliation_runs_member_select on public.reconciliation_runs;
create policy reconciliation_runs_member_select
  on public.reconciliation_runs for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists taxpayer_key_history_member_select on public.taxpayer_key_history;
create policy taxpayer_key_history_member_select
  on public.taxpayer_key_history for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists compliance_permits_member_select on public.compliance_permits;
create policy compliance_permits_member_select
  on public.compliance_permits for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists compliance_alerts_member_select on public.compliance_alerts;
create policy compliance_alerts_member_select
  on public.compliance_alerts for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));
