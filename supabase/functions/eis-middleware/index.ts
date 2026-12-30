// Gene - Dec, 5, 2026: Edge Function for middleware ERP connections, tax code mappings,
// counterparty directory, DLQ error workbench, signed outbound webhooks, 3-way reconciliation,
// BIR compliance permits, key rotation history, and SLA alerts.
// Gene - Dec, 24, 2026: require POST, DNS-checked URLs, strict enum/ATC validation, ownership checks, and rate limits
import {
  HttpAuthError,
  requireAuthenticatedUser,
  requireWorkspaceAuth,
  verifyWebhookOrUserAuth,
} from '../_shared/auth.ts';
import {
  birAtcCatalog,
  normalizeBranchCd,
  normalizeTin9,
  parseCanonicalIngestInput,
} from '../_shared/bir_tax.ts';
import { errorResponse, handleCors, jsonResponse, withCors } from '../_shared/cors.ts';
import {
  mapConnectorPayloadToCanonical,
  type TaxMappingMap,
} from '../_shared/erp_mappers.ts';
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
  type ErpControlInvoiceRow,
  serializeCatalogItem,
} from '../_shared/reconciliation_catalog.ts';
import {
  assertSafeOutboundUrlResolved,
  HttpSecurityError,
  readBoundedJsonBody,
  safeInternalError,
} from '../_shared/security.ts';
// import { encryptVaultSecret } from '../_shared/vault.ts';
// Gene - Dec, 30, 2026: also import decryptVaultSecret for ERP pull Bearer token decryption
import { decryptVaultSecret, encryptVaultSecret } from '../_shared/vault.ts';

// Gene - Dec, 5, 2026: add camelCase serializers so list and upsert actions return matching shapes
/*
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
*/
// Gene - Dec, 30, 2026: include ERP pull and Sync Agent heartbeat telemetry fields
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
    apiBaseUrl: c.api_base_url ?? null,
    pullEnabled: c.pull_enabled === true,
    pullCursor: c.pull_cursor ?? null,
    agentLastHeartbeatAt: c.agent_last_heartbeat_at ?? null,
    agentPendingFiles: Number(c.agent_pending_files ?? 0),
    agentVersion: c.agent_version ?? null,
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
      // const { body } = await readBoundedJsonBody(req);
      // Gene - Dec, 30, 2026: keep rawText for webhook HMAC verification on agent heartbeats
      const { rawText, body } = await readBoundedJsonBody(req);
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
        const apiBaseUrlRaw =
          body['apiBaseUrl'] != null ? String(body['apiBaseUrl']).trim() : '';
        if (apiBaseUrlRaw.length > 0) {
          await assertSafeOutboundUrlResolved(apiBaseUrlRaw);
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
          ...(body['apiBaseUrl'] !== undefined
            ? { api_base_url: apiBaseUrlRaw.length > 0 ? apiBaseUrlRaw : null }
            : {}),
          ...(body['pullEnabled'] !== undefined
            ? { pull_enabled: body['pullEnabled'] === true }
            : {}),
          ...(body['pullCursor'] !== undefined
            ? {
                pull_cursor:
                  body['pullCursor'] != null && String(body['pullCursor']).trim().length > 0
                    ? String(body['pullCursor']).trim()
                    : null,
              }
            : {}),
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
        const apiTokenSecret =
          body['apiToken'] != null ? String(body['apiToken']).trim() : '';
        // if (inboundSecret.length > 0 || outboundSecret.length > 0) {
        //   // await ctx.serviceClient.rpc('upsert_erp_connection_secret', {
        //   const { error: secErr } = await ctx.serviceClient.rpc(
        //     'upsert_erp_connection_secret',
        //     {
        //       p_connection_id: saved.id,
        //       p_workspace_id: ctx.workspaceId,
        //       p_encrypted_webhook_secret:
        //         inboundSecret.length > 0
        //           ? await encryptVaultSecret(inboundSecret)
        //           : null,
        //       p_encrypted_outbound_secret:
        //         outboundSecret.length > 0
        //           ? await encryptVaultSecret(outboundSecret)
        //           : null,
        //       p_encrypted_oauth_json: null,
        //     },
        //   );
        // Gene - Dec, 30, 2026: encrypt optional apiToken alongside webhook secrets
        if (
          inboundSecret.length > 0 ||
          outboundSecret.length > 0 ||
          apiTokenSecret.length > 0
        ) {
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
              p_encrypted_api_token:
                apiTokenSecret.length > 0
                  ? await encryptVaultSecret(apiTokenSecret)
                  : null,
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
        /*
        const run = await runWorkspaceReconciliation(ctx.serviceClient, {
          workspaceId: ctx.workspaceId,
          taxpayerId: reconTaxpayerId,
          periodLabel:
            body['periodLabel'] != null ? String(body['periodLabel']) : null,
          actorId: ctx.user.id,
        });
        */
        // Gene - Dec, 30, 2026: forward optional ERP control register for 3-way reconciliation
        const erpControlRaw =
          body['erpControlRaw'] != null ? String(body['erpControlRaw']) : null;
        const erpControlRows = Array.isArray(body['erpControlRows'])
          ? (body['erpControlRows'] as ErpControlInvoiceRow[])
          : null;
        const run = await runWorkspaceReconciliation(ctx.serviceClient, {
          workspaceId: ctx.workspaceId,
          taxpayerId: reconTaxpayerId,
          periodLabel:
            body['periodLabel'] != null ? String(body['periodLabel']) : null,
          actorId: ctx.user.id,
          erpControlRaw,
          erpControlRows,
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

      // Gene - Dec, 30, 2026: workspace SKU product catalog, live ERP pull, and Sync Agent heartbeat routes
      if (action === 'list_catalog') {
        const ctx = await requireWorkspaceAuth(req, { workspaceId });
        const activeOnly = body['activeOnly'] === true;
        let q = ctx.serviceClient
          .from('product_catalog')
          .select('*')
          .eq('workspace_id', ctx.workspaceId);
        if (activeOnly) {
          q = q.eq('is_active', true);
        }
        const { data, error } = await q.order('item_code', { ascending: true });
        if (error) {
          return safeInternalError(error, 'eis-middleware:list_catalog');
        }
        return jsonResponse({
          items: (data ?? []).map((r) =>
            serializeCatalogItem(r as Record<string, unknown>),
          ),
        });
      }

      if (action === 'upsert_catalog') {
        const ctx = await requireWorkspaceAuth(req, {
          workspaceId,
          allowedRoles: ['admin', 'accountant'],
        });
        const itemCode = String(body['itemCode'] ?? '').trim().toUpperCase();
        const itemName = String(body['itemName'] ?? '').trim();
        const unitPrice = Number(body['unitPrice'] ?? 0);
        if (!itemCode || !itemName) {
          return errorResponse('itemCode and itemName are required.', 400);
        }
        if (!Number.isFinite(unitPrice) || unitPrice < 0) {
          return errorResponse('unitPrice must be non-negative.', 400);
        }
        const taxClassification = String(
          body['taxClassification'] ?? 'VATABLE',
        )
          .trim()
          .toUpperCase();
        if (
          !['VATABLE', 'VAT_EXEMPT', 'ZERO_RATED'].includes(taxClassification)
        ) {
          return errorResponse(
            `Invalid taxClassification: ${taxClassification}`,
            400,
          );
        }
        const category = String(body['category'] ?? 'GOODS')
          .trim()
          .toUpperCase();
        if (!['GOODS', 'SERVICES'].includes(category)) {
          return errorResponse(`Invalid category: ${category}`, 400);
        }
        const defaultAtcCode =
          body['defaultAtcCode'] != null &&
          String(body['defaultAtcCode']).trim().length > 0
            ? String(body['defaultAtcCode']).trim().toUpperCase()
            : null;
        if (defaultAtcCode && !(defaultAtcCode in birAtcCatalog)) {
          return errorResponse(`Unknown defaultAtcCode: ${defaultAtcCode}`, 400);
        }

        const rowFields = {
          item_code: itemCode,
          item_name: itemName,
          unit: String(body['unit'] ?? 'UNIT').trim().toUpperCase() || 'UNIT',
          unit_price: unitPrice,
          currency_code:
            String(body['currencyCode'] ?? 'PHP').trim().toUpperCase() || 'PHP',
          price_includes_vat: body['priceIncludesVat'] === true,
          tax_classification: taxClassification,
          default_atc_code: defaultAtcCode,
          category,
          is_active: body['isActive'] !== false,
        };
        const catId = body['id'] != null ? String(body['id']).trim() : '';
        const catRes = catId
          ? await ctx.serviceClient
              .from('product_catalog')
              .update(rowFields)
              .eq('id', catId)
              .eq('workspace_id', ctx.workspaceId)
              .select('*')
              .maybeSingle()
          : await ctx.serviceClient
              .from('product_catalog')
              .upsert(
                { ...rowFields, workspace_id: ctx.workspaceId },
                { onConflict: 'workspace_id,item_code' },
              )
              .select('*')
              .single();

        if (catRes.error) {
          return safeInternalError(catRes.error, 'eis-middleware:upsert_catalog');
        }
        if (!catRes.data) {
          return errorResponse('Catalog item not found.', 404);
        }
        return jsonResponse({
          item: serializeCatalogItem(catRes.data as Record<string, unknown>),
        });
      }

      if (action === 'delete_catalog') {
        const ctx = await requireWorkspaceAuth(req, {
          workspaceId,
          allowedRoles: ['admin', 'accountant'],
        });
        const catId = body['id'] != null ? String(body['id']).trim() : '';
        const itemCode =
          body['itemCode'] != null
            ? String(body['itemCode']).trim().toUpperCase()
            : '';
        if (!catId && !itemCode) {
          return errorResponse('id or itemCode is required.', 400);
        }
        let delQuery = ctx.serviceClient
          .from('product_catalog')
          .delete()
          .eq('workspace_id', ctx.workspaceId);
        delQuery = catId
          ? delQuery.eq('id', catId)
          : delQuery.eq('item_code', itemCode);
        const { data: deletedRows, error } = await delQuery.select('id');
        if (error) {
          return safeInternalError(error, 'eis-middleware:delete_catalog');
        }
        if (!deletedRows || deletedRows.length === 0) {
          return errorResponse('Catalog item not found.', 404);
        }
        return jsonResponse({
          deleted: true,
          id: deletedRows[0].id,
        });
      }

      if (action === 'pull_erp_invoices') {
        const ctx = await requireWorkspaceAuth(req, {
          workspaceId,
          allowedRoles: ['admin', 'accountant'],
          rateLimit: { bucketSuffix: 'pull_erp', limitPerMin: 20 },
        });
        const connectionId = String(body['connectionId'] ?? '').trim();
        if (!connectionId) {
          return errorResponse('connectionId is required.', 400);
        }
        const { data: conn, error: connErr } = await ctx.serviceClient
          .from('erp_connections')
          .select('*')
          .eq('id', connectionId)
          .eq('workspace_id', ctx.workspaceId)
          .maybeSingle();
        if (connErr) {
          return safeInternalError(connErr, 'eis-middleware:pull_erp_conn');
        }
        if (!conn) {
          return errorResponse('ERP connection not found.', 404);
        }
        if (conn.status === 'PAUSED') {
          return errorResponse('ERP connection is paused.', 403);
        }
        const baseUrl = String(conn.api_base_url ?? '').trim();
        if (!baseUrl) {
          return errorResponse(
            'ERP connection has no apiBaseUrl configured for pull.',
            400,
          );
        }
        const safeUrl = await assertSafeOutboundUrlResolved(baseUrl);
        if (conn.pull_cursor) {
          safeUrl.searchParams.set('cursor', String(conn.pull_cursor));
        }

        const { data: secRows } = await ctx.serviceClient.rpc(
          'get_erp_connection_secret',
          { p_connection_id: conn.id },
        );
        const secRow = Array.isArray(secRows) ? secRows[0] : secRows;
        let bearerToken = '';
        if (secRow?.encrypted_api_token) {
          bearerToken = await decryptVaultSecret(
            String(secRow.encrypted_api_token),
          );
        }

        const pullRes = await fetch(safeUrl.toString(), {
          method: 'GET',
          redirect: 'error',
          headers: {
            Accept: 'application/json',
            ...(bearerToken ? { Authorization: `Bearer ${bearerToken}` } : {}),
          },
          signal: AbortSignal.timeout(10000),
        });
        if (!pullRes.ok) {
          return errorResponse(
            `ERP pull endpoint returned HTTP ${pullRes.status}.`,
            502,
          );
        }

        // Gene - Dec, 30, 2026: return 502 if upstream pull endpoint returns non-JSON
        let pullJson: unknown;
        try {
          pullJson = await pullRes.json();
        } catch {
          return errorResponse(
            'ERP pull endpoint returned invalid JSON.',
            502,
          );
        }
        let rawList: unknown[] = [];
        let nextCursor: string | null =
          conn.pull_cursor != null ? String(conn.pull_cursor) : null;
        if (Array.isArray(pullJson)) {
          rawList = pullJson;
        } else if (pullJson && typeof pullJson === 'object') {
          const obj = pullJson as Record<string, unknown>;
          for (const key of ['invoices', 'data', 'items', 'value', 'rows']) {
            if (Array.isArray(obj[key])) {
              rawList = obj[key] as unknown[];
              break;
            }
          }
          if (obj['nextCursor'] != null) {
            nextCursor = String(obj['nextCursor']);
          }
        }

        const targetTaxpayerId =
          body['taxpayerId'] != null && String(body['taxpayerId']).trim()
            ? String(body['taxpayerId']).trim()
            : conn.taxpayer_id != null
            ? String(conn.taxpayer_id)
            : null;
        const connectorKey = String(conn.connector).toLowerCase();

        const { data: mappingRows } = await ctx.serviceClient
          .from('tax_code_mappings')
          .select('external_tax_code, bir_tax_classification, default_atc_code')
          .eq('workspace_id', ctx.workspaceId)
          .eq('connector', connectorKey)
          .eq('is_active', true);
        const taxMappings: TaxMappingMap = {};
        for (const m of mappingRows ?? []) {
          taxMappings[String(m.external_tax_code).toUpperCase()] = {
            birTaxClassification: String(m.bir_tax_classification),
            defaultAtcCode: m.default_atc_code ? String(m.default_atc_code) : null,
          };
        }

        const capped = rawList.slice(0, 100);
        const ingested: Array<Record<string, unknown>> = [];
        let duplicateCount = 0;
        let failedCount = 0;

        for (const rawItem of capped) {
          if (!rawItem || typeof rawItem !== 'object' || Array.isArray(rawItem)) {
            continue;
          }
          const rawObj = rawItem as Record<string, unknown>;
          // Gene - Dec, 30, 2026: fall back to canonical ingest mapping for generic_pos / desktop bridges
          const canonical =
            connectorKey === 'generic_pos' || connectorKey === 'desktop'
              ? (() => {
                  const parsed = parseCanonicalIngestInput(rawObj);
                  return {
                    ...parsed,
                    taxpayerId: parsed.taxpayerId ?? targetTaxpayerId,
                    sourceSystem:
                      !parsed.sourceSystem || parsed.sourceSystem === 'IES_UI'
                        ? (connectorKey === 'desktop'
                            ? 'DESKTOP_BRIDGE'
                            : 'GENERIC_POS')
                        : parsed.sourceSystem,
                  };
                })()
              : mapConnectorPayloadToCanonical(
                  connectorKey,
                  rawObj,
                  targetTaxpayerId,
                  taxMappings,
                );
          const rec = await ingestAndTransmitInvoice(ctx.serviceClient, {
            workspaceId: ctx.workspaceId,
            actorId: ctx.user.id,
            actor: ctx.actor,
            connectionId: String(conn.id),
            input: canonical,
            rawSourcePayload: rawObj,
          });
          ingested.push(rec);
          if (rec['duplicateSkipped'] === true) duplicateCount += 1;
          else if (rec['status'] === 'REJECTED') failedCount += 1;
        }

        await ctx.serviceClient
          .from('erp_connections')
          .update({
            pull_cursor: nextCursor,
            last_synced_at: new Date().toISOString(),
            updated_at: new Date().toISOString(),
          })
          .eq('id', conn.id)
          .eq('workspace_id', ctx.workspaceId);

        return jsonResponse({
          connectionId: conn.id,
          pulledCount: capped.length,
          ingestedCount: ingested.length - duplicateCount - failedCount,
          duplicateCount,
          failedCount,
          nextCursor,
          invoices: ingested,
        });
      }

      if (action === 'record_agent_heartbeat') {
        // Gene - Dec, 30, 2026: scope heartbeat auth and fallback lookup to the requested connector
        const rawConnector = String(body['connector'] ?? 'generic_pos')
          .trim()
          .toLowerCase();
        const hbConnector = (supportedConnectors as readonly string[]).includes(
          rawConnector,
        )
          ? rawConnector
          : 'generic_pos';
        /*
        const ctx = await verifyWebhookOrUserAuth(
          req,
          'generic_pos',
          workspaceId,
          rawText,
        );
        let connectionId =
          body['connectionId'] != null && String(body['connectionId']).trim()
            ? String(body['connectionId']).trim()
            : ctx.connectionId ?? null;
        if (!connectionId) {
          const { data: fallbackConn } = await ctx.serviceClient
            .from('erp_connections')
            .select('id')
            .eq('workspace_id', ctx.workspaceId)
            .in('connector', ['generic_pos', 'desktop'])
            .limit(1)
            .maybeSingle();
          connectionId = fallbackConn ? String(fallbackConn.id) : null;
        }
        */
        const ctx = await verifyWebhookOrUserAuth(
          req,
          hbConnector,
          workspaceId,
          rawText,
        );
        let connectionId =
          body['connectionId'] != null && String(body['connectionId']).trim()
            ? String(body['connectionId']).trim()
            : ctx.connectionId ?? null;
        if (!connectionId) {
          const { data: primaryConn } = await ctx.serviceClient
            .from('erp_connections')
            .select('id')
            .eq('workspace_id', ctx.workspaceId)
            .eq('connector', hbConnector)
            .limit(1)
            .maybeSingle();
          if (primaryConn) {
            connectionId = String(primaryConn.id);
          } else {
            const { data: fallbackConn } = await ctx.serviceClient
              .from('erp_connections')
              .select('id')
              .eq('workspace_id', ctx.workspaceId)
              .in('connector', ['generic_pos', 'desktop'])
              .limit(1)
              .maybeSingle();
            connectionId = fallbackConn ? String(fallbackConn.id) : null;
          }
        }
        if (!connectionId) {
          return errorResponse('No desktop/POS ERP connection found.', 404);
        }

        const pendingRaw = Number(body['pendingFiles'] ?? 0);
        const agentPendingFiles = Number.isFinite(pendingRaw)
          ? Math.max(0, Math.trunc(pendingRaw))
          : 0;
        const agentVersion =
          body['agentVersion'] != null && String(body['agentVersion']).trim()
            ? String(body['agentVersion']).trim().slice(0, 64)
            : null;
        const nowIso = new Date().toISOString();

        const { data: updatedConn, error: updErr } = await ctx.serviceClient
          .from('erp_connections')
          .update({
            agent_last_heartbeat_at: nowIso,
            agent_pending_files: agentPendingFiles,
            ...(agentVersion ? { agent_version: agentVersion } : {}),
            updated_at: nowIso,
          })
          .eq('id', connectionId)
          .eq('workspace_id', ctx.workspaceId)
          .select('*')
          .maybeSingle();
        if (updErr) {
          return safeInternalError(
            updErr,
            'eis-middleware:record_agent_heartbeat',
          );
        }
        if (!updatedConn) {
          return errorResponse('ERP connection not found in workspace.', 404);
        }

        return jsonResponse({
          ok: true,
          connection: serializeConnection(
            updatedConn as Record<string, unknown>,
          ),
        });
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
