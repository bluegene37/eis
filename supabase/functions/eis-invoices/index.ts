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
// import { loadWorkspaceGatewayConfig } from '../_shared/bir_gateway.ts';
// import {
//   type BirEisPayloadV201,
//   parseCanonicalIngestInput,
// } from '../_shared/bir_tax.ts';
// Gene - Dec, 25, 2026: support partial memo items, credit memo balance cap, and BIR status queries
import {
  loadWorkspaceGatewayConfig,
  queryInvoiceStatus,
} from '../_shared/bir_gateway.ts';
import {
  type BirEisPayloadV201,
  computeBirTaxBreakdown,
  parseCanonicalIngestInput,
  type RawLineItemInput,
} from '../_shared/bir_tax.ts';
import { toCentavos } from '../_shared/centavo_math.ts';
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
import { decryptVaultSecret, sha256HexString } from '../_shared/vault.ts';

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
      // const correctionCd = String(
      //   body['correctionCd'] ?? (isDebit ? '03' : '02'),
      // );
      // Gene - Dec, 25, 2026: match local engine default CorrectionCd (01 Credit Memo return, 02 Debit Memo adjustment)
      const correctionCd = String(
        body['correctionCd'] ?? (isDebit ? '02' : '01'),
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

      // Gene - Dec, 25, 2026: allow caller-supplied partial line items on Credit/Debit Memos and cap Credit Memos at original net sales
      const rawMemoItems = Array.isArray(body['items']) ? body['items'] : null;
      const memoItems: RawLineItemInput[] =
        rawMemoItems && rawMemoItems.length > 0
          ? rawMemoItems.map((entry) => {
              const li = (entry ?? {}) as Record<string, unknown>;
              return {
                itemCd: li['itemCd'] != null ? String(li['itemCd']) : null,
                itemNm: String(li['itemNm'] ?? ''),
                unit: li['unit'] != null ? String(li['unit']) : 'PCS',
                qty: Number(li['qty'] ?? 1),
                unitPrice: Number(li['unitPrice'] ?? 0),
                priceIncludesVat: li['priceIncludesVat'] === true,
                taxClassification:
                  li['taxClassification'] != null
                    ? String(li['taxClassification'])
                    : null,
                discountType:
                  li['discountType'] != null
                    ? String(li['discountType'])
                    : null,
                regularDiscountAmt: Number(li['regularDiscountAmt'] ?? 0),
                atcCode: li['atcCode'] != null ? String(li['atcCode']) : null,
              };
            })
          : p.ItemList.map((i) => ({
              itemCd: i.ItemCd,
              itemNm: `${i.ItemNm} (${reason})`,
              unit: i.Unit,
              qty: i.Qty,
              unitPrice: i.UnitCost,
              taxClassification: i.TaxClassification,
              regularDiscountAmt: i.DiscountAmt,
              atcCode: i.AtcCode,
            }));
      const memoOtherCharges =
        body['otherChargesAmt'] != null ? Number(body['otherChargesAmt']) : 0;

      if (!isDebit) {
        const preview = computeBirTaxBreakdown(memoItems, p.Seller.Type, {
          buyerCategory: isPurchase ? 'REGULAR' : p.Buyer.BuyerCategory,
          otherChargesAmt: memoOtherCharges,
        });
        const { data: priorMemos, error: priorErr } = await ctx.serviceClient
          .from('invoices')
          .select('net_sales')
          .eq('workspace_id', ctx.workspaceId)
          .eq('doc_type', '03')
          .eq('ref_eis_unique_id', p.EisUniqueId)
          .neq('status', 'REJECTED');
        if (priorErr) {
          return safeInternalError(priorErr, 'eis-invoices:credit_memo_cap');
        }
        const existingCreditedCents = (priorMemos ?? []).reduce(
          (sum, row) => sum + toCentavos(Number(row.net_sales ?? 0)),
          0,
        );
        const newMemoNetCents = toCentavos(preview.summary.NetSales);
        const origNetCents = toCentavos(
          Number(orig.net_sales ?? p.Summary.NetSales ?? 0),
        );
        if (existingCreditedCents + newMemoNetCents > origNetCents + 1) {
          return errorResponse(
            `Credit memo net sales (${preview.summary.NetSales.toFixed(2)}) plus existing memos (${(existingCreditedCents / 100).toFixed(2)}) exceeds original invoice net sales (${(origNetCents / 100).toFixed(2)}).`,
            400,
          );
        }
      }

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
          // items: p.ItemList.map((i) => ({
          //   itemCd: i.ItemCd,
          //   itemNm: `${i.ItemNm} (${reason})`,
          //   unit: i.Unit,
          //   qty: i.Qty,
          //   unitPrice: i.UnitCost,
          //   taxClassification: i.TaxClassification,
          //   regularDiscountAmt: i.DiscountAmt,
          //   atcCode: i.AtcCode,
          // })),
          // otherChargesAmt: 0,
          items: memoItems,
          otherChargesAmt: memoOtherCharges,
        },
      });
      return jsonResponse(memo);
    }

    // Gene - Dec, 25, 2026: query BIR invoice status via simulator or live BIR endpoint
    if (action === 'query_status') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId,
        allowedRoles: ['admin', 'accountant', 'auditor'],
        rateLimit: { bucketSuffix: 'query_status', limitPerMin: 30 },
      });
      const invoiceId = String(body['invoiceId'] ?? '').trim();
      const eisUniqueId = String(body['eisUniqueId'] ?? '').trim();
      if (!invoiceId && !eisUniqueId) {
        return errorResponse('invoiceId or eisUniqueId is required.', 400);
      }

      let invQuery = ctx.serviceClient
        .from('invoices')
        .select('*')
        .eq('workspace_id', ctx.workspaceId);
      invQuery = invoiceId
        ? invQuery.eq('id', invoiceId)
        : invQuery.eq('eis_unique_id', eisUniqueId);
      const { data: inv, error: invErr } = await invQuery.maybeSingle();
      if (invErr) {
        return safeInternalError(invErr, 'eis-invoices:query_status');
      }
      if (!inv) {
        return errorResponse('Invoice not found in workspace.', 404);
      }

      const { data: tp, error: tpErr } = await ctx.serviceClient
        .from('taxpayers')
        .select('tin, eis_cert_id, ptt_number, public_key_json, key_id')
        .eq('id', inv.taxpayer_id)
        .maybeSingle();
      if (tpErr || !tp) {
        return errorResponse('Taxpayer profile not found.', 404);
      }

      const gwConfig = await loadWorkspaceGatewayConfig(
        ctx.serviceClient,
        ctx.workspaceId,
      );
      let privateKeyJson: string | null = null;
      if (gwConfig.mode !== 'MOCK_BIR_SIMULATOR') {
        const { data: secData } = await ctx.serviceClient.rpc(
          'get_taxpayer_secret',
          { p_taxpayer_id: inv.taxpayer_id },
        );
        const secRow = Array.isArray(secData) ? secData[0] : secData;
        if (secRow?.encrypted_private_key_jwk) {
          privateKeyJson = await decryptVaultSecret(
            String(secRow.encrypted_private_key_jwk),
          );
        }
      }

      const statusResult = await queryInvoiceStatus(
        ctx.serviceClient,
        gwConfig,
        inv as Record<string, unknown>,
        {
          tin: String(tp.tin),
          eisCertId: String(tp.eis_cert_id),
          pttNumber: String(tp.ptt_number),
          publicKeyJson: String(tp.public_key_json),
          aesKeyHex: '',
          privateKeyJson,
          keyId: String(tp.key_id ?? ''),
        },
      );
      return jsonResponse(statusResult);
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
