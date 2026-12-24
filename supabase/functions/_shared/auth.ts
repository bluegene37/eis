// Gene - Nov, 24, 2026: Supabase JWT, Workspace RBAC, and scoped ERP webhook API-key verification.
// Gene - Dec, 5, 2026: enforce API key expiration, rate limits, and inbound HMAC webhook verification
import { createClient, type SupabaseClient, type User } from '@supabase/supabase-js';
import {
  enforceRateLimit,
  HttpSecurityError,
  // Gene - Dec, 23, 2026: import CIDR allowlist check for API keys
  isIpAllowedByCidrs,
  verifyInboundWebhookSignature,
} from './security.ts';
import { decryptVaultSecret } from './vault.ts';

export type EisUserRole =
  | 'admin'
  | 'accountant'
  | 'cashier'
  | 'auditor'
  | 'security_officer';

export interface WorkspaceMemberRow {
  id: string;
  workspace_id: string;
  user_id: string;
  email: string;
  role: EisUserRole;
}

export interface AuthContext {
  user: User;
  member: WorkspaceMemberRow;
  workspaceId: string;
  actor: string;
  serviceClient: SupabaseClient;
  // Gene - Dec, 5, 2026: track JWT assurance level and verified MFA status
  aal: 'aal1' | 'aal2';
  hasVerifiedMfa: boolean;
}

export function decodeJwtAal(token: string): 'aal1' | 'aal2' {
  try {
    const parts = token.split('.');
    if (parts.length < 2) return 'aal1';
    const b64 = parts[1].replace(/-/g, '+').replace(/_/g, '/');
    const pad = b64.length % 4 === 0 ? '' : '='.repeat(4 - (b64.length % 4));
    const jsonStr = atob(`${b64}${pad}`);
    const payload = JSON.parse(jsonStr) as Record<string, unknown>;
    return payload['aal'] === 'aal2' ? 'aal2' : 'aal1';
  } catch {
    return 'aal1';
  }
}

export interface WebhookOrUserAuthContext {
  workspaceId: string;
  actorId: string | null;
  actor: string;
  serviceClient: SupabaseClient;
  connectionId?: string | null;
  keyId?: string | null;
}

export function createServiceClient(): SupabaseClient {
  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  if (!supabaseUrl || !serviceRoleKey) {
    throw new Error('Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY in Edge Function environment.');
  }
  return createClient(supabaseUrl, serviceRoleKey, {
    auth: {
      autoRefreshToken: false,
      persistSession: false,
    },
  });
}

export class HttpAuthError extends Error {
  readonly status: number;
  constructor(message: string, status = 401) {
    super(message);
    this.status = status;
  }
}

export async function sha256Hex(input: string): Promise<string> {
  const bytes = new TextEncoder().encode(input);
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

/*
export async function requireAuthenticatedUser(
  req: Request,
): Promise<{ user: User; serviceClient: SupabaseClient }> {
  const authHeader = req.headers.get('Authorization') ?? '';
  const token = authHeader.startsWith('Bearer ')
    ? authHeader.slice('Bearer '.length).trim()
    : '';
  if (!token) {
    throw new HttpAuthError('Missing Authorization Bearer token.', 401);
  }

  const serviceClient = createServiceClient();
  const { data, error } = await serviceClient.auth.getUser(token);
  if (error || !data?.user) {
    throw new HttpAuthError('Invalid or expired authentication session.', 401);
  }
  return { user: data.user, serviceClient };
}
*/
// Gene - Dec, 5, 2026: enforce AAL2 on Edge Functions whenever user has a verified MFA factor
export async function requireAuthenticatedUser(req: Request): Promise<{
  user: User;
  serviceClient: SupabaseClient;
  aal: 'aal1' | 'aal2';
  hasVerifiedMfa: boolean;
}> {
  const authHeader = req.headers.get('Authorization') ?? '';
  const token = authHeader.startsWith('Bearer ')
    ? authHeader.slice('Bearer '.length).trim()
    : '';
  if (!token) {
    throw new HttpAuthError('Missing Authorization Bearer token.', 401);
  }

  const serviceClient = createServiceClient();
  const { data, error } = await serviceClient.auth.getUser(token);
  if (error || !data?.user) {
    throw new HttpAuthError('Invalid or expired authentication session.', 401);
  }

  const rawFactors = (data.user as { factors?: unknown }).factors;
  const factors = Array.isArray(rawFactors) ? rawFactors : [];
  const hasVerifiedMfa = factors.some(
    (f) =>
      f != null &&
      typeof f === 'object' &&
      (f as Record<string, unknown>)['status'] === 'verified',
  );
  const aal = decodeJwtAal(token);

  if (hasVerifiedMfa && aal !== 'aal2') {
    throw new HttpAuthError(
      'MFA_REQUIRED: Complete two-factor authentication before accessing workspace data.',
      403,
    );
  }

  return { user: data.user, serviceClient, aal, hasVerifiedMfa };
}

/*
export async function requireWorkspaceAuth(
  req: Request,
  options?: {
    workspaceId?: string | null;
    allowedRoles?: EisUserRole[];
  },
): Promise<AuthContext> {
  const { user, serviceClient, aal, hasVerifiedMfa } =
    await requireAuthenticatedUser(req);
*/
// Gene - Dec, 24, 2026: add per-user rate limiting on authenticated workspace calls
export async function requireWorkspaceAuth(
  req: Request,
  options?: {
    workspaceId?: string | null;
    allowedRoles?: EisUserRole[];
    rateLimit?: {
      bucketSuffix?: string;
      limitPerMin?: number;
      failClosed?: boolean;
    };
  },
): Promise<AuthContext> {
  const { user, serviceClient, aal, hasVerifiedMfa } =
    await requireAuthenticatedUser(req);

  try {
    await enforceRateLimit(serviceClient, `user-ws:${user.id}`, 180);
    if (options?.rateLimit) {
      const suffix = options.rateLimit.bucketSuffix ?? 'action';
      const limit = options.rateLimit.limitPerMin ?? 60;
      await enforceRateLimit(
        serviceClient,
        `user-${suffix}:${user.id}`,
        limit,
        { failClosed: options.rateLimit.failClosed },
      );
    }
  } catch (err) {
    if (err instanceof HttpSecurityError) {
      throw new HttpAuthError(err.message, err.status);
    }
    throw err;
  }
  const requestedWorkspaceId = options?.workspaceId?.trim();

  let query = serviceClient
    .from('workspace_members')
    .select('id, workspace_id, user_id, email, role')
    .eq('user_id', user.id);

  if (requestedWorkspaceId) {
    query = query.eq('workspace_id', requestedWorkspaceId);
  } else {
    query = query.order('created_at', { ascending: true }).limit(1);
  }

  const { data, error } = await query.maybeSingle();
  if (error) {
    // throw new HttpAuthError(`Failed to verify workspace membership: ${error.message}`, 500);
    // Gene - Dec, 5, 2026: avoid returning raw DB error details in membership failure
    throw new HttpAuthError('Failed to verify workspace membership.', 500);
  }
  if (!data) {
    throw new HttpAuthError(
      requestedWorkspaceId
        ? 'You are not a member of the requested workspace.'
        : 'No workspace membership found. Create or join a workspace first.',
      403,
    );
  }

  const member = data as WorkspaceMemberRow;
  if (
    options?.allowedRoles &&
    options.allowedRoles.length > 0 &&
    !options.allowedRoles.includes(member.role)
  ) {
    throw new HttpAuthError(
      `Role "${member.role}" is not permitted for this action. Required: ${options.allowedRoles.join(', ')}.`,
      403,
    );
  }

  return {
    user,
    member,
    workspaceId: member.workspace_id,
    actor: user.email ?? member.email ?? user.id,
    serviceClient,
    aal,
    hasVerifiedMfa,
  };
}

export async function verifyWebhookOrUserAuth(
  req: Request,
  connector: string,
  workspaceId?: string | null,
  rawBodyText?: string,
): Promise<WebhookOrUserAuthContext> {
  const apiKey = req.headers.get('x-eis-api-key')?.trim();
  if (apiKey) {
    const serviceClient = createServiceClient();
    const hash = await sha256Hex(apiKey);
    const { data, error } = await serviceClient
      .from('erp_webhook_keys')
      // .select(
      //   'id, workspace_id, connection_id, connector, label, is_active, expires_at, rate_limit_per_min, created_by',
      // )
      // Gene - Dec, 23, 2026: fetch allowed_cidrs for IP allowlist enforcement
      .select(
        'id, workspace_id, connection_id, connector, label, is_active, expires_at, rate_limit_per_min, allowed_cidrs, created_by',
      )
      .eq('key_hash', hash)
      .eq('is_active', true)
      .maybeSingle();

    if (error || !data) {
      throw new HttpAuthError('Invalid or revoked X-EIS-API-Key.', 401);
    }
    if (
      data.expires_at &&
      new Date(String(data.expires_at)).getTime() <= Date.now()
    ) {
      throw new HttpAuthError('X-EIS-API-Key has expired.', 401);
    }
    if (
      data.connector !== connector &&
      data.connector !== 'generic_pos'
    ) {
      throw new HttpAuthError(
        `API key is scoped to connector "${data.connector}", not "${connector}".`,
        403,
      );
    }
    if (workspaceId && workspaceId !== data.workspace_id) {
      throw new HttpAuthError('API key does not belong to target workspace.', 403);
    }

    // Gene - Dec, 23, 2026: enforce per-key allowed_cidrs when configured
    const allowedCidrs = Array.isArray(data.allowed_cidrs)
      ? data.allowed_cidrs.map((c) => String(c))
      : [];
    if (allowedCidrs.length > 0) {
      const clientIp =
        req.headers.get('cf-connecting-ip')?.trim() ||
        req.headers.get('fly-client-ip')?.trim() ||
        req.headers.get('x-real-ip')?.trim() ||
        req.headers.get('x-forwarded-for')?.split(',')[0]?.trim() ||
        '';
      if (!isIpAllowedByCidrs(clientIp, allowedCidrs)) {
        throw new HttpAuthError(
          'Client IP is not allowed for this X-EIS-API-Key.',
          403,
        );
      }
    }

    try {
      await enforceRateLimit(
        serviceClient,
        `key:${data.id}`,
        Number(data.rate_limit_per_min ?? 120),
      );
    } catch (err) {
      if (err instanceof HttpSecurityError) {
        throw new HttpAuthError(err.message, err.status);
      }
      throw err;
    }

    /*
    // Check linked ERP connection HMAC settings if present or if signature header was sent.
    const connectionId = (data.connection_id as string | null) ?? null;
    if (connectionId && rawBodyText !== undefined) {
      const [{ data: conn }, { data: secRows }] = await Promise.all([
        serviceClient
          .from('erp_connections')
          .select('require_hmac, status')
          .eq('id', connectionId)
          .maybeSingle(),
        serviceClient.rpc('get_erp_connection_secret', {
          p_connection_id: connectionId,
        }),
      ]);
      if (conn?.status === 'PAUSED') {
        throw new HttpAuthError('ERP connection is currently paused.', 403);
      }
      const secRow = Array.isArray(secRows) ? secRows[0] : secRows;
      const encSecret = secRow?.encrypted_webhook_secret as string | undefined;
      const requireHmac = conn?.require_hmac === true;
      if (encSecret) {
        const plainSecret = await decryptVaultSecret(encSecret);
        try {
          await verifyInboundWebhookSignature({
            req,
            rawText: rawBodyText,
            connector,
            secret: plainSecret,
            required: requireHmac,
          });
        } catch (err) {
          if (err instanceof HttpSecurityError) {
            throw new HttpAuthError(err.message, err.status);
          }
          throw err;
        }
      } else if (requireHmac) {
        throw new HttpAuthError(
          'ERP connection requires HMAC verification, but no webhook secret is configured.',
          401,
        );
      }
    }
    */
    // Gene - Dec, 24, 2026: enforce PAUSED status and HMAC rules on both bound and target connector rows
    const boundConnectionId = (data.connection_id as string | null) ?? null;
    let targetConnectionId: string | null = null;
    if (!boundConnectionId || data.connector !== connector) {
      const { data: targetConn } = await serviceClient
        .from('erp_connections')
        .select('id')
        .eq('workspace_id', data.workspace_id)
        .eq('connector', connector)
        .limit(1)
        .maybeSingle();
      targetConnectionId = targetConn ? String(targetConn.id) : null;
    }

    const inspectConnection = async (id: string) => {
      const [{ data: conn }, { data: secRows }] = await Promise.all([
        serviceClient
          .from('erp_connections')
          .select('require_hmac, status')
          .eq('id', id)
          .maybeSingle(),
        serviceClient.rpc('get_erp_connection_secret', {
          p_connection_id: id,
        }),
      ]);
      const secRow = Array.isArray(secRows) ? secRows[0] : secRows;
      const encSecret = secRow?.encrypted_webhook_secret as string | undefined;
      return {
        paused: conn?.status === 'PAUSED',
        requireHmac: conn?.require_hmac === true,
        encSecret,
      };
    };

    const verifyForConnection = async (info: {
      requireHmac: boolean;
      encSecret: string | undefined;
    }) => {
      if (rawBodyText === undefined) return;
      if (info.encSecret) {
        const plainSecret = await decryptVaultSecret(info.encSecret);
        try {
          await verifyInboundWebhookSignature({
            req,
            rawText: rawBodyText,
            connector,
            secret: plainSecret,
            required: info.requireHmac,
          });
        } catch (err) {
          if (err instanceof HttpSecurityError) {
            throw new HttpAuthError(err.message, err.status);
          }
          throw err;
        }
      } else if (info.requireHmac) {
        throw new HttpAuthError(
          'ERP connection requires HMAC verification, but no webhook secret is configured.',
          401,
        );
      }
    };

    const boundInfo = boundConnectionId
      ? await inspectConnection(boundConnectionId)
      : null;
    const targetInfo =
      targetConnectionId && targetConnectionId !== boundConnectionId
        ? await inspectConnection(targetConnectionId)
        : null;

    if (boundInfo?.paused || targetInfo?.paused) {
      throw new HttpAuthError('ERP connection is currently paused.', 403);
    }

    if (targetInfo && (targetInfo.encSecret || targetInfo.requireHmac)) {
      await verifyForConnection(targetInfo);
    } else if (boundInfo) {
      await verifyForConnection(boundInfo);
    }

    const connectionId = targetConnectionId ?? boundConnectionId;

    // Best-effort update of last_used_at without blocking ingestion on transient DB errors.
    // serviceClient
    //   .from('erp_webhook_keys')
    //   .update({ last_used_at: new Date().toISOString() })
    //   .eq('id', data.id)
    //   .then(() => {});
    // Gene - Dec, 23, 2026: await last_used_at inside try/catch so isolate teardown does not drop it
    try {
      await serviceClient
        .from('erp_webhook_keys')
        .update({ last_used_at: new Date().toISOString() })
        .eq('id', data.id);
    } catch {
      // non-fatal
    }

    return {
      workspaceId: data.workspace_id as string,
      actorId: (data.created_by as string | null) ?? null,
      actor: `webhook.${connector}:${data.label}`,
      serviceClient,
      connectionId,
      keyId: String(data.id),
    };
  }

  const ctx = await requireWorkspaceAuth(req, {
    workspaceId,
    allowedRoles: ['admin', 'accountant'],
    // Gene - Dec, 24, 2026: limit authenticated connector ingestion calls per user
    rateLimit: { bucketSuffix: 'connectors', limitPerMin: 60 },
  });
  return {
    workspaceId: ctx.workspaceId,
    actorId: ctx.user.id,
    actor: ctx.actor,
    serviceClient: ctx.serviceClient,
    connectionId: null,
    keyId: null,
  };
}
