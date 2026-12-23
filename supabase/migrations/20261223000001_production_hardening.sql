-- Gene - Dec, 23, 2026: enforce AAL2 MFA in RLS, block last-admin demotion, and add atomic idempotency claim RPC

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
      where m.workspace_id = p_workspace_id
        and m.user_id = (select auth.uid())
        and (p_roles is null or m.role = any (p_roles))
    )
    and (
      coalesce((select auth.jwt()) ->> 'aal', 'aal1') = 'aal2'
      or not exists (
        select 1
        from auth.mfa_factors f
        where f.user_id = (select auth.uid())
          and f.status::text = 'verified'
      )
    );
$$;

revoke execute on function private.has_workspace_role(uuid, text[]) from PUBLIC, anon;
grant execute on function private.has_workspace_role(uuid, text[]) to authenticated, service_role;

-- Block demoting the last admin on UPDATE; deletes stay unblocked for ON DELETE CASCADE.
create or replace function private.prevent_last_admin_demotion()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.role = 'admin' and new.role <> 'admin' then
    if not exists (
      select 1
      from public.workspace_members m
      where m.workspace_id = old.workspace_id
        and m.role = 'admin'
        and m.id <> old.id
    ) then
      raise exception 'Cannot demote the last admin in workspace %.', old.workspace_id;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists workspace_members_keep_admin on public.workspace_members;
create trigger workspace_members_keep_admin
  before update on public.workspace_members
  for each row execute function private.prevent_last_admin_demotion();

-- Atomic idempotency key claim to prevent concurrent duplicate invoice creation.
create or replace function private.claim_idempotency_key(
  p_workspace_id uuid,
  p_scope text,
  p_idempotency_key text,
  p_request_hash text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_existing public.idempotency_keys%rowtype;
begin
  delete from public.idempotency_keys
  where expires_at < now();

  insert into public.idempotency_keys (
    workspace_id,
    scope,
    idempotency_key,
    request_hash,
    expires_at
  ) values (
    p_workspace_id,
    p_scope,
    p_idempotency_key,
    p_request_hash,
    now() + interval '30 days'
  )
  on conflict (workspace_id, scope, idempotency_key) do nothing
  returning id into v_id;

  if v_id is not null then
    return jsonb_build_object('state', 'CLAIMED', 'id', v_id);
  end if;

  select * into v_existing
  from public.idempotency_keys
  where workspace_id = p_workspace_id
    and scope = p_scope
    and idempotency_key = p_idempotency_key;

  if not found then
    return jsonb_build_object('state', 'IN_PROGRESS');
  end if;

  if v_existing.request_hash <> p_request_hash then
    return jsonb_build_object('state', 'CONFLICT');
  end if;

  if v_existing.response_body is not null then
    return jsonb_build_object(
      'state', 'REPLAY',
      'responseStatus', coalesce(v_existing.response_status, 200),
      'responseBody', v_existing.response_body
    );
  end if;

  return jsonb_build_object('state', 'IN_PROGRESS');
end;
$$;

revoke execute on function private.claim_idempotency_key(uuid, text, text, text) from PUBLIC, anon, authenticated;
grant execute on function private.claim_idempotency_key(uuid, text, text, text) to service_role;

create or replace function public.claim_idempotency_key(
  p_workspace_id uuid,
  p_scope text,
  p_idempotency_key text,
  p_request_hash text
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
  return private.claim_idempotency_key(
    p_workspace_id,
    p_scope,
    p_idempotency_key,
    p_request_hash
  );
end;
$$;

revoke execute on function public.claim_idempotency_key(uuid, text, text, text) from PUBLIC, anon, authenticated;
grant execute on function public.claim_idempotency_key(uuid, text, text, text) to service_role;
