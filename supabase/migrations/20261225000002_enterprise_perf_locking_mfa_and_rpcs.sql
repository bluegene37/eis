-- Gene - Dec, 25, 2026: serialize branch sequence locking, add reporting indexes, workspace MFA enforcement, tighter storage RLS, and SQL summary RPCs

-- 1. Serialize per-taxpayer sequence reservation across branches to prevent deadlocks
-- Previous private.reserve_invoice_sequences (kept for reference):
-- create or replace function private.reserve_invoice_sequences(
--   p_taxpayer_id uuid,
--   p_branch_cd text default '0000'
-- )
-- ...
-- begin
--   select * into v_tp
--   from public.taxpayers t
--   where t.id = p_taxpayer_id
--   for update;
create or replace function private.reserve_invoice_sequences(
  p_taxpayer_id uuid,
  p_branch_cd text default '0000'
)
returns table (
  workspace_id uuid,
  taxpayer_id uuid,
  tin text,
  tax_type text,
  registered_name text,
  business_name text,
  email text,
  eis_cert_id text,
  ptt_number text,
  key_id text,
  public_key_json text,
  new_eis_sequence bigint,
  branch_cd text,
  branch_name text,
  branch_address jsonb,
  invoice_prefix text,
  new_branch_sequence bigint
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tp public.taxpayers%rowtype;
  v_br public.taxpayer_branches%rowtype;
  v_norm_branch text;
  v_next_eis bigint;
  v_next_branch bigint;
begin
  perform pg_advisory_xact_lock(hashtext('eis_seq:' || p_taxpayer_id::text));

  select * into v_tp
  from public.taxpayers t
  where t.id = p_taxpayer_id
  for update;

  if not found then
    raise exception 'Taxpayer % not found.', p_taxpayer_id;
  end if;

  v_norm_branch := lpad(right(regexp_replace(coalesce(p_branch_cd, '0000'), '\D', '', 'g'), 4), 4, '0');

  select * into v_br
  from public.taxpayer_branches b
  where b.taxpayer_id = p_taxpayer_id
    and b.branch_cd = v_norm_branch
  for update;

  if not found then
    select * into v_br
    from public.taxpayer_branches b
    where b.taxpayer_id = p_taxpayer_id
    order by b.branch_cd asc
    limit 1
    for update;
  end if;

  if not found then
    raise exception 'No branch found for taxpayer %.', p_taxpayer_id;
  end if;

  v_next_eis := v_tp.last_eis_sequence + 1;
  v_next_branch := v_br.last_sequence + 1;

  update public.taxpayers
  set last_eis_sequence = v_next_eis
  where id = v_tp.id;

  update public.taxpayer_branches
  set last_sequence = v_next_branch
  where id = v_br.id;

  return query
  select
    v_tp.workspace_id,
    v_tp.id,
    v_tp.tin,
    v_tp.tax_type,
    v_tp.registered_name,
    v_tp.business_name,
    v_tp.email,
    v_tp.eis_cert_id,
    v_tp.ptt_number,
    v_tp.key_id,
    v_tp.public_key_json,
    v_next_eis,
    v_br.branch_cd,
    v_br.branch_name,
    v_br.address,
    v_br.invoice_prefix,
    v_next_branch;
end;
$$;

revoke execute on function private.reserve_invoice_sequences(uuid, text) from PUBLIC, anon, authenticated;
grant execute on function private.reserve_invoice_sequences(uuid, text) to service_role;

-- 2. Compound and partial indexes for retry queue, reporting, CAS ledger, and audit queries
create index if not exists invoices_workspace_retry_idx
  on public.invoices (workspace_id, next_retry_at)
  where status = 'QUEUED_RETRY';

create index if not exists invoices_workspace_taxpayer_issue_idx
  on public.invoices (workspace_id, taxpayer_id, issue_dtm desc);

create index if not exists cas_journal_entries_workspace_taxpayer_date_idx
  on public.cas_journal_entries (workspace_id, taxpayer_id, entry_date desc);

create index if not exists audit_trail_entries_workspace_action_seq_idx
  on public.audit_trail_entries (workspace_id, action, seq desc);

-- 3. Workspace-level MFA policy column and updated RLS role helper
alter table public.workspaces
  add column if not exists require_mfa boolean not null default false;

-- Previous private.has_workspace_role (kept for reference):
-- create or replace function private.has_workspace_role(
--   p_workspace_id uuid,
--   p_roles text[] default null
-- )
-- returns boolean
-- language sql
-- stable
-- security definer
-- set search_path = ''
-- as $$
--   select (select auth.uid()) is not null
--     and exists (
--       select 1
--       from public.workspace_members m
--       where m.workspace_id = p_workspace_id
--         and m.user_id = (select auth.uid())
--         and (p_roles is null or m.role = any (p_roles))
--     )
--     and (
--       coalesce((select auth.jwt()) ->> 'aal', 'aal1') = 'aal2'
--       or not exists (
--         select 1
--         from auth.mfa_factors f
--         where f.user_id = (select auth.uid())
--           and f.status::text = 'verified'
--       )
--     );
-- $$;
create or replace function private.has_workspace_role(
  p_workspace_id uuid,
  p_roles text[] default null
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select auth.uid()) is not null
    and exists (
      select 1
      from public.workspace_members m
      join public.workspaces w on w.id = m.workspace_id
      where m.workspace_id = p_workspace_id
        and m.user_id = (select auth.uid())
        and (p_roles is null or m.role = any (p_roles))
        and (
          coalesce((select auth.jwt()) ->> 'aal', 'aal1') = 'aal2'
          or (
            w.require_mfa = false
            and not exists (
              select 1
              from auth.mfa_factors f
              where f.user_id = (select auth.uid())
                and f.status::text = 'verified'
            )
          )
        )
    );
$$;

revoke execute on function private.has_workspace_role(uuid, text[]) from PUBLIC, anon;
grant execute on function private.has_workspace_role(uuid, text[]) to authenticated, service_role;

-- 4. Tighten storage.objects select policy on eis-exports against path traversal
-- Previous eis_exports_member_select policy (kept for reference):
-- create policy eis_exports_member_select
--   on storage.objects for select
--   to authenticated
--   using (
--     bucket_id = 'eis-exports'
--     and case
--       when (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
--         then (select private.has_workspace_role(((storage.foldername(name))[1])::uuid, null))
--       else false
--     end
--   );
drop policy if exists eis_exports_member_select on storage.objects;
create policy eis_exports_member_select
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'eis-exports'
    and position('..' in name) = 0
    and name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+'
    and case
      when (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        then (select private.has_workspace_role(((storage.foldername(name))[1])::uuid, null))
      else false
    end
  );

-- 5. Security invoker RPCs for workspace dashboard stats and taxpayer trial balance
create or replace function public.get_workspace_dashboard_stats(
  p_workspace_id uuid,
  p_taxpayer_id uuid default null
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_total bigint := 0;
  v_transmitted bigint := 0;
  v_queued_retry bigint := 0;
  v_rejected bigint := 0;
  v_sla_at_risk bigint := 0;
  v_total_sales numeric(18,2) := 0;
  v_total_output_vat numeric(18,2) := 0;
  v_total_cwt numeric(18,2) := 0;
  v_by_source jsonb := '{}'::jsonb;
begin
  if current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not (select private.has_workspace_role(p_workspace_id, null)) then
    raise exception 'Unauthorized workspace dashboard access.';
  end if;

  select
    count(*),
    count(*) filter (where i.status = 'TRANSMITTED'),
    count(*) filter (where i.status = 'QUEUED_RETRY'),
    count(*) filter (where i.status = 'REJECTED'),
    count(*) filter (
      where i.status = 'QUEUED_RETRY'
        and i.three_day_deadline_at <= (now() + interval '24 hours')
    ),
    coalesce(sum(
      case
        when i.status <> 'REJECTED' and i.direction = 'SALES'
          then case when i.doc_type = '03' then -i.net_sales else i.net_sales end
        else 0
      end
    ), 0),
    coalesce(sum(
      case
        when i.status <> 'REJECTED' and i.direction = 'SALES'
          then case when i.doc_type = '03' then -i.vat_amt else i.vat_amt end
        else 0
      end
    ), 0),
    coalesce(sum(
      case
        when i.status <> 'REJECTED'
          then case when i.doc_type = '03' then -i.withholding_tax_amt else i.withholding_tax_amt end
        else 0
      end
    ), 0)
  into
    v_total,
    v_transmitted,
    v_queued_retry,
    v_rejected,
    v_sla_at_risk,
    v_total_sales,
    v_total_output_vat,
    v_total_cwt
  from public.invoices i
  where i.workspace_id = p_workspace_id
    and (p_taxpayer_id is null or i.taxpayer_id = p_taxpayer_id);

  select coalesce(jsonb_object_agg(src, cnt), '{}'::jsonb)
  into v_by_source
  from (
    select
      coalesce(nullif(i.source_system, ''), 'IES_UI') as src,
      count(*) as cnt
    from public.invoices i
    where i.workspace_id = p_workspace_id
      and (p_taxpayer_id is null or i.taxpayer_id = p_taxpayer_id)
    group by 1
  ) s;

  return jsonb_build_object(
    'invoiceCounts', jsonb_build_object(
      'total', v_total,
      'transmitted', v_transmitted,
      'queuedRetry', v_queued_retry,
      'rejected', v_rejected,
      'slaAtRiskCount', v_sla_at_risk
    ),
    'financialsPhp', jsonb_build_object(
      'totalSales', round(v_total_sales, 2),
      'totalOutputVat', round(v_total_output_vat, 2),
      'totalCwt', round(v_total_cwt, 2)
    ),
    'bySource', v_by_source
  );
end;
$$;

revoke execute on function public.get_workspace_dashboard_stats(uuid, uuid) from PUBLIC, anon;
grant execute on function public.get_workspace_dashboard_stats(uuid, uuid) to authenticated, service_role;

create or replace function public.get_taxpayer_trial_balance(
  p_workspace_id uuid,
  p_taxpayer_id uuid,
  p_from_date date default null,
  p_to_date date default null
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_accounts jsonb := '[]'::jsonb;
  v_total_debit numeric(18,2) := 0;
  v_total_credit numeric(18,2) := 0;
begin
  if current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not (select private.has_workspace_role(p_workspace_id, null)) then
    raise exception 'Unauthorized workspace trial balance access.';
  end if;

  select
    coalesce(jsonb_agg(
      jsonb_build_object(
        'accountCode', r.account_code,
        'accountName', r.account_name,
        'debit', round(r.sum_debit, 2),
        'credit', round(r.sum_credit, 2),
        'netBalance', round(r.sum_debit - r.sum_credit, 2)
      )
      order by r.account_code asc
    ), '[]'::jsonb),
    coalesce(sum(r.sum_debit), 0),
    coalesce(sum(r.sum_credit), 0)
  into v_accounts, v_total_debit, v_total_credit
  from (
    select
      l.account_code,
      l.account_name,
      coalesce(sum(l.debit), 0) as sum_debit,
      coalesce(sum(l.credit), 0) as sum_credit
    from public.cas_journal_lines l
    join public.cas_journal_entries e on e.id = l.journal_entry_id
    where e.workspace_id = p_workspace_id
      and e.taxpayer_id = p_taxpayer_id
      and (p_from_date is null or e.entry_date >= p_from_date)
      and (p_to_date is null or e.entry_date <= p_to_date)
    group by l.account_code, l.account_name
  ) r;

  return jsonb_build_object(
    'workspaceId', p_workspace_id,
    'taxpayerId', p_taxpayer_id,
    'fromDate', p_from_date,
    'toDate', p_to_date,
    'accounts', v_accounts,
    'totalDebit', round(v_total_debit, 2),
    'totalCredit', round(v_total_credit, 2),
    'isBalanced', round(v_total_debit, 2) = round(v_total_credit, 2)
  );
end;
$$;

revoke execute on function public.get_taxpayer_trial_balance(uuid, uuid, date, date) from PUBLIC, anon;
grant execute on function public.get_taxpayer_trial_balance(uuid, uuid, date, date) to authenticated, service_role;
