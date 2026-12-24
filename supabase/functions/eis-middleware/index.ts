// Gene - Dec, 5, 2026: Edge Function for middleware ERP connections, tax code mappings,
// counterparty directory, DLQ error workbench, signed outbound webhooks, 3-way reconciliation,
// BIR compliance permits, key rotation history, and SLA alerts.
// Gene - Dec, 24, 2026: require POST, DNS-checked URLs, strict enum/ATC validation, ownership checks, and rate limits
import {
  HttpAuthError,
  requireAuthenticatedUser,
  requireWorkspaceAuth,
} from '../_shared/auth.ts';
import {
  birAtcCatalog,
  normalizeBranchCd,
  normalizeTin9,
  parseCanonicalIngestInput,
} from '../_shared/bir_tax.ts';
import { errorResponse, handleCors, jsonResponse, withCors } from '../_shared/cors.ts';
import {
  appendAuditEntry,
  ingestAndTransmitInvoice,
} from '../_shared/invoice_pipeline.ts';
import {
  connectorTier,
  dispatchPendingOutboundWebhooks,
  runWorkspaceReconciliation,
  serializeReconciliationRun,
  supportedConnectors,
} from '../_shared/middleware_ops.ts';
import {
  assertSafeOutboundUrlResolved,
  HttpSecurityError,
  readBoundedJsonBody,
  safeInternalError,
} from '../_shared/security.ts';
import { encryptVaultSecret } from '../_shared/vault.ts';

// Gene - Dec, 5, 2026: add camelCase serializers so list and upsert actions return matching shapes
function serializeConnection(c: Record<string, unknown>) {
  return {
    id: c.id,
    workspaceId: c.workspace_id,
    taxpayerId: c.taxpayer_id,
    connector: c.connector,
    tier: c.tier,
    displayName: c.display_name,
    authMode: c.auth_mode,
    status: c.status,
    config: c.config ?? {},
    outboundWebhookUrl: c.outbound_webhook_url,
    autoTransmit: c.auto_transmit === true,
    requireHmac: c.require_hmac === true,
    lastSyncedAt: c.last_synced_at,
    syncedCount: Number(c.synced_count ?? 0),
    failedCount: Number(c.failed_count ?? 0),
  };
}

function serializeTaxMapping(m: Record<string, unknown>) {
  return {
    id: m.id,
    connector: m.connector,
    externalTaxCode: m.external_tax_code,
    birTaxClassification: m.bir_tax_classification,
    defaultAtcCode: m.default_atc_code,
    description: m.description,
    isActive: m.is_active === true,
  };
}

function serializeCounterparty(c: Record<string, unknown>) {
  return {
    id: c.id,
    kind: c.kind,
    tin: c.tin,
    branchCd: c.branch_cd,
    registeredName: c.registered_name,
    businessName: c.business_name,
    buyerCategory: c.buyer_category,
    defaultAtcCode: c.default_atc_code,
    address: c.address ?? {},
  };
}

function serializePermit(p: Record<string, unknown>) {
  return {
    id: p.id,
    taxpayerId: p.taxpayer_id,
    permitType: p.permit_type,
    permitNumber: p.permit_number,
    rdoCode: p.rdo_code,
    status: p.status,
    issuedAt: p.issued_at,
    expiresAt: p.expires_at,
    officerName: p.officer_name,
    officerEmail: p.officer_email,
    notes: p.notes,
  };
}

Deno.serve(async (req: Request) => {
  const response = await (async (): Promise<Response> => {
    const cors = handleCors(req);
    if (cors) return cors;

    try {
      if (req.method !== 'POST') {
        return errorResponse('Method not allowed. Use POST.', 405);
      }
      const { body } = await readBoundedJsonBody(req);
      const action = String(body['action'] ?? 'list_connections');
      const workspaceId =
        body['workspaceId'] != null ? String(body['workspaceId']) : null;

      if (action === 'list_connections') {
        const ctx = await requireWorkspaceAuth(req, { workspaceId });
        const { data, error } = await ctx.serviceClient
          .from('erp_connections')
          .select('*')
          .eq('workspace_id', ctx.workspaceId)
          .order('tier', { ascending: true })
          .order('display_name', { ascending: true });
        // if (error) return errorResponse(error.message, 500);
        // return jsonResponse({ connections: (data ?? []).map(...) });
        // Gene - Dec, 5, 2026: sanitize DB errors and reuse shared serializer
        if (error) {
          return safeInternalError(error, 'eis-middleware:list_connections');
        }

        return jsonResponse({
          connections: (data ?? []).map((c) =>
            serializeConnection(c as Record<string, unknown>),
          ),
        });
      }

      if (action === 'upsert_connection') {
        const ctx = await requireWorkspaceAuth(req, {
          workspaceId,
          allowedRoles: ['admin', 'accountant', 'security_officer'],
        });
        const connector = String(body['connector'] ?? '').toLowerCase();
        if (!(supportedConnectors as readonly string[]).includes(connector)) {
          return errorResponse(`Unsupported connector: ${connector}`, 400);
        }
        const displayName = String(
          body['displayName'] ?? connector.toUpperCase(),
        ).trim();
        const outboundUrlRaw =
          body['outboundWebhookUrl'] != null
            ? String(body['outboundWebhookUrl']).trim()
            : '';
        if (outboundUrlRaw.length > 0) {
          // assertSafeOutboundUrl(outboundUrlRaw);
          await assertSafeOutboundUrlResolved(outboundUrlRaw);
        }

        /*
        const record = {
          ...(body['id'] ? { id: String(body['id']) } : {}),
          workspace_id: ctx.workspaceId,
          ...
        };
        const { data: saved, error } = await ctx.serviceClient
          .from('erp_connections')
          .upsert(record)
          .select('*')
          .single();
        if (error || !saved) {
          return errorResponse(
            `Failed to save connection: ${error?.message}`,
            500,
          );
        }
        */
        // Gene - Dec, 5, 2026: split update vs insert so service_role cannot overwrite another workspace by id
        // Gene - Dec, 23, 2026: normalize and validate status, authMode, and taxpayerId workspace ownership
        const rawStatus = String(body['status'] ?? 'ACTIVE').toUpperCase();
        const connStatus = rawStatus === 'CONNECTED' ? 'ACTIVE' : rawStatus;
        if (!['ACTIVE', 'PAUSED', 'ERROR'].includes(connStatus)) {
          return errorResponse(`Invalid connection status: ${connStatus}`, 400);
        }
        const rawAuthMode = String(body['authMode'] ?? 'api_key').toLowerCase();
        const authMode =
          rawAuthMode === 'hmac_sha256'
            ? 'hmac_webhook'
            : rawAuthMode === 'webhook_key'
            ? 'api_key'
            : rawAuthMode;
        if (
          !['api_key', 'hmac_webhook', 'oauth2', 'desktop_agent'].includes(
            authMode,
          )
        ) {
          return errorResponse(`Invalid authMode: ${authMode}`, 400);
        }
        const connTaxpayerId =
          body['taxpayerId'] != null && String(body['taxpayerId']).trim().length > 0
            ? String(body['taxpayerId']).trim()
            : null;
        if (connTaxpayerId) {
          const { data: tpCheck } = await ctx.serviceClient
            .from('taxpayers')
            .select('id')
            .eq('id', connTaxpayerId)
            .eq('workspace_id', ctx.workspaceId)
            .maybeSingle();
          if (!tpCheck) {
            return errorResponse('Taxpayer not found in workspace.', 404);
          }
        }
        const connId = body['id'] != null ? String(body['id']).trim() : '';
        const connFields = {
          taxpayer_id: connTaxpayerId,
          connector,
          tier: String(body['tier'] ?? connectorTier(connector)).toLowerCase(),
          display_name: displayName,
          auth_mode: authMode,
          status: connStatus,
          config:
            body['config'] && typeof body['config'] === 'object'
              ? body['config']
              : {},
          outbound_webhook_url: outboundUrlRaw.length > 0 ? outboundUrlRaw : null,
          auto_transmit: body['autoTransmit'] !== false,
          require_hmac: body['requireHmac'] === true,
          updated_at: new Date().toISOString(),
        };

        const connRes = connId.length > 0
          ? await ctx.serviceClient
              .from('erp_connections')
              .update(connFields)
              .eq('id', connId)
              .eq('workspace_id', ctx.workspaceId)
              .select('*')
              .maybeSingle()
          : await ctx.serviceClient
              .from('erp_connections')
              .insert({
                ...connFields,
                workspace_id: ctx.workspaceId,
                created_by: ctx.user.id,
              })
              .select('*')
              .single();

        if (connRes.error) {
          return safeInternalError(
            connRes.error,
            'eis-middleware:upsert_connection',
          );
        }
        const saved = connRes.data;
        if (!saved) {
          return errorResponse('Connection not found.', 404);
        }

        const inboundSecret =
          body['webhookSecret'] != null
            ? String(body['webhookSecret']).trim()
            : '';
        const outboundSecret =
          body['outboundSecret'] != null
            ? String(body['outboundSecret']).trim()
            : '';
        if (inboundSecret.length > 0 || outboundSecret.length > 0) {
          // await ctx.serviceClient.rpc('upsert_erp_connection_secret', {
          const { error: secErr } = await ctx.serviceClient.rpc(
            'upsert_erp_connection_secret',
            {
              p_connection_id: saved.id,
              p_workspace_id: ctx.workspaceId,
              p_encrypted_webhook_secret:
                inboundSecret.length > 0
                  ? await encryptVaultSecret(inboundSecret)
                  : null,
              p_encrypted_outbound_secret:
                outboundSecret.length > 0
                  ? await encryptVaultSecret(outboundSecret)
                  : null,
              p_encrypted_oauth_json: null,
            },
          );
          if (secErr) {
            return safeInternalError(
              secErr,
              'eis-middleware:upsert_connection_secret',
            );
          }
        }

        await appendAuditEntry(ctx.serviceClient, {
          workspaceId: ctx.workspaceId,
          actorId: ctx.user.id,
          actor: ctx.actor,
          action: 'UPSERT_ERP_CONNECTION',
          taxpayerTin: '000000000',
          entityType: 'ErpConnection',
          entityId: String(saved.id),
          details: `Saved ${connector} connection "${displayName}" (${saved.status}, requireHmac=${saved.require_hmac}).`,
        });

        /*
        return jsonResponse({
          id: saved.id,
          connector: saved.connector,
          tier: saved.tier,
          displayName: saved.display_name,
          status: saved.status,
          outboundWebhookUrl: saved.outbound_webhook_url,
          requireHmac: saved.require_hmac === true,
        });
        */
        // Gene - Dec, 5, 2026: return serialized connection object matching list_connections
        return jsonResponse({
          connection: serializeConnection(saved as Record<string, unknown>),
        });
      }

      if (action === 'list_tax_mappings') {
        const ctx = await requireWorkspaceAuth(req, { workspaceId });
        const { data, error } = await ctx.serviceClient
          .from('tax_code_mappings')
          .select('*')
          .eq('workspace_id', ctx.workspaceId)
          .order('connector', { ascending: true })
          .order('external_tax_code', { ascending: true });
        // if (error) return errorResponse(error.message, 500);
        // return jsonResponse({ mappings: ... });
        // Gene - Dec, 5, 2026: sanitize DB errors and reuse tax mapping serializer
        if (error) {
          return safeInternalError(error, 'eis-middleware:list_tax_mappings');
        }
        return jsonResponse({
          mappings: (data ?? []).map((m) =>
            serializeTaxMapping(m as Record<string, unknown>),
          ),
        });
      }

      if (action === 'upsert_tax_mapping') {
        const ctx = await requireWorkspaceAuth(req, {
          workspaceId,
          allowedRoles: ['admin', 'accountant'],
        });
        const connector = String(body['connector'] ?? '').trim().toLowerCase();
        const extCode = String(body['externalTaxCode'] ?? '').trim();
        const birClass = String(body['birTaxClassification'] ?? 'VATABLE').toUpperCase();
        if (!connector || !extCode) {
          return errorResponse(
            'connector and externalTaxCode are required.',
            400,
          );
        }
        // Gene - Dec, 23, 2026: validate tax mapping connector and BIR classification
        if (!(supportedConnectors as readonly string[]).includes(connector)) {
          return errorResponse(`Unsupported connector: ${connector}`, 400);
        }
        if (!['VATABLE', 'VAT_EXEMPT', 'ZERO_RATED'].includes(birClass)) {
          return errorResponse(
            `Invalid birTaxClassification: ${birClass}`,
            400,
          );
        }
        const defaultAtcCode =
          body['defaultAtcCode'] != null &&
          String(body['defaultAtcCode']).trim().length > 0
            ? String(body['defaultAtcCode']).trim().toUpperCase()
            : null;
        if (defaultAtcCode && !(defaultAtcCode in birAtcCatalog)) {
          return errorResponse(`Unknown defaultAtcCode: ${defaultAtcCode}`, 400);
        }

        const { data, error } = await ctx.serviceClient
          .from('tax_code_mappings')
          .upsert(
            {
              workspace_id: ctx.workspaceId,
              connector,
              external_tax_code: extCode,
              bir_tax_classification: birClass,
              default_atc_code: defaultAtcCode,
              description: String(body['description'] ?? ''),
              is_active: body['isActive'] !== false,
            },
            { onConflict: 'workspace_id,connector,external_tax_code' },
          )
          .select('*')
          .single();
        // if (error) return errorResponse(error.message, 500);
        // return jsonResponse({ mapping: data });
        // Gene - Dec, 5, 2026: sanitize error and return camelCase tax mapping
        if (error || !data) {
          return safeInternalError(error, 'eis-middleware:upsert_tax_mapping');
        }
        // Gene - Dec, 23, 2026: record tax code rule changes in Annex B audit trail
        await appendAuditEntry(ctx.serviceClient, {
          workspaceId: ctx.workspaceId,
          actorId: ctx.user.id,
          actor: ctx.actor,
          action: 'UPSERT_TAX_MAPPING',
          taxpayerTin: '000000000',
          entityType: 'TaxCodeMapping',
          entityId: String(data.id),
          details: `Mapped ${connector}:${extCode} -> ${birClass}`,
        });
        return jsonResponse({
          mapping: serializeTaxMapping(data as Record<string, unknown>),
        });
      }

      if (action === 'list_counterparties') {
        const ctx = await requireWorkspaceAuth(req, { workspaceId });
        const { data, error } = await ctx.serviceClient
          .from('counterparties')
          .select('*')
          .eq('workspace_id', ctx.workspaceId)
          .order('registered_name', { ascending: true });
        // if (error) return errorResponse(error.message, 500);
        // return jsonResponse({ counterparties: ... });
        // Gene - Dec, 5, 2026: sanitize error and reuse counterparty serializer
        if (error) {
          return safeInternalError(error, 'eis-middleware:list_counterparties');
        }
        return jsonResponse({
          counterparties: (data ?? []).map((c) =>
            serializeCounterparty(c as Record<string, unknown>),
          ),
        });
      }

      if (action === 'upsert_counterparty') {
        const ctx = await requireWorkspaceAuth(req, {
          workspaceId,
          allowedRoles: ['admin', 'accountant'],
        });
        const regNm = String(body['registeredName'] ?? '').trim();
        if (!regNm) return errorResponse('registeredName is required.', 400);
        const rawTin = body['tin'] != null ? String(body['tin']).trim() : '';
        const normTin = rawTin.length > 0 ? normalizeTin9(rawTin) : null;
        const branchCd = normalizeBranchCd(
          body['branchCd'] != null ? String(body['branchCd']) : '0000',
        );

        /*
        const { data, error } = await ctx.serviceClient
          .from('counterparties')
          .upsert({
            ...(body['id'] ? { id: String(body['id']) } : {}),
            workspace_id: ctx.workspaceId,
            ...
          })
          .select('*')
          .single();
        if (error) return errorResponse(error.message, 500);
        return jsonResponse({ counterparty: data });
        */
        // Gene - Dec, 5, 2026: scope counterparty updates to workspace_id and sanitize errors
        const cpId = body['id'] != null ? String(body['id']).trim() : '';
        const cpKind = String(body['kind'] ?? 'BOTH').trim().toUpperCase();
        if (!['BUYER', 'SUPPLIER', 'BOTH'].includes(cpKind)) {
          return errorResponse(`Invalid counterparty kind: ${cpKind}`, 400);
        }
        const cpBuyerCategory = String(body['buyerCategory'] ?? 'REGULAR')
          .trim()
          .toUpperCase();
        if (
          !['REGULAR', 'SENIOR_CITIZEN', 'PWD', 'NAAC', 'SOLO_PARENT'].includes(
            cpBuyerCategory,
          )
        ) {
          return errorResponse(
            `Invalid buyerCategory: ${cpBuyerCategory}`,
            400,
          );
        }
        const cpFields = {
          kind: cpKind,
          tin: normTin,
          branch_cd: branchCd,
          registered_name: regNm,
          business_name:
            body['businessName'] != null
              ? String(body['businessName']).trim()
              : regNm,
          buyer_category: cpBuyerCategory,
          default_atc_code:
            body['defaultAtcCode'] != null &&
            String(body['defaultAtcCode']).trim().length > 0
              ? String(body['defaultAtcCode']).trim().toUpperCase()
              : null,
          address:
            body['address'] && typeof body['address'] === 'object'
              ? body['address']
              : {},
          updated_at: new Date().toISOString(),
        };
        const cpRes = cpId.length > 0
          ? await ctx.serviceClient
              .from('counterparties')
              .update(cpFields)
              .eq('id', cpId)
              .eq('workspace_id', ctx.workspaceId)
              .select('*')
              .maybeSingle()
          : await ctx.serviceClient
              .from('counterparties')
              .insert({
                ...cpFields,
                workspace_id: ctx.workspaceId,
              })
              .select('*')
              .single();
        if (cpRes.error) {
          return safeInternalError(
            cpRes.error,
            'eis-middleware:upsert_counterparty',
          );
        }
        if (!cpRes.data) {
          return errorResponse('Counterparty not found.', 404);
        }
        return jsonResponse({
          counterparty: serializeCounterparty(
            cpRes.data as Record<string, unknown>,
          ),
        });
      }

      if (action === 'list_dlq') {
        const ctx = await requireWorkspaceAuth(req, { workspaceId });
        const { data, error } = await ctx.serviceClient
          .from('dead_letter_queue')
          .select('*')
          .eq('workspace_id', ctx.workspaceId)
          .order('created_at', { ascending: false })
          .limit(100);
        // if (error) return errorResponse(error.message, 500);
        // Gene - Dec, 5, 2026: sanitize DB errors on list_dlq
        if (error) {
          return safeInternalError(error, 'eis-middleware:list_dlq');
        }
        return jsonResponse({
          entries: (data ?? []).map((d) => ({
            id: d.id,
            workspaceId: d.workspace_id,
            taxpayerId: d.taxpayer_id,
            invoiceId: d.invoice_id,
            sourceSystem: d.source_system,
            externalRefId: d.external_ref_id,
            errorCode: d.error_code,
            errorMessages: d.error_messages ?? [],
            rawSourcePayload: d.raw_source_payload ?? {},
            canonicalPayload: d.canonical_payload ?? {},
            status: d.status,
            resolutionNote: d.resolution_note,
            reprocessedInvoiceId: d.reprocessed_invoice_id,
            createdAt: d.created_at,
          })),
        });
      }

      if (action === 'reprocess_dlq') {
        const ctx = await requireWorkspaceAuth(req, {
          workspaceId,
          allowedRoles: ['admin', 'accountant'],
          rateLimit: { bucketSuffix: 'reprocess_dlq', limitPerMin: 30 },
        });
        const dlqId = String(body['dlqId'] ?? '').trim();
        if (!dlqId) return errorResponse('dlqId is required.', 400);

        const { data: dlqRow, error: dlqErr } = await ctx.serviceClient
          .from('dead_letter_queue')
          .select('*')
          .eq('id', dlqId)
          .eq('workspace_id', ctx.workspaceId)
          .maybeSingle();
        if (dlqErr || !dlqRow) {
          return errorResponse('DLQ entry not found.', 404);
        }
        // Gene - Dec, 23, 2026: block reprocessing an entry that is no longer OPEN
        if (String(dlqRow.status) !== 'OPEN') {
          return errorResponse(
            `DLQ entry is already ${dlqRow.status} and cannot be reprocessed again.`,
            409,
          );
        }

        const baseCanonical =
          (dlqRow.canonical_payload as Record<string, unknown>) ?? {};
        const patch = (body['patch'] as Record<string, unknown> | undefined) ?? {};
        const merged = parseCanonicalIngestInput({
          ...baseCanonical,
          ...patch,
          taxpayerId:
            patch['taxpayerId'] ?? baseCanonical['taxpayerId'] ?? dlqRow.taxpayer_id,
        });

        const reprocessed = await ingestAndTransmitInvoice(ctx.serviceClient, {
          workspaceId: ctx.workspaceId,
          actorId: ctx.user.id,
          actor: ctx.actor,
          connectionId: (dlqRow.connection_id as string | null) ?? null,
          input: merged,
          rawSourcePayload: dlqRow.raw_source_payload as Record<string, unknown>,
        });

        /*
        const newStatus =
          reprocessed['status'] === 'TRANSMITTED' ? 'REPROCESSED' : 'OPEN';
        await ctx.serviceClient
          .from('dead_letter_queue')
          .update({
            status: newStatus,
            reprocessed_invoice_id: String(reprocessed['id']),
            resolution_note: String(
              body['note'] ??
                `Patched and reprocessed (${reprocessed['status']})`,
            ),
            resolved_by: newStatus === 'REPROCESSED' ? ctx.user.id : null,
            resolved_at:
              newStatus === 'REPROCESSED' ? new Date().toISOString() : null,
            updated_at: new Date().toISOString(),
          })
          .eq('id', dlqRow.id);
        */
        // Gene - Dec, 5, 2026: mark QUEUED_RETRY as REPROCESSED too and scope update by workspace_id
        const newStatus =
          reprocessed['status'] === 'TRANSMITTED' ||
          reprocessed['status'] === 'QUEUED_RETRY'
            ? 'REPROCESSED'
            : 'OPEN';
        const { error: dlqUpdErr } = await ctx.serviceClient
          .from('dead_letter_queue')
          .update({
            status: newStatus,
            reprocessed_invoice_id: String(reprocessed['id']),
            resolution_note: String(
              body['note'] ??
                `Patched and reprocessed (${reprocessed['status']})`,
            ),
            resolved_by: newStatus === 'REPROCESSED' ? ctx.user.id : null,
            resolved_at:
              newStatus === 'REPROCESSED' ? new Date().toISOString() : null,
            updated_at: new Date().toISOString(),
          })
          .eq('id', dlqRow.id)
          .eq('workspace_id', ctx.workspaceId);
        if (dlqUpdErr) {
          return safeInternalError(dlqUpdErr, 'eis-middleware:reprocess_dlq');
        }

        return jsonResponse({
          dlqId: dlqRow.id,
          status: newStatus,
          invoice: reprocessed,
        });
      }

      if (action === 'dismiss_dlq') {
        const ctx = await requireWorkspaceAuth(req, {
          workspaceId,
          allowedRoles: ['admin', 'accountant'],
        });
        const dlqId = String(body['dlqId'] ?? '').trim();
        if (!dlqId) return errorResponse('dlqId is required.', 400);

        // const { error } = await ctx.serviceClient
        const { data: dismissed, error } = await ctx.serviceClient
          .from('dead_letter_queue')
          .update({
            status: 'DISMISSED',
            resolution_note: String(body['note'] ?? 'Dismissed by operator'),
            resolved_by: ctx.user.id,
            resolved_at: new Date().toISOString(),
            updated_at: new Date().toISOString(),
          })
          .eq('id', dlqId)
          .eq('workspace_id', ctx.workspaceId)
          .select('id')
          .maybeSingle();
        // if (error) return errorResponse(error.message, 500);
        // return jsonResponse({ dlqId, status: 'DISMISSED' });
        // Gene - Dec, 5, 2026: sanitize DB errors on dismiss_dlq
        if (error) {
          return safeInternalError(error, 'eis-middleware:dismiss_dlq');
        }
        if (!dismissed) {
          return errorResponse('DLQ entry not found.', 404);
        }
        // Gene - Dec, 23, 2026: audit DLQ dismissals
        await appendAuditEntry(ctx.serviceClient, {
          workspaceId: ctx.workspaceId,
          actorId: ctx.user.id,
          actor: ctx.actor,
          action: 'DISMISS_DLQ_ENTRY',
          taxpayerTin: '000000000',
          entityType: 'DeadLetterQueue',
          entityId: dlqId,
          details: String(body['note'] ?? 'Dismissed by operator').slice(0, 200),
        });
        return jsonResponse({ dlqId, status: 'DISMISSED' });
      }

      if (action === 'list_outbound_webhooks') {
        const ctx = await requireWorkspaceAuth(req, {
          workspaceId,
          allowedRoles: ['admin', 'accountant', 'security_officer', 'auditor'],
        });
        const { data, error } = await ctx.serviceClient
          .from('outbound_webhook_deliveries')
          .select('*')
          .eq('workspace_id', ctx.workspaceId)
          .order('created_at', { ascending: false })
          .limit(100);
        // if (error) return errorResponse(error.message, 500);
        if (error) {
          return safeInternalError(
            error,
            'eis-middleware:list_outbound_webhooks',
          );
        }
        return jsonResponse({
          deliveries: (data ?? []).map((d) => ({
            id: d.id,
            connectionId: d.connection_id,
            invoiceId: d.invoice_id,
            eventType: d.event_type,
            targetUrl: d.target_url,
            status: d.status,
            attemptCount: Number(d.attempt_count ?? 0),
            lastHttpStatus: d.last_http_status,
            lastError: d.last_error,
            deliveredAt: d.delivered_at,
            createdAt: d.created_at,
          })),
        });
      }

      if (action === 'dispatch_outbound_webhooks') {
        const ctx = await requireWorkspaceAuth(req, {
          workspaceId,
          allowedRoles: ['admin', 'accountant'],
          rateLimit: { bucketSuffix: 'dispatch_webhooks', limitPerMin: 10 },
        });
        const result = await dispatchPendingOutboundWebhooks(
          ctx.serviceClient,
          ctx.workspaceId,
        );
        return jsonResponse(result);
      }

      if (action === 'run_reconciliation') {
        const ctx = await requireWorkspaceAuth(req, {
          workspaceId,
          allowedRoles: ['admin', 'accountant', 'auditor'],
          rateLimit: { bucketSuffix: 'reconciliation', limitPerMin: 20 },
        });
        const reconTaxpayerId =
          body['taxpayerId'] != null && String(body['taxpayerId']).trim().length > 0
            ? String(body['taxpayerId']).trim()
            : null;
        if (reconTaxpayerId) {
          const { data: tpCheck } = await ctx.serviceClient
            .from('taxpayers')
            .select('id')
            .eq('id', reconTaxpayerId)
            .eq('workspace_id', ctx.workspaceId)
            .maybeSingle();
          if (!tpCheck) {
            return errorResponse('Taxpayer not found in workspace.', 404);
          }
        }
        const run = await runWorkspaceReconciliation(ctx.serviceClient, {
          workspaceId: ctx.workspaceId,
          taxpayerId: reconTaxpayerId,
          periodLabel:
            body['periodLabel'] != null ? String(body['periodLabel']) : null,
          actorId: ctx.user.id,
        });
        return jsonResponse({ run });
      }

      if (action === 'list_reconciliations') {
        const ctx = await requireWorkspaceAuth(req, { workspaceId });
        const { data, error } = await ctx.serviceClient
          .from('reconciliation_runs')
          .select('*')
          .eq('workspace_id', ctx.workspaceId)
          .order('created_at', { ascending: false })
          .limit(20);
        // if (error) return errorResponse(error.message, 500);
        // Gene - Dec, 5, 2026: sanitize DB errors on list_reconciliations
        if (error) {
          return safeInternalError(
            error,
            'eis-middleware:list_reconciliations',
          );
        }
        return jsonResponse({
          runs: (data ?? []).map((r) =>
            serializeReconciliationRun(r as Record<string, unknown>),
          ),
        });
      }

      if (action === 'list_permits') {
        const ctx = await requireWorkspaceAuth(req, { workspaceId });
        const { data, error } = await ctx.serviceClient
          .from('compliance_permits')
          .select('*')
          .eq('workspace_id', ctx.workspaceId)
          .order('created_at', { ascending: true });
        // if (error) return errorResponse(error.message, 500);
        if (error) {
          return safeInternalError(error, 'eis-middleware:list_permits');
        }
        return jsonResponse({
          permits: (data ?? []).map((p) =>
            serializePermit(p as Record<string, unknown>),
          ),
        });
      }

      if (action === 'upsert_permit') {
        const ctx = await requireWorkspaceAuth(req, {
          workspaceId,
          allowedRoles: ['admin', 'accountant', 'security_officer'],
        });
        const permitNumber = String(body['permitNumber'] ?? '').trim();
        // Gene - Dec, 23, 2026: normalize and validate permitType, status, and taxpayer ownership
        const rawPermitType = String(body['permitType'] ?? 'PTI').toUpperCase();
        const permitType =
          rawPermitType === 'ESP_RMC110' ? 'ESP_ACCREDITATION' : rawPermitType;
        if (
          !['PTI', 'EIS_CERT', 'PTT', 'CAS_AC', 'ESP_ACCREDITATION'].includes(
            permitType,
          )
        ) {
          return errorResponse(`Invalid permitType: ${permitType}`, 400);
        }
        const rawPermitStatus = String(body['status'] ?? 'ACTIVE').toUpperCase();
        const permitStatus =
          rawPermitStatus === 'PENDING_RENEWAL'
            ? 'EXPIRING_SOON'
            : rawPermitStatus;
        if (
          !['PENDING', 'ACTIVE', 'EXPIRING_SOON', 'EXPIRED', 'REVOKED'].includes(
            permitStatus,
          )
        ) {
          return errorResponse(`Invalid permit status: ${permitStatus}`, 400);
        }
        const permitTaxpayerId =
          body['taxpayerId'] != null && String(body['taxpayerId']).trim().length > 0
            ? String(body['taxpayerId']).trim()
            : null;
        if (permitTaxpayerId) {
          const { data: tpCheck } = await ctx.serviceClient
            .from('taxpayers')
            .select('id')
            .eq('id', permitTaxpayerId)
            .eq('workspace_id', ctx.workspaceId)
            .maybeSingle();
          if (!tpCheck) {
            return errorResponse('Taxpayer not found in workspace.', 404);
          }
        }
        if (!permitNumber) {
          return errorResponse('permitNumber is required.', 400);
        }
        /*
        const { data, error } = await ctx.serviceClient
          .from('compliance_permits')
          .upsert({
            ...(body['id'] ? { id: String(body['id']) } : {}),
            workspace_id: ctx.workspaceId,
            ...
          })
          .select('*')
          .single();
        if (error) return errorResponse(error.message, 500);
        return jsonResponse({ permit: data });
        */
        // Gene - Dec, 5, 2026: scope permit updates to workspace_id and return camelCase permit
        const permitId = body['id'] != null ? String(body['id']).trim() : '';
        const permitFields = {
          taxpayer_id: permitTaxpayerId,
          permit_type: permitType,
          permit_number: permitNumber,
          rdo_code: String(body['rdoCode'] ?? '044'),
          status: permitStatus,
          issued_at: body['issuedAt'] ?? null,
          expires_at: body['expiresAt'] ?? null,
          officer_name:
            body['officerName'] != null ? String(body['officerName']) : null,
          officer_email:
            body['officerEmail'] != null ? String(body['officerEmail']) : null,
          notes: String(body['notes'] ?? ''),
          updated_at: new Date().toISOString(),
        };
        const permitRes = permitId.length > 0
          ? await ctx.serviceClient
              .from('compliance_permits')
              .update(permitFields)
              .eq('id', permitId)
              .eq('workspace_id', ctx.workspaceId)
              .select('*')
              .maybeSingle()
          : await ctx.serviceClient
              .from('compliance_permits')
              .insert({
                ...permitFields,
                workspace_id: ctx.workspaceId,
              })
              .select('*')
              .single();
        if (permitRes.error) {
          return safeInternalError(
            permitRes.error,
            'eis-middleware:upsert_permit',
          );
        }
        if (!permitRes.data) {
          return errorResponse('Permit not found.', 404);
        }
        // Gene - Dec, 23, 2026: audit permit updates in Annex B trail
        await appendAuditEntry(ctx.serviceClient, {
          workspaceId: ctx.workspaceId,
          actorId: ctx.user.id,
          actor: ctx.actor,
          action: 'UPSERT_COMPLIANCE_PERMIT',
          taxpayerTin: '000000000',
          entityType: 'CompliancePermit',
          entityId: String(permitRes.data.id),
          details: `Saved ${permitType} ${permitNumber} (${permitStatus})`,
        });
        return jsonResponse({
          permit: serializePermit(permitRes.data as Record<string, unknown>),
        });
      }

      if (action === 'list_key_history') {
        const ctx = await requireWorkspaceAuth(req, { workspaceId });
        const { data, error } = await ctx.serviceClient
          .from('taxpayer_key_history')
          .select('id, taxpayer_id, key_id, key_version, cert_serial, cert_issuer, valid_from, valid_until, status, rotated_at, created_at')
          .eq('workspace_id', ctx.workspaceId)
          .order('created_at', { ascending: false });
        // if (error) return errorResponse(error.message, 500);
        if (error) {
          return safeInternalError(error, 'eis-middleware:list_key_history');
        }
        return jsonResponse({
          keys: (data ?? []).map((k) => ({
            id: k.id,
            taxpayerId: k.taxpayer_id,
            keyId: k.key_id,
            keyVersion: Number(k.key_version ?? 1),
            certSerial: k.cert_serial,
            certIssuer: k.cert_issuer,
            validFrom: k.valid_from,
            validUntil: k.valid_until,
            status: k.status,
            rotatedAt: k.rotated_at,
          })),
        });
      }

      if (action === 'list_alerts') {
        const ctx = await requireWorkspaceAuth(req, { workspaceId });
        const { data, error } = await ctx.serviceClient
          .from('compliance_alerts')
          .select('*')
          .eq('workspace_id', ctx.workspaceId)
          .order('is_resolved', { ascending: true })
          .order('created_at', { ascending: false })
          .limit(50);
        // if (error) return errorResponse(error.message, 500);
        if (error) {
          return safeInternalError(error, 'eis-middleware:list_alerts');
        }
        return jsonResponse({
          alerts: (data ?? []).map((a) => ({
            id: a.id,
            taxpayerId: a.taxpayer_id,
            severity: a.severity,
            alertType: a.alert_type,
            entityId: a.entity_id,
            message: a.message,
            isResolved: a.is_resolved === true,
            createdAt: a.created_at,
          })),
        });
      }

      if (action === 'resolve_alert') {
        const ctx = await requireWorkspaceAuth(req, {
          workspaceId,
          allowedRoles: ['admin', 'accountant', 'security_officer'],
        });
        const alertId = String(body['alertId'] ?? '').trim();
        if (!alertId) return errorResponse('alertId is required.', 400);
        // const { error } = await ctx.serviceClient
        const { data: resolved, error } = await ctx.serviceClient
          .from('compliance_alerts')
          .update({
            is_resolved: true,
            resolved_at: new Date().toISOString(),
          })
          .eq('id', alertId)
          .eq('workspace_id', ctx.workspaceId)
          .select('id')
          .maybeSingle();
        // if (error) return errorResponse(error.message, 500);
        if (error) {
          return safeInternalError(error, 'eis-middleware:resolve_alert');
        }
        if (!resolved) {
          return errorResponse('Alert not found.', 404);
        }
        return jsonResponse({ alertId, isResolved: true });
      }

      await requireAuthenticatedUser(req);
      return errorResponse(`Unsupported middleware action: ${action}`, 400);
    } catch (err) {
      if (err instanceof HttpAuthError || err instanceof HttpSecurityError) {
        return errorResponse(err.message, err.status);
      }
      return safeInternalError(err, 'eis-middleware');
    }
  })();
  return withCors(req, response);
});
