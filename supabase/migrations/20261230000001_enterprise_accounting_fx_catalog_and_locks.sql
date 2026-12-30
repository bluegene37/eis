-- Gene - Dec, 30, 2026: add multi-currency FX, invoice settlements, custom COA, fiscal period locks, SKU catalog, ERP pull/agent fields, and 3-way recon columns

-- ---------------------------------------------------------------------------
-- 1. Multi-currency FX and settlement tracking columns on public.invoices
-- ---------------------------------------------------------------------------
alter table public.invoices
  add column if not exists currency_code text not null default 'PHP',
  add column if not exists fx_rate numeric(18,6) not null default 1.000000 check (fx_rate > 0),
  add column if not exists foreign_total_due numeric(18,2),
  add column if not exists amount_paid numeric(18,2) not null default 0 check (amount_paid >= 0),
  add column if not exists payment_status text not null default 'UNPAID' check (payment_status in ('UNPAID', 'PARTIAL', 'PAID')),
  add column if not exists due_date date;

update public.invoices
set amount_paid = case when is_paid then total_amount_due else 0 end,
    payment_status = case when is_paid then 'PAID' else 'UNPAID' end,
    due_date = coalesce(due_date, left(issue_dtm, 10)::date)
where due_date is null;

-- Gene - Dec, 30, 2026: allow settlement columns (amount_paid, payment_status, is_paid) to update while locking FX and due_date
-- Previous trigger body (kept for reference):
-- if new.workspace_id is distinct from old.workspace_id
--    ...
--    or new.is_paid is distinct from old.is_paid
--    ...
--    or new.created_at is distinct from old.created_at then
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
     or new.system_type is distinct from old.system_type
     or new.source_system is distinct from old.source_system
     or new.external_ref_id is distinct from old.external_ref_id
     or new.direction is distinct from old.direction
     or new.ref_eis_unique_id is distinct from old.ref_eis_unique_id
     or new.correction_cd is distinct from old.correction_cd
     or new.connection_id is distinct from old.connection_id
     or new.batch_id is distinct from old.batch_id
     or new.currency_code is distinct from old.currency_code
     or new.fx_rate is distinct from old.fx_rate
     or new.foreign_total_due is distinct from old.foreign_total_due
     or new.due_date is distinct from old.due_date
     or new.payload is distinct from old.payload
     or new.jws_token is distinct from old.jws_token
     or new.aes_envelope is distinct from old.aes_envelope
     or new.gross_sales_amt is distinct from old.gross_sales_amt
     or new.total_discount_amt is distinct from old.total_discount_amt
     or new.sc_pwd_discount_amt is distinct from old.sc_pwd_discount_amt
     or new.net_sales is distinct from old.net_sales
     or new.vatable_sales is distinct from old.vatable_sales
     or new.vat_exempt_sales is distinct from old.vat_exempt_sales
     or new.zero_rated_sales is distinct from old.zero_rated_sales
     or new.vat_amt is distinct from old.vat_amt
     or new.withholding_tax_amt is distinct from old.withholding_tax_amt
     or new.other_charges_amt is distinct from old.other_charges_amt
     or new.total_amount_due is distinct from old.total_amount_due
     or new.three_day_deadline_at is distinct from old.three_day_deadline_at
     or new.created_by is distinct from old.created_by
     or new.created_at is distinct from old.created_at then
    raise exception 'BIR EIS Compliance Violation: signed invoice payload and monetary fields are immutable.';
  end if;

  if old.status = 'TRANSMITTED' and new.status <> 'TRANSMITTED' then
    raise exception 'BIR EIS Compliance Violation: transmitted invoice status cannot be reverted.';
  end if;

  return new;
end;
$$;

revoke execute on function private.prevent_invoice_tampering() from PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Expand public.bir_atc_catalog with tax_kind (EWT vs FWT) and 7 FWT codes
-- ---------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.bir_atc_catalog') is not null then
    alter table public.bir_atc_catalog
      add column if not exists tax_kind text not null default 'EWT'
      check (tax_kind in ('EWT', 'FWT'));

    insert into public.bir_atc_catalog (
      code, description, rate, nature, entity_type, bir_form, tax_kind
    ) values
      ('WI260', 'Royalties - Books, Literary Works & Musical Compositions / General (Individual)', 0.2000, 'ROYALTIES', 'INDIVIDUAL', '1601-FQ', 'FWT'),
      ('WC260', 'Royalties - Domestic / Resident Foreign Corporation', 0.2000, 'ROYALTIES', 'CORPORATE', '1601-FQ', 'FWT'),
      ('WI202', 'Cash or Property Dividends - Individual Citizen / Resident', 0.1000, 'DIVIDENDS', 'INDIVIDUAL', '1601-FQ', 'FWT'),
      ('WC202', 'Cash or Property Dividends - Non-Resident / Final Schedule', 0.1000, 'DIVIDENDS', 'CORPORATE', '1601-FQ', 'FWT'),
      ('WI340', 'Interest on Currency Bank Deposits / Yield (Individual)', 0.2000, 'INTEREST', 'INDIVIDUAL', '1601-FQ', 'FWT'),
      ('WC340', 'Interest / Yield on Deposit Substitutes (Corporate)', 0.2000, 'INTEREST', 'CORPORATE', '1601-FQ', 'FWT'),
      ('WC410', 'Gross Income Paid to Non-Resident Foreign Corporation', 0.2500, 'NON_RESIDENT_CORP', 'CORPORATE', '1601-FQ', 'FWT')
    on conflict (code) do update
      set description = excluded.description,
          rate = excluded.rate,
          nature = excluded.nature,
          entity_type = excluded.entity_type,
          bir_form = excluded.bir_form,
          tax_kind = excluded.tax_kind,
          is_active = true;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. Invoice Settlements (CRJ / CDJ + PAS 21 Realized FX Variance)
-- ---------------------------------------------------------------------------
create table if not exists public.invoice_settlements (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  taxpayer_id uuid not null references public.taxpayers (id) on delete cascade,
  invoice_id uuid not null references public.invoices (id) on delete restrict,
  eis_unique_id text not null,
  comp_invoice_id text not null,
  direction text not null check (direction in ('SALES', 'PURCHASE')),
  settlement_date date not null,
  amount_settled_php numeric(18,2) not null check (amount_settled_php >= 0),
  cwt_2307_amt numeric(18,2) not null default 0 check (cwt_2307_amt >= 0),
  settlement_currency text not null default 'PHP',
  settlement_fx_rate numeric(18,6) not null default 1.000000 check (settlement_fx_rate > 0),
  realized_fx_variance_php numeric(18,2) not null default 0,
  payment_method text not null default 'BANK_TRANSFER' check (payment_method in ('CASH', 'BANK_TRANSFER', 'CHECK', 'EWALLET')),
  reference_no text not null default '',
  cas_entry_id uuid references public.cas_journal_entries (id),
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists invoice_settlements_ws_tp_date_idx
  on public.invoice_settlements (workspace_id, taxpayer_id, settlement_date desc);
create index if not exists invoice_settlements_invoice_idx
  on public.invoice_settlements (invoice_id, created_at desc);

drop trigger if exists invoice_settlements_immutable on public.invoice_settlements;
create trigger invoice_settlements_immutable
  before update or delete on public.invoice_settlements
  for each row execute function private.prevent_immutable_mutation();

alter table public.invoice_settlements enable row level security;

drop policy if exists invoice_settlements_member_select on public.invoice_settlements;
create policy invoice_settlements_member_select
  on public.invoice_settlements for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists invoice_settlements_operator_insert on public.invoice_settlements;
create policy invoice_settlements_operator_insert
  on public.invoice_settlements for insert
  to authenticated
  with check ((select private.has_workspace_role(workspace_id, array['admin', 'accountant', 'cashier'])));

-- ---------------------------------------------------------------------------
-- 4. Workspace Chart of Accounts (Custom COA overrides/extensions)
-- ---------------------------------------------------------------------------
create table if not exists public.workspace_chart_of_accounts (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  code text not null,
  name text not null,
  category text not null check (category in ('ASSET', 'LIABILITY', 'EQUITY', 'REVENUE', 'EXPENSE')),
  normal_balance text not null check (normal_balance in ('DEBIT', 'CREDIT')),
  is_system boolean not null default false,
  created_at timestamptz not null default now(),
  unique (workspace_id, code)
);

create index if not exists workspace_chart_of_accounts_ws_idx
  on public.workspace_chart_of_accounts (workspace_id, code);

alter table public.workspace_chart_of_accounts enable row level security;

drop policy if exists workspace_coa_member_select on public.workspace_chart_of_accounts;
create policy workspace_coa_member_select
  on public.workspace_chart_of_accounts for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists workspace_coa_accountant_insert on public.workspace_chart_of_accounts;
create policy workspace_coa_accountant_insert
  on public.workspace_chart_of_accounts for insert
  to authenticated
  with check ((select private.has_workspace_role(workspace_id, array['admin', 'accountant'])));

drop policy if exists workspace_coa_accountant_update on public.workspace_chart_of_accounts;
create policy workspace_coa_accountant_update
  on public.workspace_chart_of_accounts for update
  to authenticated
  using ((select private.has_workspace_role(workspace_id, array['admin', 'accountant'])))
  with check ((select private.has_workspace_role(workspace_id, array['admin', 'accountant'])));

-- ---------------------------------------------------------------------------
-- 5. Fiscal Period Locks & DB-Level Period Lock Enforcement Trigger
-- ---------------------------------------------------------------------------
create table if not exists public.fiscal_period_locks (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  taxpayer_id uuid not null references public.taxpayers (id) on delete cascade,
  period_ym text not null check (period_ym ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  is_locked boolean not null default true,
  closing_entry_id uuid references public.cas_journal_entries (id),
  net_income_transferred numeric(18,2) not null default 0,
  locked_by uuid references auth.users (id) on delete set null,
  locked_at timestamptz not null default now(),
  unlocked_by uuid references auth.users (id) on delete set null,
  unlocked_at timestamptz,
  unique (taxpayer_id, period_ym)
);

create index if not exists fiscal_period_locks_ws_tp_idx
  on public.fiscal_period_locks (workspace_id, taxpayer_id, period_ym);

alter table public.fiscal_period_locks enable row level security;

drop policy if exists fiscal_period_locks_member_select on public.fiscal_period_locks;
create policy fiscal_period_locks_member_select
  on public.fiscal_period_locks for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists fiscal_period_locks_accountant_insert on public.fiscal_period_locks;
create policy fiscal_period_locks_accountant_insert
  on public.fiscal_period_locks for insert
  to authenticated
  with check ((select private.has_workspace_role(workspace_id, array['admin', 'accountant'])));

drop policy if exists fiscal_period_locks_accountant_update on public.fiscal_period_locks;
create policy fiscal_period_locks_accountant_update
  on public.fiscal_period_locks for update
  to authenticated
  using ((select private.has_workspace_role(workspace_id, array['admin', 'accountant'])))
  with check ((select private.has_workspace_role(workspace_id, array['admin', 'accountant'])));

create or replace function private.enforce_fiscal_period_lock()
returns trigger
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_ym text;
begin
  if tg_table_name = 'invoices' then
    v_ym := left(coalesce(new.issue_dtm, ''), 7);
  elsif tg_table_name = 'cas_journal_entries' then
    if coalesce(new.reference_no, '') like 'CLOSE-%' then
      return new;
    end if;
    v_ym := to_char(new.entry_date, 'YYYY-MM');
  elsif tg_table_name = 'invoice_settlements' then
    v_ym := to_char(new.settlement_date, 'YYYY-MM');
  end if;

  if v_ym is not null and v_ym ~ '^\d{4}-(0[1-9]|1[0-2])$' then
    if exists (
      select 1
      from public.fiscal_period_locks l
      where l.taxpayer_id = new.taxpayer_id
        and l.period_ym = v_ym
        and l.is_locked = true
    ) then
      raise exception 'PERIOD_LOCKED: Fiscal period % is closed and locked.', v_ym
        using errcode = 'P0001';
    end if;
  end if;

  return new;
end;
$$;

revoke execute on function private.enforce_fiscal_period_lock() from PUBLIC, anon, authenticated;

drop trigger if exists invoices_enforce_period_lock on public.invoices;
create trigger invoices_enforce_period_lock
  before insert on public.invoices
  for each row execute function private.enforce_fiscal_period_lock();

drop trigger if exists cas_entries_enforce_period_lock on public.cas_journal_entries;
create trigger cas_entries_enforce_period_lock
  before insert on public.cas_journal_entries
  for each row execute function private.enforce_fiscal_period_lock();

drop trigger if exists settlements_enforce_period_lock on public.invoice_settlements;
create trigger settlements_enforce_period_lock
  before insert on public.invoice_settlements
  for each row execute function private.enforce_fiscal_period_lock();

-- ---------------------------------------------------------------------------
-- 6. Workspace Product / Service SKU Catalog
-- ---------------------------------------------------------------------------
create table if not exists public.product_catalog (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  item_code text not null,
  item_name text not null,
  unit text not null default 'UNIT',
  unit_price numeric(18,2) not null default 0 check (unit_price >= 0),
  currency_code text not null default 'PHP',
  price_includes_vat boolean not null default false,
  tax_classification text not null default 'VATABLE' check (tax_classification in ('VATABLE', 'VAT_EXEMPT', 'ZERO_RATED')),
  default_atc_code text,
  category text not null default 'GOODS' check (category in ('GOODS', 'SERVICES')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (workspace_id, item_code)
);

create index if not exists product_catalog_ws_idx
  on public.product_catalog (workspace_id, is_active, item_code);

alter table public.product_catalog enable row level security;

drop policy if exists product_catalog_member_select on public.product_catalog;
create policy product_catalog_member_select
  on public.product_catalog for select
  to authenticated
  using ((select private.has_workspace_role(workspace_id, null)));

drop policy if exists product_catalog_accountant_insert on public.product_catalog;
create policy product_catalog_accountant_insert
  on public.product_catalog for insert
  to authenticated
  with check ((select private.has_workspace_role(workspace_id, array['admin', 'accountant'])));

drop policy if exists product_catalog_accountant_update on public.product_catalog;
create policy product_catalog_accountant_update
  on public.product_catalog for update
  to authenticated
  using ((select private.has_workspace_role(workspace_id, array['admin', 'accountant'])))
  with check ((select private.has_workspace_role(workspace_id, array['admin', 'accountant'])));

drop policy if exists product_catalog_accountant_delete on public.product_catalog;
create policy product_catalog_accountant_delete
  on public.product_catalog for delete
  to authenticated
  using ((select private.has_workspace_role(workspace_id, array['admin', 'accountant'])));

-- ---------------------------------------------------------------------------
-- 7. ERP Pull & Sync Agent Heartbeat Telemetry + Encrypted API Token Vault
-- ---------------------------------------------------------------------------
alter table public.erp_connections
  add column if not exists api_base_url text,
  add column if not exists pull_enabled boolean not null default false,
  add column if not exists pull_cursor text,
  add column if not exists agent_last_heartbeat_at timestamptz,
  add column if not exists agent_pending_files integer not null default 0 check (agent_pending_files >= 0),
  add column if not exists agent_version text;

alter table private.erp_connection_secrets
  add column if not exists encrypted_api_token text;

-- Gene - Dec, 30, 2026: extend ERP connection secret RPCs with encrypted_api_token
-- Previous functions (kept for reference):
-- create or replace function private.upsert_erp_connection_secret(
--   p_connection_id uuid, p_workspace_id uuid,
--   p_encrypted_webhook_secret text default null,
--   p_encrypted_outbound_secret text default null,
--   p_encrypted_oauth_json text default null
-- ) ...
-- create or replace function private.get_erp_connection_secret(p_connection_id uuid)
-- returns table (connection_id uuid, workspace_id uuid, encrypted_webhook_secret text, encrypted_outbound_secret text, encrypted_oauth_json text, secret_version integer) ...
drop function if exists public.upsert_erp_connection_secret(uuid, uuid, text, text, text);
drop function if exists private.upsert_erp_connection_secret(uuid, uuid, text, text, text);
drop function if exists public.get_erp_connection_secret(uuid);
drop function if exists private.get_erp_connection_secret(uuid);

create or replace function private.upsert_erp_connection_secret(
  p_connection_id uuid,
  p_workspace_id uuid,
  p_encrypted_webhook_secret text default null,
  p_encrypted_outbound_secret text default null,
  p_encrypted_oauth_json text default null,
  p_encrypted_api_token text default null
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
    encrypted_api_token,
    secret_version,
    updated_at
  ) values (
    p_connection_id,
    p_workspace_id,
    p_encrypted_webhook_secret,
    p_encrypted_outbound_secret,
    p_encrypted_oauth_json,
    p_encrypted_api_token,
    1,
    now()
  )
  on conflict (connection_id) do update
    set encrypted_webhook_secret = coalesce(excluded.encrypted_webhook_secret, private.erp_connection_secrets.encrypted_webhook_secret),
        encrypted_outbound_secret = coalesce(excluded.encrypted_outbound_secret, private.erp_connection_secrets.encrypted_outbound_secret),
        encrypted_oauth_json = coalesce(excluded.encrypted_oauth_json, private.erp_connection_secrets.encrypted_oauth_json),
        encrypted_api_token = coalesce(excluded.encrypted_api_token, private.erp_connection_secrets.encrypted_api_token),
        secret_version = private.erp_connection_secrets.secret_version + 1,
        updated_at = now();
end;
$$;

revoke execute on function private.upsert_erp_connection_secret(uuid, uuid, text, text, text, text) from PUBLIC, anon, authenticated;
grant execute on function private.upsert_erp_connection_secret(uuid, uuid, text, text, text, text) to service_role;

create or replace function private.get_erp_connection_secret(p_connection_id uuid)
returns table (
  connection_id uuid,
  workspace_id uuid,
  encrypted_webhook_secret text,
  encrypted_outbound_secret text,
  encrypted_oauth_json text,
  encrypted_api_token text,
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
    s.encrypted_api_token,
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
  p_encrypted_oauth_json text default null,
  p_encrypted_api_token text default null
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
    p_encrypted_oauth_json,
    p_encrypted_api_token
  );
end;
$$;

revoke execute on function public.upsert_erp_connection_secret(uuid, uuid, text, text, text, text) from PUBLIC, anon, authenticated;
grant execute on function public.upsert_erp_connection_secret(uuid, uuid, text, text, text, text) to service_role;

create or replace function public.get_erp_connection_secret(p_connection_id uuid)
returns table (
  connection_id uuid,
  workspace_id uuid,
  encrypted_webhook_secret text,
  encrypted_outbound_secret text,
  encrypted_oauth_json text,
  encrypted_api_token text,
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
-- 8. 3-Way Reconciliation Control Totals & Itemized Exceptions
-- ---------------------------------------------------------------------------
alter table public.reconciliation_runs
  add column if not exists erp_control_count integer not null default 0,
  add column if not exists erp_control_total_due numeric(18,2) not null default 0,
  add column if not exists exceptions jsonb not null default '[]'::jsonb;

do $$
declare
  v_con record;
begin
  for v_con in
    select conname
    from pg_constraint
    where conrelid = 'public.reconciliation_runs'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%status%'
  loop
    execute format('alter table public.reconciliation_runs drop constraint %I', v_con.conname);
  end loop;
end;
$$;

alter table public.reconciliation_runs
  add constraint reconciliation_runs_status_check
  check (status in ('MATCHED', 'VARIANCE_DETECTED', 'DISCREPANCY'));
