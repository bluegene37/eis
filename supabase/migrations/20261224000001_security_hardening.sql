-- Gene - Dec, 24, 2026: tighten PostgREST grants, remove direct client writes on workspace_members,
-- close audit RPC bypass, lock down invoice fields, cap workspaces atomically, harden storage policies,
-- and load pg_cron bearer secret from Vault at runtime instead of storing it in cron.job.

-- 1. Route workspace_members writes through eis-workspace so last-admin checks and audit logs run.
drop policy if exists workspace_members_admin_insert on public.workspace_members;
drop policy if exists workspace_members_admin_update on public.workspace_members;
drop policy if exists workspace_members_admin_delete on public.workspace_members;

-- 2. Hide internal key/idempotency tables from direct PostgREST access and drop unused write/anon grants.
drop policy if exists erp_webhook_keys_admin_select on public.erp_webhook_keys;
drop policy if exists idempotency_keys_admin_select on public.idempotency_keys;

revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
revoke insert, update, delete, truncate on all tables in schema public from authenticated;
revoke select on table public.erp_webhook_keys, public.idempotency_keys from authenticated;

alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke all on sequences from anon;
alter default privileges in schema public revoke insert, update, delete, truncate on tables from authenticated;

-- 3. Fail closed when verify_workspace_audit_trail is called outside privileged DB roles without membership.
-- Previous check (kept for reference):
-- if (select auth.uid()) is not null
--    and not (select private.has_workspace_role(p_workspace_id, null)) then
--   raise exception 'Unauthorized workspace audit access.';
-- end if;
create or replace function public.verify_workspace_audit_trail(p_workspace_id uuid)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_row record;
  v_expected_prev text := 'GENESIS-BIR-ANNEX-B';
  v_recomputed text;
  v_total bigint := 0;
begin
  if current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not (select private.has_workspace_role(p_workspace_id, null)) then
    raise exception 'Unauthorized workspace audit access.';
  end if;

  for v_row in
    select
      e.seq,
      e.audit_code,
      e.recorded_at,
      e.actor,
      e.action,
      e.taxpayer_tin,
      e.entity_type,
      e.entity_id,
      e.details,
      e.prev_hash,
      e.entry_hash
    from public.audit_trail_entries e
    where e.workspace_id = p_workspace_id
    order by e.seq asc
  loop
    v_total := v_total + 1;
    if v_row.prev_hash <> v_expected_prev then
      return jsonb_build_object(
        'valid', false,
        'totalEntries', v_total,
        'brokenAtSeq', v_row.seq
      );
    end if;

    v_recomputed := private.compute_audit_entry_hash(
      v_row.seq,
      v_row.audit_code,
      v_row.recorded_at,
      v_row.actor,
      v_row.action,
      v_row.taxpayer_tin,
      v_row.entity_type,
      v_row.entity_id,
      v_row.details,
      v_row.prev_hash
    );

    if v_recomputed <> v_row.entry_hash then
      return jsonb_build_object(
        'valid', false,
        'totalEntries', v_total,
        'brokenAtSeq', v_row.seq
      );
    end if;

    v_expected_prev := v_row.entry_hash;
  end loop;

  return jsonb_build_object(
    'valid', true,
    'totalEntries', v_total,
    'brokenAtSeq', null
  );
end;
$$;

revoke execute on function public.verify_workspace_audit_trail(uuid) from PUBLIC, anon;
grant execute on function public.verify_workspace_audit_trail(uuid) to authenticated, service_role;

-- 4. Lock down every non-retry column on public.invoices so only retry/receipt/alert state changes.
-- Previous trigger body (kept for reference):
-- if new.workspace_id is distinct from old.workspace_id
--    or new.taxpayer_id is distinct from old.taxpayer_id
--    or new.branch_cd is distinct from old.branch_cd
--    or new.eis_unique_id is distinct from old.eis_unique_id
--    or new.comp_invoice_id is distinct from old.comp_invoice_id
--    or new.issue_dtm is distinct from old.issue_dtm
--    or new.doc_type is distinct from old.doc_type
--    or new.trans_class is distinct from old.trans_class
--    or new.direction is distinct from old.direction
--    or new.payload is distinct from old.payload
--    or new.jws_token is distinct from old.jws_token
--    or new.aes_envelope is distinct from old.aes_envelope
--    or new.gross_sales_amt is distinct from old.gross_sales_amt
--    or new.net_sales is distinct from old.net_sales
--    or new.vat_amt is distinct from old.vat_amt
--    or new.withholding_tax_amt is distinct from old.withholding_tax_amt
--    or new.total_amount_due is distinct from old.total_amount_due then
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
     or new.is_paid is distinct from old.is_paid
     or new.ref_eis_unique_id is distinct from old.ref_eis_unique_id
     or new.correction_cd is distinct from old.correction_cd
     or new.connection_id is distinct from old.connection_id
     or new.batch_id is distinct from old.batch_id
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

drop trigger if exists invoices_immutable_fields on public.invoices;
create trigger invoices_immutable_fields
  before update or delete on public.invoices
  for each row execute function private.prevent_invoice_tampering();

-- 5. Enforce the 5-workspace-per-account cap atomically to close concurrent bootstrap races.
create or replace function private.enforce_workspace_owner_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count bigint;
begin
  if new.created_by is not null then
    perform pg_advisory_xact_lock(hashtext('eis_ws_cap:' || new.created_by::text));
    select count(*) into v_count
    from public.workspaces w
    where w.created_by = new.created_by;

    if v_count >= 5 then
      raise exception 'Workspace limit reached (max 5 workspaces per account).';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists workspaces_enforce_owner_limit on public.workspaces;
create trigger workspaces_enforce_owner_limit
  before insert on public.workspaces
  for each row execute function private.enforce_workspace_owner_limit();

-- 6. Speed up expired row cleanup in private.check_rate_limit.
create index if not exists api_rate_limits_window_start_idx
  on private.api_rate_limits (window_start);

-- 7. Keep eis-exports read-only for clients; only eis-reports (service_role) writes archived files.
drop policy if exists eis_exports_authorized_insert on storage.objects;
drop policy if exists eis_exports_authorized_update on storage.objects;

-- Previous select policy (kept for reference):
-- create policy eis_exports_member_select
--   on storage.objects for select
--   to authenticated
--   using (
--     bucket_id = 'eis-exports'
--     and (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
--     and (select private.has_workspace_role(((storage.foldername(name))[1])::uuid, null))
--   );
drop policy if exists eis_exports_member_select on storage.objects;
create policy eis_exports_member_select
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'eis-exports'
    and case
      when (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        then (select private.has_workspace_role(((storage.foldername(name))[1])::uuid, null))
      else false
    end
  );

-- 8. Read Vault secrets when invoking eis-retry-worker so cron.job never stores a bearer secret.
create or replace function private.invoke_retry_worker()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_url text;
  v_cron_secret text;
begin
  if not exists (select 1 from pg_extension where extname = 'pg_net')
     or not exists (select 1 from pg_namespace where nspname = 'vault') then
    return;
  end if;

  execute $q$select decrypted_secret from vault.decrypted_secrets where name = 'supabase_url' limit 1$q$ into v_url;
  execute $q$select decrypted_secret from vault.decrypted_secrets where name = 'eis_cron_secret' limit 1$q$ into v_cron_secret;

  if v_url is null or v_cron_secret is null then
    return;
  end if;

  perform net.http_post(
    url := rtrim(v_url, '/') || '/functions/v1/eis-retry-worker',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || v_cron_secret
    ),
    body := '{"source":"pg_cron"}'::jsonb
  );
end;
$$;

do $$
declare
  v_url text;
  v_cron_secret text;
  v_job_exists boolean := false;
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net')
     and exists (select 1 from pg_namespace where nspname = 'vault') then
    select exists (
      select 1 from cron.job where jobname = 'eis-3day-retry-worker'
    ) into v_job_exists;

    execute $q$select decrypted_secret from vault.decrypted_secrets where name = 'supabase_url' limit 1$q$ into v_url;
    execute $q$select decrypted_secret from vault.decrypted_secrets where name = 'eis_cron_secret' limit 1$q$ into v_cron_secret;

    if v_job_exists or (v_url is not null and v_cron_secret is not null) then
      if v_job_exists then
        perform cron.unschedule('eis-3day-retry-worker');
      end if;

      perform cron.schedule(
        'eis-3day-retry-worker',
        '*/5 * * * *',
        'select private.invoke_retry_worker();'
      );
    end if;
  end if;
end;
$$;

-- 9. Revoke direct execution of internal and trigger helpers from untrusted roles.
revoke execute on function private.prevent_immutable_mutation() from PUBLIC, anon, authenticated;
revoke execute on function private.prevent_invoice_tampering() from PUBLIC, anon, authenticated;
revoke execute on function private.prevent_last_admin_demotion() from PUBLIC, anon, authenticated;
revoke execute on function private.enforce_workspace_owner_limit() from PUBLIC, anon, authenticated;
revoke execute on function private.invoke_retry_worker() from PUBLIC, anon, authenticated;
grant execute on function private.invoke_retry_worker() to service_role;
