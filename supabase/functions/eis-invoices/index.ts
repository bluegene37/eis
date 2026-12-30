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
  appendAuditEntry,
  ingestAndTransmitInvoice,
  processWorkspaceRetryQueue,
} from '../_shared/invoice_pipeline.ts';
import {
  fetchAllPaginated,
  HttpSecurityError,
  readBoundedJsonBody,
  safeInternalError,
} from '../_shared/security.ts';
// Gene - Dec, 30, 2026: import settlement, manual GJ, and aging helpers
import {
  buildSettlementAndJournal,
  computeAgingReport,
  type InvoiceBalanceRow,
  loadWorkspaceCustomAccounts,
  type ManualJournalLineInput,
  serializeSettlementRow,
  validateManualJournal,
} from '../_shared/settlement_aging.ts';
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

    // Gene - Dec, 30, 2026: invoice settlements (CRJ/CDJ), listing, manual GJ, and AR/AP aging report
    if (action === 'record_settlement') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId,
        allowedRoles: ['admin', 'accountant', 'cashier'],
        rateLimit: { bucketSuffix: 'settlements', limitPerMin: 60 },
      });
      const invoiceId = String(body['invoiceId'] ?? '').trim();
      const settlementDate = String(body['settlementDate'] ?? '').trim();
      const amountSettledPhp = Number(
        body['amountSettledPhp'] ?? body['amountSettled'] ?? 0,
      );
      if (!invoiceId || !settlementDate) {
        return errorResponse('invoiceId and settlementDate are required.', 400);
      }

      const { data: inv, error: invErr } = await ctx.serviceClient
        .from('invoices')
        .select('id, taxpayer_id, branch_cd, direction, status, is_paid, amount_paid, payment_status, due_date, payload')
        .eq('id', invoiceId)
        .eq('workspace_id', ctx.workspaceId)
        .maybeSingle();
      if (invErr) {
        return safeInternalError(invErr, 'eis-invoices:record_settlement_inv');
      }
      if (!inv) {
        return errorResponse(`Invoice ${invoiceId} not found.`, 404);
      }

      const settlementYm = settlementDate.slice(0, 7);
      const { data: locked } = await ctx.serviceClient
        .from('fiscal_period_locks')
        .select('id')
        .eq('taxpayer_id', inv.taxpayer_id)
        .eq('period_ym', settlementYm)
        .eq('is_locked', true)
        .maybeSingle();
      if (locked) {
        return errorResponse(
          `PERIOD_LOCKED: Fiscal period ${settlementYm} is closed and locked.`,
          409,
        );
      }

      const { data: allInvs, error: allErr } = await fetchAllPaginated(
        (from, to) =>
          ctx.serviceClient
            .from('invoices')
            .select('id, taxpayer_id, branch_cd, direction, status, is_paid, amount_paid, payment_status, due_date, payload')
            .eq('workspace_id', ctx.workspaceId)
            .eq('taxpayer_id', inv.taxpayer_id)
            .order('created_at', { ascending: false })
            .range(from, to),
      );
      if (allErr) {
        return safeInternalError(allErr, 'eis-invoices:record_settlement_all');
      }

      const customAccounts = await loadWorkspaceCustomAccounts(
        ctx.serviceClient,
        ctx.workspaceId,
      );

      let built: ReturnType<typeof buildSettlementAndJournal>;
      try {
        built = buildSettlementAndJournal({
          invoice: inv as unknown as InvoiceBalanceRow,
          allInvoices: (allInvs ?? []) as unknown as InvoiceBalanceRow[],
          settlementDate,
          amountSettledPhp,
          cwt2307Amt: Number(body['cwt2307Amt'] ?? 0),
          settlementCurrency: String(body['settlementCurrency'] ?? 'PHP'),
          settlementFxRate: Number(body['settlementFxRate'] ?? 1.0),
          arClearedPhp:
            body['arClearedPhp'] != null ? Number(body['arClearedPhp']) : null,
          paymentMethod: String(body['paymentMethod'] ?? 'BANK_TRANSFER'),
          referenceNo: String(body['referenceNo'] ?? ''),
          customAccounts,
        });
      } catch (valErr) {
        return errorResponse(
          valErr instanceof Error ? valErr.message : String(valErr),
          400,
        );
      }

      const je = built.journalEntry;
      const { data: jeRow, error: jeErr } = await ctx.serviceClient
        .from('cas_journal_entries')
        .insert({
          workspace_id: ctx.workspaceId,
          taxpayer_id: inv.taxpayer_id,
          invoice_id: inv.id,
          branch_cd: inv.branch_cd,
          book_type: je.bookType,
          entry_date: je.entryDate,
          reference_no: je.referenceNo,
          eis_unique_id: je.eisUniqueId,
          counterparty_name: je.counterpartyName,
          counterparty_tin: je.counterpartyTin,
          particulars: je.particulars,
          total_debit: je.totalDebit,
          total_credit: je.totalCredit,
          created_by: ctx.user.id,
        })
        .select('id')
        .single();
      if (jeErr || !jeRow) {
        return safeInternalError(jeErr, 'eis-invoices:record_settlement_je');
      }

      const { error: lineErr } = await ctx.serviceClient
        .from('cas_journal_lines')
        .insert(
          je.lines.map((ln, idx) => ({
            workspace_id: ctx.workspaceId,
            journal_entry_id: jeRow.id,
            line_no: idx + 1,
            account_code: ln.accountCode,
            account_name: ln.accountName,
            debit: ln.debit,
            credit: ln.credit,
          })),
        );
      if (lineErr) {
        return safeInternalError(lineErr, 'eis-invoices:record_settlement_lines');
      }

      const st = built.settlement;
      const { data: savedSt, error: stErr } = await ctx.serviceClient
        .from('invoice_settlements')
        .insert({
          workspace_id: ctx.workspaceId,
          taxpayer_id: st.taxpayerId,
          invoice_id: st.invoiceId,
          eis_unique_id: st.eisUniqueId,
          comp_invoice_id: st.compInvoiceId,
          direction: st.direction,
          settlement_date: st.settlementDate,
          amount_settled_php: st.amountSettledPhp,
          cwt_2307_amt: st.cwt2307Amt,
          settlement_currency: st.settlementCurrency,
          settlement_fx_rate: st.settlementFxRate,
          realized_fx_variance_php: st.realizedFxVariancePhp,
          payment_method: st.paymentMethod,
          reference_no: st.referenceNo,
          cas_entry_id: jeRow.id,
          created_by: ctx.user.id,
        })
        .select('*')
        .single();
      if (stErr || !savedSt) {
        return safeInternalError(stErr, 'eis-invoices:record_settlement_save');
      }

      const { error: updErr } = await ctx.serviceClient
        .from('invoices')
        .update({
          amount_paid: built.updatedInvoice.amountPaid,
          payment_status: built.updatedInvoice.paymentStatus,
          is_paid: built.updatedInvoice.isPaid,
          updated_at: new Date().toISOString(),
        })
        .eq('id', inv.id)
        .eq('workspace_id', ctx.workspaceId);
      if (updErr) {
        return safeInternalError(updErr, 'eis-invoices:record_settlement_upd');
      }

      const { data: tp } = await ctx.serviceClient
        .from('taxpayers')
        .select('tin')
        .eq('id', inv.taxpayer_id)
        .maybeSingle();
      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: 'RECORD_SETTLEMENT',
        taxpayerTin: String(tp?.tin ?? '000000000'),
        entityType: 'InvoiceSettlement',
        entityId: String(savedSt.id),
        details: `Settled ${st.compInvoiceId} (${st.direction}) PHP ${st.amountSettledPhp.toFixed(2)} via ${st.paymentMethod}.`,
      });

      return jsonResponse({
        settlement: serializeSettlementRow(savedSt as Record<string, unknown>),
      });
    }

    if (action === 'list_settlements') {
      const ctx = await requireWorkspaceAuth(req, { workspaceId });
      const taxpayerId =
        body['taxpayerId'] != null ? String(body['taxpayerId']).trim() : '';
      const invoiceId =
        body['invoiceId'] != null ? String(body['invoiceId']).trim() : '';

      let q = ctx.serviceClient
        .from('invoice_settlements')
        .select('*')
        .eq('workspace_id', ctx.workspaceId);
      if (taxpayerId) q = q.eq('taxpayer_id', taxpayerId);
      if (invoiceId) q = q.eq('invoice_id', invoiceId);

      const { data, error } = await q
        .order('settlement_date', { ascending: false })
        .order('created_at', { ascending: false })
        .limit(500);
      if (error) {
        return safeInternalError(error, 'eis-invoices:list_settlements');
      }
      return jsonResponse({
        settlements: (data ?? []).map((r) =>
          serializeSettlementRow(r as Record<string, unknown>),
        ),
      });
    }

    if (action === 'post_manual_journal') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId,
        allowedRoles: ['admin', 'accountant'],
        rateLimit: { bucketSuffix: 'manual_gj', limitPerMin: 30 },
      });
      const taxpayerId = String(body['taxpayerId'] ?? '').trim();
      const entryDate = String(body['entryDate'] ?? '').trim();
      const referenceNo = String(body['referenceNo'] ?? '').trim();
      const particulars = String(body['particulars'] ?? '').trim();
      const branchCd = String(body['branchCd'] ?? '0000').trim() || '0000';
      if (!taxpayerId) {
        return errorResponse('taxpayerId is required.', 400);
      }

      const { data: tp, error: tpErr } = await ctx.serviceClient
        .from('taxpayers')
        .select('id, tin')
        .eq('id', taxpayerId)
        .eq('workspace_id', ctx.workspaceId)
        .maybeSingle();
      if (tpErr || !tp) {
        return errorResponse('Taxpayer not found in workspace.', 404);
      }

      const entryYm = entryDate.slice(0, 7);
      const { data: locked } = await ctx.serviceClient
        .from('fiscal_period_locks')
        .select('id')
        .eq('taxpayer_id', tp.id)
        .eq('period_ym', entryYm)
        .eq('is_locked', true)
        .maybeSingle();
      if (locked) {
        return errorResponse(
          `PERIOD_LOCKED: Fiscal period ${entryYm} is closed and locked.`,
          409,
        );
      }

      const customAccounts = await loadWorkspaceCustomAccounts(
        ctx.serviceClient,
        ctx.workspaceId,
      );
      const rawLines = Array.isArray(body['lines'])
        ? (body['lines'] as ManualJournalLineInput[])
        : [];

      let draft: ReturnType<typeof validateManualJournal>;
      try {
        draft = validateManualJournal({
          entryDate,
          referenceNo,
          particulars,
          counterpartyName:
            body['counterpartyName'] != null
              ? String(body['counterpartyName'])
              : 'Internal Adjustment',
          counterpartyTin:
            body['counterpartyTin'] != null
              ? String(body['counterpartyTin'])
              : null,
          lines: rawLines,
          customAccounts,
        });
      } catch (valErr) {
        return errorResponse(
          valErr instanceof Error ? valErr.message : String(valErr),
          400,
        );
      }

      const { data: jeRow, error: jeErr } = await ctx.serviceClient
        .from('cas_journal_entries')
        .insert({
          workspace_id: ctx.workspaceId,
          taxpayer_id: tp.id,
          branch_cd: branchCd,
          book_type: draft.bookType,
          entry_date: draft.entryDate,
          reference_no: draft.referenceNo,
          eis_unique_id: draft.eisUniqueId,
          counterparty_name: draft.counterpartyName,
          counterparty_tin: draft.counterpartyTin,
          particulars: draft.particulars,
          total_debit: draft.totalDebit,
          total_credit: draft.totalCredit,
          created_by: ctx.user.id,
        })
        .select('id, created_at')
        .single();
      if (jeErr || !jeRow) {
        return safeInternalError(jeErr, 'eis-invoices:post_manual_journal');
      }

      const { error: lineErr } = await ctx.serviceClient
        .from('cas_journal_lines')
        .insert(
          draft.lines.map((ln, idx) => ({
            workspace_id: ctx.workspaceId,
            journal_entry_id: jeRow.id,
            line_no: idx + 1,
            account_code: ln.accountCode,
            account_name: ln.accountName,
            debit: ln.debit,
            credit: ln.credit,
          })),
        );
      if (lineErr) {
        return safeInternalError(lineErr, 'eis-invoices:post_manual_journal_lines');
      }

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: 'POST_MANUAL_GJ',
        taxpayerTin: String(tp.tin),
        entityType: 'CasJournalEntry',
        entityId: String(jeRow.id),
        details: `Posted manual GJ ${draft.referenceNo} (${draft.entryDate}) for PHP ${draft.totalDebit.toFixed(2)}.`,
      });

      return jsonResponse({
        entry: {
          id: jeRow.id,
          taxpayerId: tp.id,
          branchCd,
          ...draft,
          createdAt: jeRow.created_at,
        },
      });
    }

    if (action === 'aging_report') {
      const ctx = await requireWorkspaceAuth(req, {
        workspaceId,
        allowedRoles: ['admin', 'accountant', 'auditor'],
      });
      let taxpayerId =
        body['taxpayerId'] != null ? String(body['taxpayerId']).trim() : '';
      if (!taxpayerId) {
        const { data: firstTp } = await ctx.serviceClient
          .from('taxpayers')
          .select('id')
          .eq('workspace_id', ctx.workspaceId)
          .order('created_at', { ascending: true })
          .limit(1)
          .maybeSingle();
        if (!firstTp) {
          return errorResponse('No Taxpayer TIN registered in workspace.', 404);
        }
        taxpayerId = String(firstTp.id);
      }

      const { data: invs, error: invErr } = await fetchAllPaginated(
        (from, to) =>
          ctx.serviceClient
            .from('invoices')
            .select('id, taxpayer_id, branch_cd, direction, status, is_paid, amount_paid, payment_status, due_date, payload')
            .eq('workspace_id', ctx.workspaceId)
            .eq('taxpayer_id', taxpayerId)
            .order('created_at', { ascending: false })
            .range(from, to),
      );
      if (invErr) {
        return safeInternalError(invErr, 'eis-invoices:aging_report');
      }

      try {
        const report = computeAgingReport({
          taxpayerId,
          invoices: (invs ?? []) as unknown as InvoiceBalanceRow[],
          direction: String(body['direction'] ?? 'SALES'),
          asOfDate: body['asOfDate'] != null ? String(body['asOfDate']) : null,
        });
        return jsonResponse(report);
      } catch (valErr) {
        return errorResponse(
          valErr instanceof Error ? valErr.message : String(valErr),
          400,
        );
      }
    }

    await requireAuthenticatedUser(req);
    return errorResponse(`Unsupported invoice action: ${action}`, 400);
  } catch (err) {
    if (err instanceof HttpAuthError || err instanceof HttpSecurityError) {
      return errorResponse(err.message, err.status);
    }
    if (err instanceof Error && err.message.startsWith('PERIOD_LOCKED:')) {
      return errorResponse(err.message, 409);
    }
    return safeInternalError(err, 'eis-invoices');
  }
  })();
  return withCors(req, response);
});
