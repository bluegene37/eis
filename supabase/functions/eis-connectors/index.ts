// Gene - Nov, 24, 2026: Edge Function for Xero, QuickBooks, Odoo, and CSV batch ERP ingestion
// supporting both authenticated users (admin/accountant) and scoped X-EIS-API-Key webhooks.
// Gene - Dec, 23, 2026: comment out duplicate imports that broke Deno boot
/*
import { HttpAuthError, verifyWebhookOrUserAuth } from '../_shared/auth.ts';
// Gene - Dec, 4, 2026: import canonical parser and origin-aware withCors wrapper
import { parseCanonicalIngestInput } from '../_shared/bir_tax.ts';
import { errorResponse, handleCors, jsonResponse, withCors } from '../_shared/cors.ts';
import {
  mapOdooToCanonical,
  mapQuickBooksToCanonical,
  mapXeroToCanonical,
  parseCsvBatchToCanonical,
} from '../_shared/erp_mappers.ts';
import { ingestAndTransmitInvoice } from '../_shared/invoice_pipeline.ts';
*/

// Gene - Dec, 4, 2026: wrap handler with origin-aware CORS and support generic_pos / desktop accounting bridges
// Gene - Dec, 5, 2026: add SAP B1, NetSuite, Dynamics 365, Zoho Books, QNE, bounded JSON,
// HMAC verification, idempotency, ingestion batches, and workspace tax mapping lookup
import { HttpAuthError, verifyWebhookOrUserAuth } from '../_shared/auth.ts';
import { parseCanonicalIngestInput } from '../_shared/bir_tax.ts';
import { errorResponse, handleCors, jsonResponse, withCors } from '../_shared/cors.ts';
import {
  mapConnectorPayloadToCanonical,
  parseCsvBatchToCanonical,
  type TaxMappingMap,
} from '../_shared/erp_mappers.ts';
import { ingestAndTransmitInvoice } from '../_shared/invoice_pipeline.ts';
import {
  sourceSystemForConnector,
  supportedConnectors,
} from '../_shared/middleware_ops.ts';
import {
  HttpSecurityError,
  readBoundedJsonBody,
  safeInternalError,
} from '../_shared/security.ts';
import { sha256HexString } from '../_shared/vault.ts';

Deno.serve(async (req: Request) => {
  const response = await (async (): Promise<Response> => {
    const cors = handleCors(req);
    if (cors) return cors;

    try {
      // Gene - Dec, 24, 2026: reject non-POST and missing auth before checking connector action names
      if (req.method !== 'POST') {
        return errorResponse('Method not allowed. Use POST.', 405);
      }
      const hasApiKey = Boolean(req.headers.get('x-eis-api-key')?.trim());
      const authHeader = req.headers.get('Authorization') ?? '';
      const hasBearer = Boolean(
        authHeader.startsWith('Bearer ') &&
          authHeader.slice('Bearer '.length).trim(),
      );
      if (!hasApiKey && !hasBearer) {
        return errorResponse('Missing authentication credentials.', 401);
      }

      const { rawText, body } = await readBoundedJsonBody(req);
      const url = new URL(req.url);
      const action = String(
        body['action'] ??
          body['connector'] ??
          url.searchParams.get('connector') ??
          '',
      ).toLowerCase();
      const workspaceId =
        body['workspaceId'] != null ? String(body['workspaceId']) : null;
      const taxpayerId =
        body['taxpayerId'] != null ? String(body['taxpayerId']) : null;

      if (!(supportedConnectors as readonly string[]).includes(action)) {
        return errorResponse(
          `Unsupported connector action: "${action}". Expected one of: ${supportedConnectors.join(', ')}.`,
          400,
        );
      }

      const authConnector = action === 'desktop' ? 'generic_pos' : action;
      const ctx = await verifyWebhookOrUserAuth(
        req,
        authConnector,
        workspaceId,
        rawText,
      );

      const idempKey = req.headers.get('idempotency-key')?.trim() ?? '';
      const payloadHash = await sha256HexString(rawText);
      // Gene - Dec, 23, 2026: use atomic claim_idempotency_key RPC and release claim on failure
      let claimedIdempId: string | null = null;
      if (idempKey.length > 0) {
        const { data: claimData, error: claimErr } =
          await ctx.serviceClient.rpc('claim_idempotency_key', {
            p_workspace_id: ctx.workspaceId,
            p_scope: `connector:${authConnector}`,
            p_idempotency_key: idempKey,
            p_request_hash: payloadHash,
          });
        if (claimErr) {
          return safeInternalError(claimErr, 'eis-connectors:idempotency');
        }
        const claim = (claimData ?? {}) as Record<string, unknown>;
        if (claim['state'] === 'CONFLICT') {
          return errorResponse(
            'Idempotency-Key reused with a different request payload.',
            409,
          );
        }
        if (claim['state'] === 'IN_PROGRESS') {
          return errorResponse(
            'Request with this Idempotency-Key is already in progress.',
            409,
          );
        }
        if (claim['state'] === 'REPLAY') {
          return jsonResponse(
            {
              ...(claim['responseBody'] as Record<string, unknown>),
              duplicateSkipped: true,
            },
            Number(claim['responseStatus'] ?? 200),
          );
        }
        claimedIdempId = claim['id'] ? String(claim['id']) : null;
      }

      // Verify explicit taxpayerId belongs to the caller's workspace before batch FK write.
      if (taxpayerId && taxpayerId.length > 0) {
        const { data: tpCheck } = await ctx.serviceClient
          .from('taxpayers')
          .select('id')
          .eq('id', taxpayerId)
          .eq('workspace_id', ctx.workspaceId)
          .maybeSingle();
        if (!tpCheck) {
          if (claimedIdempId) {
            await ctx.serviceClient
              .from('idempotency_keys')
              .delete()
              .eq('id', claimedIdempId);
          }
          return errorResponse('Taxpayer not found in workspace.', 404);
        }
      }

      const saveIdempResponse = async (
        status: number,
        resBody: Record<string, unknown>,
        invoiceId?: string | null,
      ) => {
        if (!claimedIdempId) return;
        await ctx.serviceClient
          .from('idempotency_keys')
          .update({
            response_status: status,
            response_body: resBody,
            ...(invoiceId ? { invoice_id: invoiceId } : {}),
          })
          .eq('id', claimedIdempId);
      };
      const releaseIdempClaim = async () => {
        if (!claimedIdempId) return;
        await ctx.serviceClient
          .from('idempotency_keys')
          .delete()
          .eq('id', claimedIdempId);
      };
      /*
      if (idempKey.length > 0) {
        const { data: existingIdemp } = await ctx.serviceClient
          .from('idempotency_keys')
          .select('request_hash, response_body, response_status')
          .eq('workspace_id', ctx.workspaceId)
          .eq('scope', `connector:${authConnector}`)
          .eq('idempotency_key', idempKey)
          .maybeSingle();
        if (existingIdemp) {
          if (existingIdemp.request_hash !== payloadHash) {
            return errorResponse(
              'Idempotency-Key reused with a different request payload.',
              409,
            );
          }
          if (existingIdemp.response_body) {
            return jsonResponse(
              {
                ...(existingIdemp.response_body as Record<string, unknown>),
                duplicateSkipped: true,
              },
              Number(existingIdemp.response_status ?? 200),
            );
          }
        }
      }
      */

      // Resolve connectionId if not tied directly to the API key
      let connectionId = ctx.connectionId ?? null;
      if (!connectionId) {
        const { data: connRow } = await ctx.serviceClient
          .from('erp_connections')
          .select('id')
          .eq('workspace_id', ctx.workspaceId)
          .eq('connector', authConnector)
          .limit(1)
          .maybeSingle();
        connectionId = connRow ? String(connRow.id) : null;
      }

      // Load workspace tax code mappings for this connector
      const { data: mappingRows } = await ctx.serviceClient
        .from('tax_code_mappings')
        .select('external_tax_code, bir_tax_classification, default_atc_code')
        .eq('workspace_id', ctx.workspaceId)
        .eq('connector', authConnector)
        .eq('is_active', true);

      const taxMappings: TaxMappingMap = {};
      for (const m of mappingRows ?? []) {
        taxMappings[String(m.external_tax_code).toUpperCase()] = {
          birTaxClassification: String(m.bir_tax_classification),
          defaultAtcCode: m.default_atc_code ? String(m.default_atc_code) : null,
        };
      }

      // Gene - Dec, 23, 2026: release claimed idempotency row if ingestion throws unexpectedly
      try {
        if (action === 'csv' || (action === 'generic_pos' || action === 'desktop') && Array.isArray(body['payload'] ?? body)) {
          const isCsv = action === 'csv';
          const canonicalItems = isCsv
            ? parseCsvBatchToCanonical(String(body['csv'] ?? ''), taxpayerId)
            : ((body['payload'] ?? body) as unknown[]).map((item) => {
                const parsed = parseCanonicalIngestInput(
                  (item ?? {}) as Record<string, unknown>,
                );
                return {
                  ...parsed,
                  taxpayerId: parsed.taxpayerId ?? taxpayerId,
                  sourceSystem:
                    !parsed.sourceSystem || parsed.sourceSystem === 'IES_UI'
                      ? 'DESKTOP_BRIDGE'
                      : parsed.sourceSystem,
                };
              });

          if (canonicalItems.length > 100) {
            await releaseIdempClaim();
            return errorResponse(
              `Batch exceeds maximum 100 invoices (received ${canonicalItems.length}).`,
              400,
            );
          }

          const { data: batchRow } = await ctx.serviceClient
            .from('ingestion_batches')
            .insert({
              workspace_id: ctx.workspaceId,
              taxpayer_id: taxpayerId,
              connection_id: connectionId,
              source_system: sourceSystemForConnector(authConnector),
              idempotency_key: idempKey || null,
              payload_sha256: payloadHash,
              total_count: canonicalItems.length,
              status: 'PROCESSING',
              created_by: ctx.actorId,
            })
            .select('id')
            .maybeSingle();
          const batchId = batchRow ? String(batchRow.id) : null;

          const records: Array<Record<string, unknown>> = [];
          let acceptedCount = 0;
          let queuedCount = 0;
          let rejectedCount = 0;
          let duplicateCount = 0;

          for (const item of canonicalItems) {
            const rec = await ingestAndTransmitInvoice(ctx.serviceClient, {
              workspaceId: ctx.workspaceId,
              actorId: ctx.actorId,
              actor: ctx.actor,
              connectionId,
              batchId,
              input: item,
            });
            records.push(rec);
            if (rec['duplicateSkipped'] === true) duplicateCount += 1;
            else if (rec['status'] === 'TRANSMITTED') acceptedCount += 1;
            else if (rec['status'] === 'QUEUED_RETRY') queuedCount += 1;
            else rejectedCount += 1;
          }

          if (batchId) {
            await ctx.serviceClient
              .from('ingestion_batches')
              .update({
                accepted_count: acceptedCount,
                queued_count: queuedCount,
                rejected_count: rejectedCount,
                duplicate_count: duplicateCount,
                status: rejectedCount > 0 && acceptedCount === 0 ? 'FAILED' : rejectedCount > 0 ? 'PARTIAL' : 'COMPLETED',
                completed_at: new Date().toISOString(),
              })
              .eq('id', batchId);
          }

          const resBody = {
            batchId,
            importedCount: records.length,
            acceptedCount,
            queuedCount,
            rejectedCount,
            duplicateCount,
            records,
          };
          await saveIdempResponse(200, resBody);
          return jsonResponse(resBody);
        }

        if (action === 'generic_pos' || action === 'desktop') {
          const rawPayload = (body['payload'] ?? body) as Record<string, unknown>;
          const parsed = parseCanonicalIngestInput(rawPayload);
          const input = {
            ...parsed,
            taxpayerId: parsed.taxpayerId ?? taxpayerId,
            sourceSystem:
              !parsed.sourceSystem || parsed.sourceSystem === 'IES_UI'
                ? 'DESKTOP_BRIDGE'
                : parsed.sourceSystem,
          };
          const record = await ingestAndTransmitInvoice(ctx.serviceClient, {
            workspaceId: ctx.workspaceId,
            actorId: ctx.actorId,
            actor: ctx.actor,
            connectionId,
            input,
            rawSourcePayload: rawPayload,
          });
          await saveIdempResponse(
            200,
            record,
            record['id'] ? String(record['id']) : null,
          );
          return jsonResponse(record);
        }

        const payload =
          (body['payload'] as Record<string, unknown> | undefined) ?? body;
        const canonical = mapConnectorPayloadToCanonical(
          action,
          payload,
          taxpayerId,
          taxMappings,
        );

        const record = await ingestAndTransmitInvoice(ctx.serviceClient, {
          workspaceId: ctx.workspaceId,
          actorId: ctx.actorId,
          actor: ctx.actor,
          connectionId,
          input: canonical,
          rawSourcePayload: payload,
        });

        await saveIdempResponse(
          200,
          record,
          record['id'] ? String(record['id']) : null,
        );
        return jsonResponse(record);
      } catch (innerErr) {
        await releaseIdempClaim();
        throw innerErr;
      }
    } catch (err) {
      if (err instanceof HttpAuthError || err instanceof HttpSecurityError) {
        return errorResponse(err.message, err.status);
      }
      if (err instanceof Error && err.message.includes('exceeds maximum 100')) {
        return errorResponse(err.message, 400);
      }
      return safeInternalError(err, 'eis-connectors');
    }
  })();
  return withCors(req, response);
});
