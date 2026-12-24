// Gene - Nov, 24, 2026: Edge Function for BIR EIS v2.01 invoice issuance, Credit Memo (DocType 03),
// and manual 3-day SLA retry queue flush.
// Gene - Dec, 4, 2026: apply origin-aware CORS headers via withCors
// Gene - Dec, 5, 2026: add debit memo, simulator-only invalid payload guard, idempotency key support, and safe error sanitization
// Gene - Dec, 24, 2026: require POST, per-user rate limits, and auth before unknown action errors
import {
  HttpAuthError,
  requireAuthenticatedUser,
  requireWorkspaceAuth,
} from '../_shared/auth.ts';
import { loadWorkspaceGatewayConfig } from '../_shared/bir_gateway.ts';
import {
  type BirEisPayloadV201,
  parseCanonicalIngestInput,
} from '../_shared/bir_tax.ts';
import { errorResponse, handleCors, jsonResponse, withCors } from '../_shared/cors.ts';
import {
  ingestAndTransmitInvoice,
  processWorkspaceRetryQueue,
} from '../_shared/invoice_pipeline.ts';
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
    if (req.method !== 'POST') {
      return errorResponse('Method not allowed. Use POST.', 405);
    }
    const { rawText, body } = await readBoundedJsonBody(req);
    const action = String(body['action'] ?? 'create');
    const workspaceId =
      body['workspaceId'] != null ? String(body['workspaceId']) : null;

    if (action === 'create') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId,
        allowedRoles: ['admin', 'accountant', 'cashier'],
        rateLimit: { bucketSuffix: 'invoice_create', limitPerMin: 60 },
      });
      const idempKey = req.headers.get('idempotency-key')?.trim() ?? '';
      // Gene - Dec, 23, 2026: use atomic claim_idempotency_key RPC on invoice creation
      let claimedIdempId: string | null = null;
      if (idempKey.length > 0) {
        const reqHash = await sha256HexString(rawText);
        const { data: claimData, error: claimErr } =
          await ctx.serviceClient.rpc('claim_idempotency_key', {
            p_workspace_id: ctx.workspaceId,
            p_scope: 'invoice_create',
            p_idempotency_key: idempKey,
            p_request_hash: reqHash,
          });
        if (claimErr) {
          return safeInternalError(claimErr, 'eis-invoices:idempotency');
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

      const payload =
        (body['payload'] as Record<string, unknown> | undefined) ?? body;
      const forceInvalid = payload['forceInvalidPayload'] === true;
      if (forceInvalid) {
        const gw = await loadWorkspaceGatewayConfig(
          ctx.serviceClient,
          ctx.workspaceId,
        );
        if (gw.mode !== 'MOCK_BIR_SIMULATOR') {
          if (claimedIdempId) {
            await ctx.serviceClient
              .from('idempotency_keys')
              .delete()
              .eq('id', claimedIdempId);
          }
          return errorResponse(
            'forceInvalidPayload test flag is disabled outside MOCK_BIR_SIMULATOR mode.',
            400,
          );
        }
      }

      let record: Record<string, unknown>;
      try {
        record = await ingestAndTransmitInvoice(ctx.serviceClient, {
          workspaceId: ctx.workspaceId,
          actorId: ctx.user.id,
          actor: ctx.actor,
          input: parseCanonicalIngestInput(payload),
          forceInvalidPayload: forceInvalid,
          rawSourcePayload: payload,
        });
      } catch (innerErr) {
        if (claimedIdempId) {
          await ctx.serviceClient
            .from('idempotency_keys')
            .delete()
            .eq('id', claimedIdempId);
        }
        throw innerErr;
      }

      if (claimedIdempId) {
        await ctx.serviceClient
          .from('idempotency_keys')
          .update({
            response_status: 200,
            response_body: record,
            ...(record['id'] ? { invoice_id: String(record['id']) } : {}),
          })
          .eq('id', claimedIdempId);
      }
      /*
      if (idempKey.length > 0) {
        const reqHash = await sha256HexString(rawText);
        const { data: existingIdemp } = await ctx.serviceClient
          .from('idempotency_keys')
          .select('request_hash, response_body, response_status')
          .eq('workspace_id', ctx.workspaceId)
          .eq('scope', 'invoice_create')
          .eq('idempotency_key', idempKey)
          .maybeSingle();
        if (existingIdemp) {
          if (existingIdemp.request_hash !== reqHash) {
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

      const payload =
        (body['payload'] as Record<string, unknown> | undefined) ?? body;
      const forceInvalid = payload['forceInvalidPayload'] === true;
      if (forceInvalid) {
        const gw = await loadWorkspaceGatewayConfig(
          ctx.serviceClient,
          ctx.workspaceId,
        );
        if (gw.mode !== 'MOCK_BIR_SIMULATOR') {
          return errorResponse(
            'forceInvalidPayload test flag is disabled outside MOCK_BIR_SIMULATOR mode.',
            400,
          );
        }
      }

      const record = await ingestAndTransmitInvoice(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        input: parseCanonicalIngestInput(payload),
        forceInvalidPayload: forceInvalid,
        rawSourcePayload: payload,
      });

      if (idempKey.length > 0) {
        const reqHash = await sha256HexString(rawText);
        await ctx.serviceClient.from('idempotency_keys').upsert(
          {
            workspace_id: ctx.workspaceId,
            scope: 'invoice_create',
            idempotency_key: idempKey,
            request_hash: reqHash,
            response_status: 200,
            response_body: record,
            invoice_id: record['id'] ? String(record['id']) : null,
          },
          { onConflict: 'workspace_id,scope,idempotency_key' },
        );
      }
      */
      return jsonResponse(record);
    }

    if (action === 'credit_memo' || action === 'debit_memo') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId,
        allowedRoles: ['admin', 'accountant'],
        rateLimit: { bucketSuffix: 'invoice_memo', limitPerMin: 30 },
      });
      const invoiceId = String(body['invoiceId'] ?? '').trim();
      const isDebit = action === 'debit_memo';
      const reason = String(
        body['reason'] ??
          (isDebit
            ? 'Additional Charges / Debit Adjustment'
            : 'Sales Return / Price Adjustment'),
      );
      const correctionCd = String(
        body['correctionCd'] ?? (isDebit ? '03' : '02'),
      );
      if (!invoiceId) {
        return errorResponse('invoiceId is required.', 400);
      }

      const { data: orig, error } = await ctx.serviceClient
        .from('invoices')
        .select('*')
        .eq('id', invoiceId)
        .eq('workspace_id', ctx.workspaceId)
        .maybeSingle();

      if (error || !orig) {
        return errorResponse(`Invoice ${invoiceId} not found.`, 404);
      }

      // Gene - Dec, 23, 2026: block issuing Credit/Debit Memos on rejected invoices or other memos
      if (String(orig.status) === 'REJECTED') {
        return errorResponse(
          'Cannot issue Credit/Debit Memo against a rejected invoice.',
          400,
        );
      }
      if (String(orig.doc_type) === '03' || String(orig.doc_type) === '04') {
        return errorResponse(
          'Cannot issue adjustment memo against another adjustment memo.',
          400,
        );
      }

      const p = orig.payload as BirEisPayloadV201;
      const isPurchase = String(orig.direction) === 'PURCHASE';
      const cpName = isPurchase ? p.Seller.RegNm : p.Buyer.RegNm;
      const cpTin = isPurchase ? p.Seller.TIN : p.Buyer.TIN;
      const cpBranch = isPurchase ? p.Seller.BranchCd : p.Buyer.BranchCd;
      const cpAddr = isPurchase ? p.Seller.Address : p.Buyer.Address;

      const memo = await ingestAndTransmitInvoice(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        skipEnrichment: true,
        input: {
          taxpayerId: String(orig.taxpayer_id),
          branchCd: String(orig.branch_cd),
          sourceSystem: 'IES_UI',
          systemType: p.SystemType,
          docType: isDebit ? '04' : '03',
          transClass: p.TransClass,
          direction: String(orig.direction),
          isPaid: orig.is_paid === true,
          corrYN: 'Y',
          correctionCd,
          refEisUniqueId: p.EisUniqueId,
          buyerName: cpName,
          buyerTin: cpTin,
          buyerBranchCd: cpBranch,
          buyerCategory: isPurchase ? 'REGULAR' : p.Buyer.BuyerCategory,
          osacaPwdId: isPurchase ? null : (p.Buyer.OsacaPwdId ?? null),
          buyerAddress: cpAddr,
          items: p.ItemList.map((i) => ({
            itemCd: i.ItemCd,
            itemNm: `${i.ItemNm} (${reason})`,
            unit: i.Unit,
            qty: i.Qty,
            unitPrice: i.UnitCost,
            taxClassification: i.TaxClassification,
            regularDiscountAmt: i.DiscountAmt,
            atcCode: i.AtcCode,
          })),
          otherChargesAmt: 0,
        },
      });
      return jsonResponse(memo);
    }

    if (action === 'retry_queue') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId,
        allowedRoles: ['admin', 'accountant'],
        rateLimit: { bucketSuffix: 'retry_queue', limitPerMin: 10 },
      });
      const res = await processWorkspaceRetryQueue(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        dueOnly: false,
      });
      return jsonResponse(res);
    }

    await requireAuthenticatedUser(req);
    return errorResponse(`Unsupported invoice action: ${action}`, 400);
  } catch (err) {
    if (err instanceof HttpAuthError || err instanceof HttpSecurityError) {
      return errorResponse(err.message, err.status);
    }
    return safeInternalError(err, 'eis-invoices');
  }
  })();
  return withCors(req, response);
});
