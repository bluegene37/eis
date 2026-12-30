// Gene - Nov, 24, 2026: Edge Function for workspace bootstrap, Auth/RBAC membership,
// dashboard aggregation, gateway config, and ERP webhook key management.
// import type { SupabaseClient } from '@supabase/supabase-js';
// Gene - Dec, 25, 2026: unused after retiring findAuthUserIdByEmail in favor of workspace_invites
import {
  HttpAuthError,
  requireAuthenticatedUser,
  requireWorkspaceAuth,
  sha256Hex,
} from '../_shared/auth.ts';
import { birAtcCatalog, fromCents, toCents } from '../_shared/bir_tax.ts';
import { type CasJournalEntryDraft, type ChartOfAccountItem } from '../_shared/cas_books.ts';
import {
  errorResponse,
  handleCors,
  jsonResponse,
  // Gene - Dec, 4, 2026: import withCors for origin allowlist filtering
  withCors,
} from '../_shared/cors.ts';
import {
  appendAuditEntry,
  seedDemoDataForWorkspace,
} from '../_shared/invoice_pipeline.ts';
// Gene - Dec, 5, 2026: enforce workspace cap, expanded connector scopes, dashboard middleware counts, and safe errors
import { supportedConnectors } from '../_shared/middleware_ops.ts';
// Gene - Dec, 30, 2026: import custom COA & fiscal period lock helpers
import {
  buildPeriodClosingEntry,
  mergeChartOfAccounts,
  serializePeriodLockRow,
  validateCustomAccount,
} from '../_shared/period_close_coa.ts';
import { loadWorkspaceCustomAccounts } from '../_shared/settlement_aging.ts';
// Gene - Dec, 24, 2026: enforce POST-only, per-user rate limits, strict CIDR validation, and auth before unknown action errors
// Gene - Dec, 25, 2026: paginate dashboard invoices past 1000 rows and replace forced member attachment with consent-based invites
import {
  enforceRateLimit,
  fetchAllPaginated,
  HttpSecurityError,
  isValidIpOrCidr,
  readBoundedJsonBody,
  safeInternalError,
} from '../_shared/security.ts';

function slugWorkspaceCode(name: string): string {
  const base = name
    .toUpperCase()
    .replace(/[^A-Z0-9]+/g, '-')
    .replace(/^-|-$/g, '')
    .slice(0, 14);
  const randBytes = crypto.getRandomValues(new Uint8Array(3));
  const suffix = Array.from(randBytes)
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('')
    .toUpperCase();
  return `WS-${base || 'PH'}-${suffix}`;
}

// Gene - Dec, 29, 2026: unwrap joined workspace relation whether PostgREST returns an object or 1-element array
function unwrapJoinedRecord(raw: unknown): Record<string, unknown> {
  const item = Array.isArray(raw) ? raw[0] : raw;
  if (item && typeof item === 'object' && !Array.isArray(item)) {
    return item as Record<string, unknown>;
  }
  return {};
}

/*
// Gene - Dec, 25, 2026: retired cross-tenant auth.users email scan (capped at 2000 users and allowed email enumeration)
async function findAuthUserIdByEmail(
  serviceClient: SupabaseClient,
  targetEmail: string,
): Promise<{ id: string; email: string } | null> {
  const normalized = targetEmail.trim().toLowerCase();
  let page = 1;
  while (page <= 10) {
    const { data, error } = await serviceClient.auth.admin.listUsers({
      page,
      perPage: 200,
    });
    if (error || !data?.users?.length) break;
    const match = data.users.find(
      (u) => (u.email ?? '').trim().toLowerCase() === normalized,
    );
    if (match) {
      return { id: match.id, email: match.email ?? targetEmail.trim() };
    }
    if (data.users.length < 200) break;
    page += 1;
  }
  return null;
}
*/

// Deno.serve(async (req: Request) => {
// Gene - Dec, 4, 2026: wrap workspace handler with origin-aware CORS headers
Deno.serve(async (req: Request) => {
  const response = await (async (): Promise<Response> => {
  const cors = handleCors(req);
  if (cors) return cors;

  try {
    if (req.method !== 'POST') {
      return errorResponse('Method not allowed. Use POST.', 405);
    }
    const { body } = await readBoundedJsonBody(req);
    const action = String(body['action'] ?? 'me');
    const requestedWorkspaceId =
      body['workspaceId'] != null ? String(body['workspaceId']) : null;

    if (action === 'bootstrap') {
      const { user, serviceClient } = await requireAuthenticatedUser(req);
      await enforceRateLimit(
        serviceClient,
        `user-bootstrap:${user.id}`,
        5,
        { failClosed: true },
      );
      const workspaceName = String(
        body['workspaceName'] ?? 'Philippine Enterprise Compliance Hub',
      ).trim();
      const seedDemo = body['seedDemo'] !== false;
      const email = user.email ?? `${user.id}@eis.local`;

      // Reuse first workspace if user already belongs to one and explicitly passed reuseExisting.
      if (body['reuseExisting'] === true) {
        const { data: existing } = await serviceClient
          .from('workspace_members')
          // .select('workspace_id, role, email, workspaces(id, code, name)')
          // Gene - Dec, 25, 2026: include require_mfa in workspace serialization
          .select('workspace_id, role, email, workspaces(id, code, name, require_mfa)')
          .eq('user_id', user.id)
          .order('created_at', { ascending: true })
          .limit(1)
          .maybeSingle();
        if (existing) {
          // const wsObj = (existing.workspaces ?? {}) as Record<string, unknown>;
          // Gene - Dec, 29, 2026: unwrap joined workspace array/object safely for Deno type checking
          const wsObj = unwrapJoinedRecord(existing.workspaces);
          return jsonResponse({
            workspace: {
              ...wsObj,
              requireMfa: wsObj['require_mfa'] === true,
            },
            membership: {
              workspaceId: existing.workspace_id,
              role: existing.role,
              email: existing.email,
              requireMfa: wsObj['require_mfa'] === true,
            },
          });
        }
      }

      const { count: ownedCount } = await serviceClient
        .from('workspaces')
        .select('id', { count: 'exact', head: true })
        .eq('created_by', user.id);
      if ((ownedCount ?? 0) >= 5) {
        return errorResponse(
          'Workspace limit reached (max 5 workspaces per account).',
          429,
        );
      }

      const code = slugWorkspaceCode(workspaceName);
      const { data: ws, error: wsErr } = await serviceClient
        .from('workspaces')
        .insert({
          code,
          name: workspaceName,
          created_by: user.id,
        })
        .select('*')
        .single();

      if (wsErr || !ws) {
        // return errorResponse(`Failed to create workspace: ${wsErr?.message}`, 500);
        // Gene - Dec, 23, 2026: sanitize raw DB error details
        return safeInternalError(wsErr, 'eis-workspace:bootstrap_ws');
      }

      const { error: memErr } = await serviceClient
        .from('workspace_members')
        .insert({
          workspace_id: ws.id,
          user_id: user.id,
          email,
          role: 'admin',
        });

      if (memErr) {
        // return errorResponse(`Failed to create admin membership: ${memErr.message}`, 500);
        return safeInternalError(memErr, 'eis-workspace:bootstrap_member');
      }

      const { error: gwErr } = await serviceClient
        .from('gateway_configs')
        .insert({
          workspace_id: ws.id,
          mode: 'MOCK_BIR_SIMULATOR',
          simulate_outage: false,
          updated_by: user.id,
        });

      if (gwErr) {
        // return errorResponse(`Failed to create gateway config: ${gwErr.message}`, 500);
        return safeInternalError(gwErr, 'eis-workspace:bootstrap_gateway');
      }

      if (seedDemo) {
        await seedDemoDataForWorkspace(serviceClient, {
          workspaceId: String(ws.id),
          actorId: user.id,
          actor: email,
        });
      }

      return jsonResponse({
        workspace: {
          id: ws.id,
          code: ws.code,
          name: ws.name,
          // Gene - Dec, 25, 2026: expose workspace requireMfa flag
          requireMfa: ws.require_mfa === true,
        },
        membership: {
          workspaceId: ws.id,
          workspaceCode: ws.code,
          workspaceName: ws.name,
          role: 'admin',
          email,
          requireMfa: ws.require_mfa === true,
        },
      });
    }

    if (action === 'me') {
      // const { user, serviceClient } = await requireAuthenticatedUser(req);
      // Gene - Dec, 5, 2026: include JWT AAL level and verified MFA status in session payload
      const { user, serviceClient, aal, hasVerifiedMfa } =
        await requireAuthenticatedUser(req);
      const { data: memberships, error } = await serviceClient
        .from('workspace_members')
        // .select('id, workspace_id, role, email, workspaces(id, code, name)')
        // Gene - Dec, 25, 2026: include require_mfa on workspace list
        .select('id, workspace_id, role, email, workspaces(id, code, name, require_mfa)')
        .eq('user_id', user.id)
        .order('created_at', { ascending: true });

      if (error) {
        // return errorResponse(`Failed to load memberships: ${error.message}`, 500);
        return safeInternalError(error, 'eis-workspace:me');
      }

      const items = (memberships ?? []).map((m) => {
        // const ws = (m.workspaces ?? {}) as Record<string, unknown>;
        // Gene - Dec, 29, 2026: unwrap joined workspace array/object safely for Deno type checking
        const ws = unwrapJoinedRecord(m.workspaces);
        return {
          workspaceId: m.workspace_id,
          workspaceCode: String(ws['code'] ?? ''),
          workspaceName: String(ws['name'] ?? ''),
          role: m.role,
          email: m.email,
          requireMfa: ws['require_mfa'] === true,
        };
      });

      const activeId = requestedWorkspaceId ?? items[0]?.workspaceId ?? null;
      let roster: Array<Record<string, unknown>> = [];
      if (activeId && items.some((i) => i.workspaceId === activeId)) {
        const { data: members } = await serviceClient
          .from('workspace_members')
          .select('id, user_id, email, role, created_at')
          .eq('workspace_id', activeId)
          .order('created_at', { ascending: true });
        roster = (members ?? []).map((r) => ({
          id: r.id,
          userId: r.user_id,
          email: r.email,
          role: r.role,
          createdAt: r.created_at,
        }));
      }

      return jsonResponse({
        userId: user.id,
        email: user.email ?? '',
        aal,
        mfaEnabled: hasVerifiedMfa,
        workspaces: items,
        members: roster,
      });
    }

    if (action === 'upsert_member') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
        allowedRoles: ['admin'],
        rateLimit: {
          bucketSuffix: 'upsert_member',
          limitPerMin: 10,
          failClosed: true,
        },
      });
      const email = String(body['email'] ?? '').trim();
      const role = String(body['role'] ?? 'accountant').trim();
      const validRoles = [
        'admin',
        'accountant',
        'cashier',
        'auditor',
        'security_officer',
      ];
      // if (!email || !validRoles.includes(role)) {
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || !validRoles.includes(role)) {
        return errorResponse(
          'Valid email and role (admin, accountant, cashier, auditor, security_officer) are required.',
          400,
        );
      }

      /*
      const foundUser = await findAuthUserIdByEmail(ctx.serviceClient, email);
      if (!foundUser) {
        return errorResponse(
          `No Supabase Auth user found for ${email}. Ask them to sign up first, then assign their workspace role.`,
          404,
        );
      }

      // Gene - Dec, 23, 2026: block demoting the last admin in a workspace
      if (role !== 'admin') {
        const { data: existingTarget } = await ctx.serviceClient
          .from('workspace_members')
          .select('id, role')
          .eq('workspace_id', ctx.workspaceId)
          .eq('user_id', foundUser.id)
          .maybeSingle();
        if (existingTarget?.role === 'admin') {
          const { count: otherAdmins } = await ctx.serviceClient
            .from('workspace_members')
            .select('id', { count: 'exact', head: true })
            .eq('workspace_id', ctx.workspaceId)
            .eq('role', 'admin')
            .neq('user_id', foundUser.id);
          if ((otherAdmins ?? 0) === 0) {
            return errorResponse(
              'Cannot demote the last admin in this workspace.',
              400,
            );
          }
        }
      }

      const { data: upserted, error: upsErr } = await ctx.serviceClient
        .from('workspace_members')
        .upsert(
          {
            workspace_id: ctx.workspaceId,
            user_id: foundUser.id,
            email: foundUser.email,
            role,
          },
          { onConflict: 'workspace_id,user_id' },
        )
        .select('id, user_id, email, role, created_at')
        .single();

      if (upsErr || !upserted) {
        // return errorResponse(`Failed to upsert member: ${upsErr?.message}`, 500);
        return safeInternalError(upsErr, 'eis-workspace:upsert_member');
      }

      const { data: firstTp } = await ctx.serviceClient
        .from('taxpayers')
        .select('tin')
        .eq('workspace_id', ctx.workspaceId)
        .limit(1)
        .maybeSingle();

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: 'UPSERT_WORKSPACE_MEMBER',
        taxpayerTin: String(firstTp?.tin ?? '000000000'),
        entityType: 'WorkspaceMember',
        entityId: String(upserted.user_id),
        details: `Assigned role "${role}" to ${upserted.email}.`,
      });

      return jsonResponse({
        id: upserted.id,
        userId: upserted.user_id,
        email: upserted.email,
        role: upserted.role,
        createdAt: upserted.created_at,
      });
      */
      // Gene - Dec, 25, 2026: update role directly only for current workspace members; issue a consent-based invite for new emails
      const normalizedEmail = email.toLowerCase();
      const { data: currentMembers, error: memQueryErr } = await ctx.serviceClient
        .from('workspace_members')
        .select('id, user_id, email, role, created_at')
        .eq('workspace_id', ctx.workspaceId);
      if (memQueryErr) {
        return safeInternalError(memQueryErr, 'eis-workspace:upsert_member_lookup');
      }
      const existingMember = (currentMembers ?? []).find(
        (m) => String(m.email ?? '').trim().toLowerCase() === normalizedEmail,
      );

      const { data: firstTp } = await ctx.serviceClient
        .from('taxpayers')
        .select('tin')
        .eq('workspace_id', ctx.workspaceId)
        .limit(1)
        .maybeSingle();

      if (existingMember) {
        if (existingMember.role === 'admin' && role !== 'admin') {
          const otherAdmins = (currentMembers ?? []).filter(
            (m) => m.role === 'admin' && m.user_id !== existingMember.user_id,
          ).length;
          if (otherAdmins === 0) {
            return errorResponse(
              'Cannot demote the last admin in this workspace.',
              400,
            );
          }
        }

        const { data: updatedMember, error: updErr } = await ctx.serviceClient
          .from('workspace_members')
          .update({ role })
          .eq('id', existingMember.id)
          .eq('workspace_id', ctx.workspaceId)
          .select('id, user_id, email, role, created_at')
          .single();

        if (updErr || !updatedMember) {
          return safeInternalError(updErr, 'eis-workspace:upsert_member_update');
        }

        await appendAuditEntry(ctx.serviceClient, {
          workspaceId: ctx.workspaceId,
          actorId: ctx.user.id,
          actor: ctx.actor,
          action: 'UPSERT_WORKSPACE_MEMBER',
          taxpayerTin: String(firstTp?.tin ?? '000000000'),
          entityType: 'WorkspaceMember',
          entityId: String(updatedMember.user_id),
          details: `Updated role to "${role}" for ${updatedMember.email}.`,
        });

        return jsonResponse({
          id: updatedMember.id,
          userId: updatedMember.user_id,
          email: updatedMember.email,
          role: updatedMember.role,
          createdAt: updatedMember.created_at,
          invited: false,
        });
      }

      const tokenBytes = crypto.getRandomValues(new Uint8Array(24));
      const tokenHex = Array.from(tokenBytes)
        .map((b) => b.toString(16).padStart(2, '0'))
        .join('');
      const inviteToken = `eis_inv_${tokenHex}`;
      const tokenHash = await sha256Hex(inviteToken);
      const expiresAt = new Date(
        Date.now() + 7 * 24 * 60 * 60 * 1000,
      ).toISOString();

      const { data: invite, error: invErr } = await ctx.serviceClient
        .from('workspace_invites')
        .insert({
          workspace_id: ctx.workspaceId,
          email: normalizedEmail,
          role,
          token_hash: tokenHash,
          invited_by: ctx.user.id,
          expires_at: expiresAt,
        })
        .select('id, email, role, expires_at, created_at')
        .single();

      if (invErr || !invite) {
        return safeInternalError(invErr, 'eis-workspace:create_invite');
      }

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: 'INVITE_WORKSPACE_MEMBER',
        taxpayerTin: String(firstTp?.tin ?? '000000000'),
        entityType: 'WorkspaceInvite',
        entityId: String(invite.id),
        details: `Created 7-day "${role}" invite for ${normalizedEmail}.`,
      });

      return jsonResponse(
        {
          id: invite.id,
          userId: '',
          email: invite.email,
          role: invite.role,
          createdAt: invite.created_at,
          invited: true,
          inviteToken,
          expiresAt: invite.expires_at,
        },
        201,
      );
    }

    if (action === 'dashboard') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
      });
      const taxpayerId =
        body['taxpayerId'] != null ? String(body['taxpayerId']) : null;

      const [
        { data: wsMeta },
        { data: gw },
        { count: taxpayerCount },
        invRes,
        auditRes,
        { count: dlqOpenCount },
        { count: activeConnectionsCount },
        { count: openAlertsCount },
        { data: lastRecon },
      ] = await Promise.all([
        ctx.serviceClient
          .from('workspaces')
          .select('require_mfa')
          .eq('id', ctx.workspaceId)
          .maybeSingle(),
        ctx.serviceClient
          .from('gateway_configs')
          .select('mode, simulate_outage, cert_endpoint, prod_endpoint')
          .eq('workspace_id', ctx.workspaceId)
          .maybeSingle(),
        ctx.serviceClient
          .from('taxpayers')
          .select('id', { count: 'exact', head: true })
          .eq('workspace_id', ctx.workspaceId),
        /*
        (() => {
          let q = ctx.serviceClient
            .from('invoices')
            .select(
              'status, direction, doc_type, source_system, net_sales, vat_amt, withholding_tax_amt, three_day_deadline_at',
            )
            .eq('workspace_id', ctx.workspaceId);
          if (taxpayerId) q = q.eq('taxpayer_id', taxpayerId);
          return q;
        })(),
        */
        // Gene - Dec, 25, 2026: paginate dashboard invoices past PostgREST 1000-row limit
        fetchAllPaginated((from, to) => {
          let q = ctx.serviceClient
            .from('invoices')
            .select(
              'status, direction, doc_type, source_system, net_sales, vat_amt, withholding_tax_amt, three_day_deadline_at',
            )
            .eq('workspace_id', ctx.workspaceId);
          if (taxpayerId) q = q.eq('taxpayer_id', taxpayerId);
          return q.order('created_at', { ascending: false }).range(from, to);
        }),
        ctx.serviceClient.rpc('verify_workspace_audit_trail', {
          p_workspace_id: ctx.workspaceId,
        }),
        ctx.serviceClient
          .from('dead_letter_queue')
          .select('id', { count: 'exact', head: true })
          .eq('workspace_id', ctx.workspaceId)
          .eq('status', 'OPEN'),
        ctx.serviceClient
          .from('erp_connections')
          .select('id', { count: 'exact', head: true })
          .eq('workspace_id', ctx.workspaceId)
          .eq('status', 'ACTIVE'),
        ctx.serviceClient
          .from('compliance_alerts')
          .select('id', { count: 'exact', head: true })
          .eq('workspace_id', ctx.workspaceId)
          .eq('is_resolved', false),
        ctx.serviceClient
          .from('reconciliation_runs')
          .select('status, variance_amt, created_at')
          .eq('workspace_id', ctx.workspaceId)
          .order('created_at', { ascending: false })
          .limit(1)
          .maybeSingle(),
      ]);

      if (invRes.error) {
        // return errorResponse(`Failed to load dashboard invoices: ${invRes.error.message}`, 500);
        return safeInternalError(invRes.error, 'eis-workspace:dashboard');
      }

      const invs = invRes.data ?? [];
      let transmitted = 0;
      let queuedRetry = 0;
      let rejected = 0;
      let slaAtRiskCount = 0;
      let totalSalesCents = 0;
      let totalOutputVatCents = 0;
      let totalCwtCents = 0;
      const bySource: Record<string, number> = {};

      for (const inv of invs) {
        if (inv.status === 'TRANSMITTED') transmitted += 1;
        else if (inv.status === 'QUEUED_RETRY') {
          queuedRetry += 1;
          const dlMs = new Date(String(inv.three_day_deadline_at ?? '')).getTime();
          if (!Number.isNaN(dlMs) && dlMs - Date.now() <= 24 * 60 * 60 * 1000) {
            slaAtRiskCount += 1;
          }
        } else if (inv.status === 'REJECTED') rejected += 1;

        // if (inv.direction === 'SALES' && inv.doc_type !== '03') {
        //   totalSalesCents += toCents(Number(inv.net_sales ?? 0));
        //   totalOutputVatCents += toCents(Number(inv.vat_amt ?? 0));
        // }
        // totalCwtCents += toCents(Number(inv.withholding_tax_amt ?? 0));
        // Gene - Dec, 23, 2026: exclude REJECTED docs and subtract Credit Memos from financial totals
        if (inv.status !== 'REJECTED') {
          const sign = inv.doc_type === '03' ? -1 : 1;
          if (inv.direction === 'SALES') {
            totalSalesCents += sign * toCents(Number(inv.net_sales ?? 0));
            totalOutputVatCents += sign * toCents(Number(inv.vat_amt ?? 0));
          }
          totalCwtCents += sign * toCents(Number(inv.withholding_tax_amt ?? 0));
        }
        const src = String(inv.source_system ?? 'IES_UI');
        bySource[src] = (bySource[src] ?? 0) + 1;
      }

      const auditChain = (auditRes.data as Record<string, unknown> | null) ?? {
        valid: true,
        totalEntries: 0,
        brokenAtSeq: null,
      };

      return jsonResponse({
        // Gene - Dec, 25, 2026: include workspace requireMfa flag in dashboard payload
        requireMfa: wsMeta?.require_mfa === true,
        gatewayConfig: {
          mode: String(gw?.mode ?? 'MOCK_BIR_SIMULATOR'),
          simulateOutage: gw?.simulate_outage === true,
          certEndpoint: String(
            gw?.cert_endpoint ??
              'https://eis-cert.bir.gov.ph/api/v2.01/invoices',
          ),
          prodEndpoint: String(
            gw?.prod_endpoint ?? 'https://eis.bir.gov.ph/api/v2.01/invoices',
          ),
        },
        taxpayerCount: taxpayerCount ?? 0,
        invoiceCounts: {
          total: invs.length,
          transmitted,
          queuedRetry,
          rejected,
        },
        financialsPhp: {
          totalSales: fromCents(totalSalesCents),
          totalOutputVat: fromCents(totalOutputVatCents),
          totalCwt: fromCents(totalCwtCents),
        },
        bySource,
        auditChain,
        atcCatalog: Object.values(birAtcCatalog),
        middlewareStats: {
          dlqOpenCount: dlqOpenCount ?? 0,
          activeConnectionsCount: activeConnectionsCount ?? 0,
          slaAtRiskCount,
          openAlertsCount: openAlertsCount ?? 0,
          lastReconStatus: lastRecon?.status ?? 'NONE',
          lastReconVariance: Number(lastRecon?.variance_amt ?? 0),
        },
      });
    }

    if (action === 'update_gateway_config') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
        allowedRoles: ['admin', 'security_officer'],
      });
      const { data: cur } = await ctx.serviceClient
        .from('gateway_configs')
        .select('*')
        .eq('workspace_id', ctx.workspaceId)
        .maybeSingle();

      const nextMode =
        body['mode'] != null
          ? String(body['mode'])
          : String(cur?.mode ?? 'MOCK_BIR_SIMULATOR');
      // Gene - Dec, 23, 2026: validate gateway mode before upsert
      const allowedGatewayModes = [
        'MOCK_BIR_SIMULATOR',
        'BIR_CERT_SANDBOX',
        'BIR_PRODUCTION',
      ];
      if (!allowedGatewayModes.includes(nextMode)) {
        return errorResponse(
          `Invalid gateway mode "${nextMode}". Allowed: ${allowedGatewayModes.join(', ')}.`,
          400,
        );
      }
      const nextOutage =
        typeof body['simulateOutage'] === 'boolean'
          ? (body['simulateOutage'] as boolean)
          : cur?.simulate_outage === true;

      const { data: updated, error: updErr } = await ctx.serviceClient
        .from('gateway_configs')
        .upsert(
          {
            workspace_id: ctx.workspaceId,
            mode: nextMode,
            simulate_outage: nextOutage,
            updated_by: ctx.user.id,
            updated_at: new Date().toISOString(),
          },
          { onConflict: 'workspace_id' },
        )
        .select('*')
        .single();

      if (updErr || !updated) {
        // return errorResponse(`Failed to update gateway config: ${updErr?.message}`, 500);
        return safeInternalError(updErr, 'eis-workspace:update_gateway');
      }

      const { data: firstTp } = await ctx.serviceClient
        .from('taxpayers')
        .select('tin')
        .eq('workspace_id', ctx.workspaceId)
        .limit(1)
        .maybeSingle();

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: 'UPDATE_BIR_GATEWAY',
        taxpayerTin: String(firstTp?.tin ?? '000000000'),
        entityType: 'GatewayConfig',
        entityId: nextMode,
        details: `Gateway Mode=${nextMode}, SimulateOutage=${nextOutage}`,
      });

      return jsonResponse({
        mode: updated.mode,
        simulateOutage: updated.simulate_outage,
        certEndpoint: updated.cert_endpoint,
        prodEndpoint: updated.prod_endpoint,
      });
    }

    if (action === 'create_webhook_key') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
        allowedRoles: ['admin', 'security_officer'],
        rateLimit: {
          bucketSuffix: 'create_webhook_key',
          limitPerMin: 20,
          failClosed: true,
        },
      });
      const connector = String(body['connector'] ?? 'generic_pos').toLowerCase();
      if (!(supportedConnectors as readonly string[]).includes(connector)) {
        return errorResponse(`Unsupported webhook key connector: ${connector}`, 400);
      }
      const label = String(body['label'] ?? `${connector} integration`).trim();
      const rawRate = Number(body['rateLimitPerMin'] ?? 120);
      const rateLimitPerMin = Number.isFinite(rawRate)
        ? Math.max(10, Math.min(2000, Math.trunc(rawRate)))
        : 120;
      const expiresInDays =
        body['expiresInDays'] != null ? Number(body['expiresInDays']) : null;
      const expiresAt =
        expiresInDays != null && Number.isFinite(expiresInDays) && expiresInDays > 0
          ? new Date(
              Date.now() + Math.min(3650, expiresInDays) * 24 * 60 * 60 * 1000,
            ).toISOString()
          : null;

      let connectionId: string | null =
        body['connectionId'] != null ? String(body['connectionId']).trim() : null;
      if (connectionId && connectionId.length > 0) {
        const { data: connRow } = await ctx.serviceClient
          .from('erp_connections')
          .select('id')
          .eq('id', connectionId)
          .eq('workspace_id', ctx.workspaceId)
          .maybeSingle();
        if (!connRow) {
          return errorResponse('Linked ERP connection not found in workspace.', 404);
        }
      } else {
        const { data: autoConn } = await ctx.serviceClient
          .from('erp_connections')
          .select('id')
          .eq('workspace_id', ctx.workspaceId)
          .eq('connector', connector)
          .limit(1)
          .maybeSingle();
        connectionId = autoConn ? String(autoConn.id) : null;
      }

      // Gene - Dec, 23, 2026: validate and persist optional allowedCidrs on API keys
      const rawCidrs = Array.isArray(body['allowedCidrs'])
        ? body['allowedCidrs']
            .map((c) => String(c).trim())
            .filter(Boolean)
        : [];
      for (const cidr of rawCidrs) {
        // if (!/^[0-9a-fA-F.:]+(\/\d{1,3})?$/.test(cidr)) {
        if (!isValidIpOrCidr(cidr)) {
          return errorResponse(`Invalid IP/CIDR entry: ${cidr}`, 400);
        }
      }

      const rawBytes = crypto.getRandomValues(new Uint8Array(24));
      const rawHex = Array.from(rawBytes)
        .map((b) => b.toString(16).padStart(2, '0'))
        .join('');
      const apiKey = `eis_wh_${rawHex}`;
      const keyHash = await sha256Hex(apiKey);
      const keyPrefix = apiKey.slice(0, 14);

      const { error } = await ctx.serviceClient.from('erp_webhook_keys').insert({
        workspace_id: ctx.workspaceId,
        connection_id: connectionId,
        connector,
        label,
        key_prefix: keyPrefix,
        key_hash: keyHash,
        is_active: true,
        expires_at: expiresAt,
        rate_limit_per_min: rateLimitPerMin,
        allowed_cidrs: rawCidrs,
        created_by: ctx.user.id,
      });

      if (error) {
        // return errorResponse(`Failed to create webhook key: ${error.message}`, 500);
        return safeInternalError(error, 'eis-workspace:create_webhook_key');
      }

      const { data: firstTp } = await ctx.serviceClient
        .from('taxpayers')
        .select('tin')
        .eq('workspace_id', ctx.workspaceId)
        .limit(1)
        .maybeSingle();

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: 'CREATE_WEBHOOK_KEY',
        taxpayerTin: String(firstTp?.tin ?? '000000000'),
        entityType: 'ErpWebhookKey',
        entityId: keyPrefix,
        details: `Created scoped ${connector} webhook API key (${label}, prefix ${keyPrefix}, rateLimit=${rateLimitPerMin}/min).`,
      });

      return jsonResponse({
        apiKey,
        keyPrefix,
        connector,
        label,
        connectionId,
        expiresAt,
        rateLimitPerMin,
      }, 201);
    }

    // Gene - Dec, 4, 2026: list and revoke ERP/desktop bridge webhook keys
    if (action === 'list_webhook_keys') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
        allowedRoles: ['admin', 'security_officer'],
      });
      const { data: keys, error } = await ctx.serviceClient
        .from('erp_webhook_keys')
        .select('id, connection_id, connector, label, key_prefix, is_active, expires_at, last_used_at, rate_limit_per_min, created_at')
        .eq('workspace_id', ctx.workspaceId)
        .order('created_at', { ascending: false });

      if (error) {
        // return errorResponse(`Failed to load webhook keys: ${error.message}`, 500);
        return safeInternalError(error, 'eis-workspace:list_webhook_keys');
      }

      return jsonResponse({
        keys: (keys ?? []).map((k) => ({
          id: k.id,
          connectionId: k.connection_id,
          connector: k.connector,
          label: k.label,
          keyPrefix: k.key_prefix,
          isActive: k.is_active === true,
          expiresAt: k.expires_at,
          lastUsedAt: k.last_used_at,
          rateLimitPerMin: Number(k.rate_limit_per_min ?? 120),
          createdAt: k.created_at,
        })),
      });
    }

    if (action === 'revoke_webhook_key') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
        allowedRoles: ['admin', 'security_officer'],
      });
      const keyId = String(body['keyId'] ?? '').trim();
      if (!keyId) {
        return errorResponse('keyId is required.', 400);
      }

      const { data: revoked, error } = await ctx.serviceClient
        .from('erp_webhook_keys')
        .update({ is_active: false })
        .eq('id', keyId)
        .eq('workspace_id', ctx.workspaceId)
        .select('id, connector, label, key_prefix')
        .maybeSingle();

      if (error) {
        // return errorResponse(`Failed to revoke webhook key: ${error.message}`, 500);
        return safeInternalError(error, 'eis-workspace:revoke_webhook_key');
      }
      if (!revoked) {
        return errorResponse('Webhook key not found in workspace.', 404);
      }

      const { data: firstTp } = await ctx.serviceClient
        .from('taxpayers')
        .select('tin')
        .eq('workspace_id', ctx.workspaceId)
        .limit(1)
        .maybeSingle();

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: 'REVOKE_WEBHOOK_KEY',
        taxpayerTin: String(firstTp?.tin ?? '000000000'),
        entityType: 'ErpWebhookKey',
        entityId: String(revoked.key_prefix),
        details: `Revoked ${revoked.connector} webhook API key (${revoked.label}, prefix ${revoked.key_prefix}).`,
      });

      return jsonResponse({
        id: revoked.id,
        revoked: true,
      });
    }

    // Gene - Dec, 5, 2026: record MFA, password, global sign-out, and idle lock events in Annex B audit trail
    if (action === 'log_auth_event') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
        rateLimit: { bucketSuffix: 'log_auth_event', limitPerMin: 30 },
      });
      const eventType = String(body['eventType'] ?? '').trim().toUpperCase();
      const allowedEvents = [
        'MFA_ENROLLED',
        'MFA_UNENROLLED',
        'PASSWORD_CHANGED',
        'SIGN_OUT_ALL',
        'SESSION_IDLE_TIMEOUT',
      ];
      if (!allowedEvents.includes(eventType)) {
        return errorResponse('Unsupported auth security event.', 400);
      }
      const details = String(
        body['details'] ?? `Account security event: ${eventType}`,
      )
        .trim()
        .slice(0, 300);

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: eventType,
        taxpayerTin: '000000000',
        entityType: 'AuthSession',
        entityId: ctx.user.id,
        details,
      });

      return jsonResponse({ ok: true });
    }

    // Gene - Dec, 25, 2026: toggle workspace MFA enforcement and log to Annex B audit trail
    if (action === 'update_security_policy') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
        allowedRoles: ['admin', 'security_officer'],
        rateLimit: {
          bucketSuffix: 'security_policy',
          limitPerMin: 20,
          failClosed: true,
        },
      });
      if (typeof body['requireMfa'] !== 'boolean') {
        return errorResponse('requireMfa boolean is required.', 400);
      }
      const requireMfa = body['requireMfa'] as boolean;

      const { data: updatedWs, error: updErr } = await ctx.serviceClient
        .from('workspaces')
        .update({ require_mfa: requireMfa })
        .eq('id', ctx.workspaceId)
        .select('id, code, name, require_mfa')
        .single();

      if (updErr || !updatedWs) {
        return safeInternalError(updErr, 'eis-workspace:update_security_policy');
      }

      const { data: firstTp } = await ctx.serviceClient
        .from('taxpayers')
        .select('tin')
        .eq('workspace_id', ctx.workspaceId)
        .limit(1)
        .maybeSingle();

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: 'UPDATE_SECURITY_POLICY',
        taxpayerTin: String(firstTp?.tin ?? '000000000'),
        entityType: 'Workspace',
        entityId: String(updatedWs.id),
        details: `Updated workspace requireMfa=${requireMfa}`,
      });

      return jsonResponse({
        workspaceId: updatedWs.id,
        workspaceCode: updatedWs.code,
        workspaceName: updatedWs.name,
        requireMfa: updatedWs.require_mfa === true,
      });
    }

    // Gene - Dec, 25, 2026: consent-based invite acceptance, listing, and revocation actions
    if (action === 'accept_invite') {
      const { user, serviceClient } = await requireAuthenticatedUser(req);
      await enforceRateLimit(
        serviceClient,
        `user-accept-invite:${user.id}`,
        10,
        { failClosed: true },
      );
      const rawToken = String(body['inviteToken'] ?? '').trim();
      if (!rawToken) {
        return errorResponse('inviteToken is required.', 400);
      }
      const tokenHash = await sha256Hex(rawToken);
      const { data: invite, error: findErr } = await serviceClient
        .from('workspace_invites')
        // .select('id, workspace_id, email, role, expires_at, accepted_at, revoked_at, workspaces(id, code, name)')
        .select('id, workspace_id, email, role, expires_at, accepted_at, revoked_at, workspaces(id, code, name, require_mfa)')
        .eq('token_hash', tokenHash)
        .maybeSingle();

      if (findErr) {
        return safeInternalError(findErr, 'eis-workspace:accept_invite_lookup');
      }
      if (!invite || invite.accepted_at || invite.revoked_at) {
        return errorResponse('Invite token is invalid or already used.', 404);
      }
      if (new Date(String(invite.expires_at)).getTime() <= Date.now()) {
        return errorResponse('Invite token has expired.', 410);
      }

      const callerEmail = (user.email ?? '').trim().toLowerCase();
      if (!callerEmail || callerEmail !== String(invite.email).trim().toLowerCase()) {
        return errorResponse(
          'This invitation is issued for a different email address.',
          403,
        );
      }

      const { data: member, error: joinErr } = await serviceClient
        .from('workspace_members')
        .upsert(
          {
            workspace_id: invite.workspace_id,
            user_id: user.id,
            email: user.email ?? invite.email,
            role: invite.role,
          },
          { onConflict: 'workspace_id,user_id' },
        )
        .select('id, workspace_id, user_id, email, role, created_at')
        .single();

      if (joinErr || !member) {
        return safeInternalError(joinErr, 'eis-workspace:accept_invite_join');
      }

      await serviceClient
        .from('workspace_invites')
        .update({ accepted_at: new Date().toISOString() })
        .eq('id', invite.id);

      const { data: firstTp } = await serviceClient
        .from('taxpayers')
        .select('tin')
        .eq('workspace_id', invite.workspace_id)
        .limit(1)
        .maybeSingle();

      await appendAuditEntry(serviceClient, {
        workspaceId: String(invite.workspace_id),
        actorId: user.id,
        actor: user.email ?? user.id,
        action: 'ACCEPT_WORKSPACE_INVITE',
        taxpayerTin: String(firstTp?.tin ?? '000000000'),
        entityType: 'WorkspaceMember',
        entityId: user.id,
        details: `Accepted "${invite.role}" workspace invite.`,
      });

      // const ws = (invite.workspaces ?? {}) as Record<string, unknown>;
      // Gene - Dec, 29, 2026: unwrap joined workspace array/object safely for Deno type checking
      const ws = unwrapJoinedRecord(invite.workspaces);
      return jsonResponse({
        membership: {
          workspaceId: member.workspace_id,
          workspaceCode: String(ws['code'] ?? ''),
          workspaceName: String(ws['name'] ?? ''),
          role: member.role,
          email: member.email,
          requireMfa: ws['require_mfa'] === true,
        },
      });
    }

    if (action === 'list_invites') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
        allowedRoles: ['admin'],
      });
      const { data: rows, error } = await ctx.serviceClient
        .from('workspace_invites')
        .select('id, email, role, expires_at, accepted_at, revoked_at, created_at')
        .eq('workspace_id', ctx.workspaceId)
        .is('accepted_at', null)
        .is('revoked_at', null)
        .order('created_at', { ascending: false });
      if (error) {
        return safeInternalError(error, 'eis-workspace:list_invites');
      }
      return jsonResponse({
        invites: (rows ?? []).map((r) => ({
          id: r.id,
          email: r.email,
          role: r.role,
          expiresAt: r.expires_at,
          createdAt: r.created_at,
        })),
      });
    }

    if (action === 'revoke_invite') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
        allowedRoles: ['admin'],
      });
      const inviteId = String(body['inviteId'] ?? '').trim();
      if (!inviteId) {
        return errorResponse('inviteId is required.', 400);
      }
      const { data: revoked, error } = await ctx.serviceClient
        .from('workspace_invites')
        .update({ revoked_at: new Date().toISOString() })
        .eq('id', inviteId)
        .eq('workspace_id', ctx.workspaceId)
        .is('accepted_at', null)
        .select('id, email')
        .maybeSingle();
      if (error) {
        return safeInternalError(error, 'eis-workspace:revoke_invite');
      }
      if (!revoked) {
        return errorResponse('Pending invite not found.', 404);
      }
      return jsonResponse({ id: revoked.id, revoked: true });
    }

    // Gene - Dec, 30, 2026: custom chart of accounts and fiscal period close/lock routes
    if (action === 'list_coa') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
      });
      const customAccounts = await loadWorkspaceCustomAccounts(
        ctx.serviceClient,
        ctx.workspaceId,
      );
      return jsonResponse({
        accounts: mergeChartOfAccounts(customAccounts),
      });
    }

    if (action === 'upsert_coa') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
        allowedRoles: ['admin', 'accountant'],
      });
      let validated: ChartOfAccountItem;
      try {
        validated = validateCustomAccount({
          code: String(body['code'] ?? ''),
          name: String(body['name'] ?? ''),
          category: String(body['category'] ?? ''),
          normalBalance:
            body['normalBalance'] != null
              ? String(body['normalBalance'])
              : null,
        });
      } catch (valErr) {
        return errorResponse(
          valErr instanceof Error ? valErr.message : String(valErr),
          400,
        );
      }

      const { data: saved, error } = await ctx.serviceClient
        .from('workspace_chart_of_accounts')
        .upsert(
          {
            workspace_id: ctx.workspaceId,
            code: validated.code,
            name: validated.name,
            category: validated.category,
            normal_balance: validated.normalBalance,
            is_system: false,
          },
          { onConflict: 'workspace_id,code' },
        )
        .select('code, name, category, normal_balance, is_system')
        .single();
      if (error || !saved) {
        return safeInternalError(error, 'eis-workspace:upsert_coa');
      }

      const { data: firstTp } = await ctx.serviceClient
        .from('taxpayers')
        .select('tin')
        .eq('workspace_id', ctx.workspaceId)
        .limit(1)
        .maybeSingle();
      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: 'UPSERT_CUSTOM_ACCOUNT',
        taxpayerTin: String(firstTp?.tin ?? '000000000'),
        entityType: 'ChartOfAccount',
        entityId: String(saved.code),
        details: `Upserted custom account ${saved.code} (${saved.name}).`,
      });

      return jsonResponse({
        account: {
          code: String(saved.code),
          name: String(saved.name),
          category: String(saved.category),
          normalBalance: String(saved.normal_balance),
          isSystem: saved.is_system === true,
        },
      });
    }

    if (action === 'list_period_locks') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
      });
      const tpFilter =
        body['taxpayerId'] != null ? String(body['taxpayerId']).trim() : '';
      let q = ctx.serviceClient
        .from('fiscal_period_locks')
        .select('*')
        .eq('workspace_id', ctx.workspaceId);
      if (tpFilter) q = q.eq('taxpayer_id', tpFilter);
      const { data, error } = await q.order('period_ym', { ascending: false });
      if (error) {
        return safeInternalError(error, 'eis-workspace:list_period_locks');
      }
      return jsonResponse({
        locks: (data ?? []).map((r) =>
          serializePeriodLockRow(r as Record<string, unknown>),
        ),
      });
    }

    if (action === 'close_period') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
        allowedRoles: ['admin', 'accountant'],
      });
      let taxpayerId =
        body['taxpayerId'] != null ? String(body['taxpayerId']).trim() : '';
      const periodYm = String(body['periodYm'] ?? '').trim();
      if (!periodYm) {
        return errorResponse('periodYm is required.', 400);
      }

      const tpQuery = taxpayerId
        ? ctx.serviceClient
            .from('taxpayers')
            .select('id, tin')
            .eq('id', taxpayerId)
            .eq('workspace_id', ctx.workspaceId)
            .maybeSingle()
        : ctx.serviceClient
            .from('taxpayers')
            .select('id, tin')
            .eq('workspace_id', ctx.workspaceId)
            .order('created_at', { ascending: true })
            .limit(1)
            .maybeSingle();
      const { data: tp, error: tpErr } = await tpQuery;
      if (tpErr || !tp) {
        return errorResponse('Taxpayer not found in workspace.', 404);
      }
      taxpayerId = String(tp.id);

      const [{ data: existingLocks }, jeRes, customAccounts] = await Promise.all([
        ctx.serviceClient
          .from('fiscal_period_locks')
          .select('taxpayer_id, period_ym, is_locked')
          .eq('workspace_id', ctx.workspaceId)
          .eq('taxpayer_id', taxpayerId),
        fetchAllPaginated((from, to) =>
          ctx.serviceClient
            .from('cas_journal_entries')
            .select('*, cas_journal_lines(*)')
            .eq('workspace_id', ctx.workspaceId)
            .eq('taxpayer_id', taxpayerId)
            .order('entry_date', { ascending: true })
            .range(from, to),
        ),
        loadWorkspaceCustomAccounts(ctx.serviceClient, ctx.workspaceId),
      ]);
      if (jeRes.error) {
        return safeInternalError(jeRes.error, 'eis-workspace:close_period_je');
      }

      const jeDrafts: Array<CasJournalEntryDraft & { taxpayerId: string }> = (
        jeRes.data ?? []
      ).map((r) => {
        const rawLines = Array.isArray(r.cas_journal_lines)
          ? (r.cas_journal_lines as Array<Record<string, unknown>>)
          : [];
        return {
          taxpayerId: String(r.taxpayer_id),
          bookType: String(r.book_type) as CasJournalEntryDraft['bookType'],
          entryDate: String(r.entry_date),
          referenceNo: String(r.reference_no),
          eisUniqueId: String(r.eis_unique_id),
          counterpartyName: String(r.counterparty_name),
          counterpartyTin:
            r.counterparty_tin != null ? String(r.counterparty_tin) : null,
          particulars: String(r.particulars),
          lines: rawLines.map((ln) => ({
            accountCode: String(ln['account_code']),
            accountName: String(ln['account_name']),
            debit: Number(ln['debit'] ?? 0),
            credit: Number(ln['credit'] ?? 0),
          })),
          totalDebit: Number(r.total_debit ?? 0),
          totalCredit: Number(r.total_credit ?? 0),
        };
      });

      let closed: ReturnType<typeof buildPeriodClosingEntry>;
      try {
        closed = buildPeriodClosingEntry({
          taxpayerId,
          periodYm,
          journalEntries: jeDrafts,
          existingLocks: (existingLocks ?? []).map((l) => ({
            taxpayerId: String(l.taxpayer_id),
            periodYm: String(l.period_ym),
            isLocked: l.is_locked === true,
          })),
          customAccounts,
        });
      } catch (valErr) {
        const msg = valErr instanceof Error ? valErr.message : String(valErr);
        return errorResponse(msg, msg.startsWith('PERIOD_LOCKED:') ? 409 : 400);
      }

      let closingEntryId: string | null = null;
      if (closed.closingEntry) {
        const ce = closed.closingEntry;
        const { data: jeRow, error: insErr } = await ctx.serviceClient
          .from('cas_journal_entries')
          .insert({
            workspace_id: ctx.workspaceId,
            taxpayer_id: taxpayerId,
            branch_cd: '0000',
            book_type: ce.bookType,
            entry_date: ce.entryDate,
            reference_no: ce.referenceNo,
            eis_unique_id: ce.eisUniqueId,
            counterparty_name: ce.counterpartyName,
            counterparty_tin: ce.counterpartyTin,
            particulars: ce.particulars,
            total_debit: ce.totalDebit,
            total_credit: ce.totalCredit,
            created_by: ctx.user.id,
          })
          .select('id')
          .single();
        if (insErr || !jeRow) {
          return safeInternalError(insErr, 'eis-workspace:close_period_insert_je');
        }
        closingEntryId = String(jeRow.id);

        const { error: lnErr } = await ctx.serviceClient
          .from('cas_journal_lines')
          .insert(
            ce.lines.map((ln, idx) => ({
              workspace_id: ctx.workspaceId,
              journal_entry_id: closingEntryId,
              line_no: idx + 1,
              account_code: ln.accountCode,
              account_name: ln.accountName,
              debit: ln.debit,
              credit: ln.credit,
            })),
          );
        if (lnErr) {
          return safeInternalError(lnErr, 'eis-workspace:close_period_lines');
        }
      }

      const { data: savedLock, error: lockErr } = await ctx.serviceClient
        .from('fiscal_period_locks')
        .upsert(
          {
            workspace_id: ctx.workspaceId,
            taxpayer_id: taxpayerId,
            period_ym: closed.lock.periodYm,
            is_locked: true,
            closing_entry_id: closingEntryId,
            net_income_transferred: closed.lock.netIncomeTransferred,
            locked_by: ctx.user.id,
            locked_at: new Date().toISOString(),
            unlocked_by: null,
            unlocked_at: null,
          },
          { onConflict: 'taxpayer_id,period_ym' },
        )
        .select('*')
        .single();
      if (lockErr || !savedLock) {
        return safeInternalError(lockErr, 'eis-workspace:close_period_lock');
      }

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: 'CLOSE_FISCAL_PERIOD',
        taxpayerTin: String(tp.tin),
        entityType: 'FiscalPeriodLock',
        entityId: String(savedLock.id),
        details: `Closed fiscal period ${closed.lock.periodYm}; net income PHP ${closed.lock.netIncomeTransferred.toFixed(2)} transferred to 3020.`,
      });

      return jsonResponse({
        lock: serializePeriodLockRow(savedLock as Record<string, unknown>),
      });
    }

    if (action === 'unlock_period') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId: requestedWorkspaceId,
        allowedRoles: ['admin', 'accountant'],
      });
      const taxpayerId = String(body['taxpayerId'] ?? '').trim();
      const periodYm = String(body['periodYm'] ?? '').trim();
      if (!taxpayerId || !periodYm) {
        return errorResponse('taxpayerId and periodYm are required.', 400);
      }

      const { data: existing, error: findErr } = await ctx.serviceClient
        .from('fiscal_period_locks')
        .select('*')
        .eq('workspace_id', ctx.workspaceId)
        .eq('taxpayer_id', taxpayerId)
        .eq('period_ym', periodYm)
        .eq('is_locked', true)
        .maybeSingle();
      if (findErr) {
        return safeInternalError(findErr, 'eis-workspace:unlock_period_find');
      }
      if (!existing) {
        return errorResponse(
          `No active fiscal period lock found for ${taxpayerId} (${periodYm}).`,
          404,
        );
      }

      if (existing.closing_entry_id) {
        const { data: closeJe } = await ctx.serviceClient
          .from('cas_journal_entries')
          .select('*, cas_journal_lines(*)')
          .eq('id', existing.closing_entry_id)
          .maybeSingle();
        if (closeJe) {
          const closeLines = Array.isArray(closeJe.cas_journal_lines)
            ? (closeJe.cas_journal_lines as Array<Record<string, unknown>>)
            : [];
          const { data: revRow, error: revErr } = await ctx.serviceClient
            .from('cas_journal_entries')
            .insert({
              workspace_id: ctx.workspaceId,
              taxpayer_id: taxpayerId,
              branch_cd: String(closeJe.branch_cd ?? '0000'),
              book_type: 'GJ',
              entry_date: String(closeJe.entry_date),
              reference_no: `CLOSE-REV-${periodYm}`,
              eis_unique_id: `CLOSE-REV-${periodYm}`,
              counterparty_name: 'Fiscal Period Reopen',
              particulars: `Reverse closing entry for reopened period ${periodYm}`,
              total_debit: Number(closeJe.total_credit ?? 0),
              total_credit: Number(closeJe.total_debit ?? 0),
              created_by: ctx.user.id,
            })
            .select('id')
            .single();
          if (revErr) {
            return safeInternalError(revErr, 'eis-workspace:unlock_period_rev');
          }
          if (revRow && closeLines.length > 0) {
            await ctx.serviceClient.from('cas_journal_lines').insert(
              closeLines.map((ln, idx) => ({
                workspace_id: ctx.workspaceId,
                journal_entry_id: revRow.id,
                line_no: idx + 1,
                account_code: ln['account_code'],
                account_name: ln['account_name'],
                debit: Number(ln['credit'] ?? 0),
                credit: Number(ln['debit'] ?? 0),
              })),
            );
          }
        }
      }

      const { data: unlocked, error: updErr } = await ctx.serviceClient
        .from('fiscal_period_locks')
        .update({
          is_locked: false,
          unlocked_by: ctx.user.id,
          unlocked_at: new Date().toISOString(),
        })
        .eq('id', existing.id)
        .eq('workspace_id', ctx.workspaceId)
        .select('*')
        .single();
      if (updErr || !unlocked) {
        return safeInternalError(updErr, 'eis-workspace:unlock_period_upd');
      }

      const { data: tp } = await ctx.serviceClient
        .from('taxpayers')
        .select('tin')
        .eq('id', taxpayerId)
        .maybeSingle();
      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: 'UNLOCK_FISCAL_PERIOD',
        taxpayerTin: String(tp?.tin ?? '000000000'),
        entityType: 'FiscalPeriodLock',
        entityId: String(unlocked.id),
        details: `Unlocked fiscal period ${periodYm}.`,
      });

      return jsonResponse({
        lock: serializePeriodLockRow(unlocked as Record<string, unknown>),
      });
    }

    await requireAuthenticatedUser(req);
    return errorResponse(`Unsupported workspace action: ${action}`, 400);
  } catch (err) {
    if (err instanceof HttpAuthError || err instanceof HttpSecurityError) {
      return errorResponse(err.message, err.status);
    }
    return safeInternalError(err, 'eis-workspace');
  }
  })();
  return withCors(req, response);
});
