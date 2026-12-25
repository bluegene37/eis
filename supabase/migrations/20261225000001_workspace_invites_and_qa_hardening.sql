-- Gene - Dec, 25, 2026: add consent-based workspace_invites table so admins cannot enumerate or forcibly attach other tenants' accounts

create table if not exists public.workspace_invites (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces (id) on delete cascade,
  email text not null,
  role text not null check (role in ('admin', 'accountant', 'cashier', 'auditor', 'security_officer')),
  token_hash text not null unique,
  invited_by uuid references auth.users (id) on delete set null,
  expires_at timestamptz not null default (now() + interval '7 days'),
  accepted_at timestamptz,
  revoked_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists workspace_invites_workspace_email_idx
  on public.workspace_invites (workspace_id, lower(email));
create index if not exists workspace_invites_expires_idx
  on public.workspace_invites (expires_at);

alter table public.workspace_invites enable row level security;

-- Keep token_hash hidden from direct PostgREST access; manage invites via eis-workspace (service_role).
revoke all on table public.workspace_invites from PUBLIC, anon, authenticated;
grant select, insert, update, delete on table public.workspace_invites to service_role;
