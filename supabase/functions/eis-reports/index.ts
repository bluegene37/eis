// Gene - Nov, 24, 2026: Edge Function for BIR Statutory Reports (RELIEF SLSP, SAWT, QAP 1601-EQ, Form 2307)
// with optional archival to private Supabase Storage (`eis-exports`).
import type { SupabaseClient } from '@supabase/supabase-js';
import { HttpAuthError, requireWorkspaceAuth } from '../_shared/auth.ts';
// Gene - Dec, 30, 2026: import Form 2306, 1604-E/F, CAS Annex A-F, and COA helpers
import {
  buildAnnual1604Return,
  buildForm2306,
  evaluateCasAnnexReadiness,
} from '../_shared/annual_returns_fx.ts';
import type { BirAddress, BirEisPayloadV201 } from '../_shared/bir_tax.ts';
import { type CasJournalEntryDraft } from '../_shared/cas_books.ts';
// Gene - Dec, 4, 2026: apply origin-aware CORS headers via withCors
// Gene - Dec, 5, 2026: enforce bounded JSON parsing and sanitized error responses
import { errorResponse, handleCors, jsonResponse, withCors } from '../_shared/cors.ts';
import { appendAuditEntry } from '../_shared/invoice_pipeline.ts';
import {
  // Gene - Dec, 25, 2026: paginate statutory report queries past PostgREST 1000-row limit
  fetchAllPaginated,
  HttpSecurityError,
  readBoundedJsonBody,
  safeInternalError,
} from '../_shared/security.ts';
import { loadWorkspaceCustomAccounts } from '../_shared/settlement_aging.ts';
// Gene - Dec, 25, 2026: import BIR Form 2550Q and 1601-EQ generators
import {
  generateBirForm2307,
  generateForm1601eqReport,
  generateForm2550qReport,
  generateSlspReport,
  generateWithholdingDatReport,
} from '../_shared/statutory_reports.ts';

async function loadTaxpayerWithAddress(
  serviceClient: SupabaseClient,
  workspaceId: string,
  requestedTaxpayerId?: string | null,
) {
  let q = serviceClient
    .from('taxpayers')
    // .select('id, tin, registered_name, business_name')
    // Gene - Dec, 23, 2026: include rdo_code for statutory .DAT headers
    .select('id, tin, registered_name, business_name, rdo_code')
    .eq('workspace_id', workspaceId);
  if (requestedTaxpayerId) q = q.eq('id', requestedTaxpayerId);
  else q = q.order('created_at', { ascending: true }).limit(1);

  const { data: tp, error } = await q.maybeSingle();
  if (error || !tp) {
    throw new Error('Taxpayer profile not found in workspace.');
  }

  const { data: br } = await serviceClient
    .from('taxpayer_branches')
    .select('address')
    .eq('taxpayer_id', tp.id)
    .order('branch_cd', { ascending: true })
    .limit(1)
    .maybeSingle();

  return {
    id: String(tp.id),
    tin: String(tp.tin),
    registered_name: String(tp.registered_name),
    business_name: String(tp.business_name),
    rdo_code: String(tp.rdo_code ?? '044'),
    head_office_address: (br?.address as BirAddress | null) ?? null,
  };
}

// Deno.serve(async (req: Request) => {
// Gene - Dec, 4, 2026: wrap reports handler with origin-aware CORS
Deno.serve(async (req: Request) => {
  const response = await (async (): Promise<Response> => {
  const cors = handleCors(req);
  if (cors) return cors;

  try {
    // Gene - Dec, 24, 2026: accept POST only
    if (req.method !== 'POST') {
      return errorResponse('Method not allowed. Use POST.', 405);
    }
    const { body } = await readBoundedJsonBody(req);
    const action = String(body['action'] ?? 'slsp');
    const workspaceId =
      body['workspaceId'] != null ? String(body['workspaceId']) : null;
    const taxpayerId =
      body['taxpayerId'] != null ? String(body['taxpayerId']) : null;
    const archiveToStorage = body['archiveToStorage'] === true;

    const ctx = await requireWorkspaceAuth(req, {
      workspaceId,
      allowedRoles: ['admin', 'accountant', 'auditor'],
      rateLimit: { bucketSuffix: 'reports', limitPerMin: 30 },
    });

    const sanitizeStorageName = (rawName: unknown): string | null => {
      const cleaned = String(rawName ?? '')
        .trim()
        .replace(/[^A-Za-z0-9._-]/g, '_');
      if (!cleaned || cleaned.includes('..')) return null;
      return cleaned;
    };

    if (action === 'form2307') {
      const invoiceId = String(body['invoiceId'] ?? '').trim();
      if (!invoiceId) {
        return errorResponse('invoiceId is required.', 400);
      }
      const { data: inv, error } = await ctx.serviceClient
        .from('invoices')
        .select('taxpayer_id, payload')
        .eq('id', invoiceId)
        .eq('workspace_id', ctx.workspaceId)
        .maybeSingle();

      if (error || !inv) {
        return errorResponse(`Invoice ${invoiceId} not found.`, 404);
      }

      const payload = inv.payload as BirEisPayloadV201;
      const report = generateBirForm2307(payload);

      if (archiveToStorage && report['printableHtml']) {
        // const path = `${ctx.workspaceId}/${inv.taxpayer_id}/FORM2307-${payload.CompInvoiceId}.html`;
        // Gene - Dec, 23, 2026: sanitize CompInvoiceId so slashes in invoice refs do not split storage paths
        // const safeRef = payload.CompInvoiceId.replace(/[^A-Za-z0-9._-]/g, '_');
        // const path = `${ctx.workspaceId}/${inv.taxpayer_id}/FORM2307-${safeRef}.html`;
        // await ctx.serviceClient.storage
        //   .from('eis-exports')
        //   .upload(path, String(report['printableHtml']), {
        //     contentType: 'text/html',
        //     upsert: true,
        //   });
        // Gene - Dec, 24, 2026: reject traversal filenames and surface storage upload failures
        const safeName = sanitizeStorageName(`FORM2307-${payload.CompInvoiceId}.html`);
        if (!safeName) {
          return errorResponse('Invalid archive filename for Form 2307.', 400);
        }
        const path = `${ctx.workspaceId}/${inv.taxpayer_id}/${safeName}`;
        const { error: uploadErr } = await ctx.serviceClient.storage
          .from('eis-exports')
          .upload(path, String(report['printableHtml']), {
            contentType: 'text/html',
            upsert: true,
          });
        if (uploadErr) {
          return safeInternalError(uploadErr, 'eis-reports:upload_form2307');
        }
      }

      return jsonResponse(report);
    }

    if (action === 'archive_pdf') {
      const rawFilename = String(body['filename'] ?? '').trim();
      const rawBase64 = String(body['pdfBase64'] ?? '').trim();
      if (!rawFilename || !rawBase64) {
        return errorResponse('filename and pdfBase64 are required.', 400);
      }
      if (
        rawFilename.includes('..') ||
        rawFilename.includes('/') ||
        rawFilename.includes('\\')
      ) {
        return errorResponse('Invalid PDF archive filename.', 400);
      }
      const safeName = sanitizeStorageName(rawFilename);
      if (!safeName || !safeName.toLowerCase().endsWith('.pdf')) {
        return errorResponse(
          'PDF archive filename must be a clean .pdf filename.',
          400,
        );
      }

      let bytes: Uint8Array;
      try {
        const bin = atob(rawBase64);
        bytes = new Uint8Array(bin.length);
        for (let i = 0; i < bin.length; i++) {
          bytes[i] = bin.charCodeAt(i);
        }
      } catch {
        return errorResponse('Invalid base64 PDF payload.', 400);
      }

      if (bytes.length < 8 || bytes.length > 10 * 1024 * 1024) {
        return errorResponse(
          'PDF payload size must be between 8 bytes and 10 MB.',
          400,
        );
      }
      const header = new TextDecoder().decode(bytes.subarray(0, 5));
      if (!header.startsWith('%PDF-')) {
        return errorResponse('Payload does not have a valid %PDF- header.', 400);
      }

      const tpInfo = await loadTaxpayerWithAddress(
        ctx.serviceClient,
        ctx.workspaceId,
        taxpayerId,
      );
      const storagePath = `${ctx.workspaceId}/${tpInfo.id}/${safeName}`;
      const { error: uploadErr } = await ctx.serviceClient.storage
        .from('eis-exports')
        .upload(storagePath, bytes, {
          contentType: 'application/pdf',
          upsert: true,
        });
      if (uploadErr) {
        return safeInternalError(uploadErr, 'eis-reports:archive_pdf');
      }

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: 'ARCHIVE_PDF_REPORT',
        taxpayerTin: tpInfo.tin,
        entityType: 'StatutoryReport',
        entityId: safeName,
        details: `Archived PDF report ${safeName} (${bytes.length} bytes) to eis-exports.`,
      });

      return jsonResponse({
        archived: true,
        path: storagePath,
        bytes: bytes.length,
      });
    }

    const tp = await loadTaxpayerWithAddress(
      ctx.serviceClient,
      ctx.workspaceId,
      taxpayerId,
    );

    /*
    const { data: invRows, error: invErr } = await ctx.serviceClient
      .from('invoices')
      // .select('direction, payload')
      // Gene - Dec, 23, 2026: exclude REJECTED invoices from statutory reports
      .select('direction, status, payload')
      .eq('workspace_id', ctx.workspaceId)
      .eq('taxpayer_id', tp.id)
      .neq('status', 'REJECTED')
      .order('created_at', { ascending: false });
    */
    // Gene - Dec, 25, 2026: fetch all pages of non-rejected invoices so filings never drop rows past 1000
    const filterByPeriod = body['filterByPeriod'] === true;
    // const rawPeriod = String(
    //   body['period'] ?? (action === 'withholding' ? '202612' : '202611'),
    // )
    // Gene - Dec, 25, 2026: default quarterly period for form_2550q and form_1601eq
    const defaultPeriod =
      action === 'form_2550q' || action === 'form_1601eq'
        ? '2026Q4'
        : action === 'withholding'
        ? '202612'
        : '202611';
    const rawPeriod = String(body['period'] ?? defaultPeriod)
      .trim()
      .toUpperCase();
    let periodStartDate: string | null = null;
    let periodEndDate: string | null = null;
    if (filterByPeriod) {
      if (/^\d{6}$/.test(rawPeriod)) {
        const yr = Number(rawPeriod.slice(0, 4));
        const mo = Number(rawPeriod.slice(4, 6));
        if (mo >= 1 && mo <= 12) {
          periodStartDate = `${yr}-${String(mo).padStart(2, '0')}-01`;
          const nextYr = mo === 12 ? yr + 1 : yr;
          const nextMo = mo === 12 ? 1 : mo + 1;
          periodEndDate = `${nextYr}-${String(nextMo).padStart(2, '0')}-01`;
        }
      } else {
        const qm = /^(\d{4})Q([1-4])$/.exec(rawPeriod);
        if (qm) {
          const yr = Number(qm[1]);
          const q = Number(qm[2]);
          const startMo = (q - 1) * 3 + 1;
          const endMo = startMo + 3;
          periodStartDate = `${yr}-${String(startMo).padStart(2, '0')}-01`;
          periodEndDate =
            endMo > 12
              ? `${yr + 1}-01-01`
              : `${yr}-${String(endMo).padStart(2, '0')}-01`;
        }
      }
    }

    const { data: invRows, error: invErr } = await fetchAllPaginated(
      (from, to) => {
        let q = ctx.serviceClient
          .from('invoices')
          .select('direction, status, payload')
          .eq('workspace_id', ctx.workspaceId)
          .eq('taxpayer_id', tp.id)
          .neq('status', 'REJECTED');
        if (periodStartDate && periodEndDate) {
          q = q.gte('issue_dtm', periodStartDate).lt('issue_dtm', periodEndDate);
        }
        return q.order('created_at', { ascending: false }).range(from, to);
      },
    );

    if (invErr) {
      // return errorResponse(`Failed to query invoices: ${invErr.message}`, 500);
      return safeInternalError(invErr, 'eis-reports:invoices');
    }

    const records = (invRows ?? []).map((r) => ({
      direction: String(r.direction),
      status: String(r.status),
      payload: r.payload as BirEisPayloadV201,
    }));

    if (action === 'slsp') {
      // const kind = String(body['kind'] ?? 'SALES');
      // const period = String(body['period'] ?? '202611');
      // Gene - Dec, 24, 2026: validate report kind and fiscal period before building .DAT files
      const kind = String(body['kind'] ?? 'SALES').trim().toUpperCase();
      const period = String(body['period'] ?? '202611').trim().toUpperCase();
      if (!['SALES', 'PURCHASES'].includes(kind)) {
        return errorResponse('SLSP kind must be SALES or PURCHASES.', 400);
      }
      if (!/^\d{6}$/.test(period) && !/^\d{4}Q[1-4]$/.test(period)) {
        return errorResponse('period must be YYYYMM or YYYYQ[1-4].', 400);
      }
      const report = generateSlspReport(tp, records, kind, period, {
        filterByPeriod,
      });

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: `EXPORT_SLSP_${kind}`,
        taxpayerTin: tp.tin,
        entityType: 'StatutoryReport',
        entityId: String(report['filename']),
        details: `Generated BIR RELIEF SLSP (${kind}) ${report['filename']} with ${report['rowCount']} record(s).`,
      });

      if (archiveToStorage) {
        // const path = `${ctx.workspaceId}/${tp.id}/${report['filename']}`;
        // await ctx.serviceClient.storage
        //   .from('eis-exports')
        //   .upload(path, String(report['datContent']), {
        //     contentType: 'text/plain',
        //     upsert: true,
        //   });
        const safeName = sanitizeStorageName(report['filename']);
        if (!safeName) {
          return errorResponse('Invalid archive filename for SLSP report.', 400);
        }
        const path = `${ctx.workspaceId}/${tp.id}/${safeName}`;
        const { error: uploadErr } = await ctx.serviceClient.storage
          .from('eis-exports')
          .upload(path, String(report['datContent']), {
            contentType: 'text/plain',
            upsert: true,
          });
        if (uploadErr) {
          return safeInternalError(uploadErr, 'eis-reports:upload_slsp');
        }
      }

      return jsonResponse(report);
    }

    if (action === 'withholding') {
      // const kind = String(body['kind'] ?? 'SAWT');
      // const period = String(body['period'] ?? '202612');
      const kind = String(body['kind'] ?? 'SAWT').trim().toUpperCase();
      const period = String(body['period'] ?? '202612').trim().toUpperCase();
      if (!['SAWT', 'QAP'].includes(kind)) {
        return errorResponse('Withholding report kind must be SAWT or QAP.', 400);
      }
      if (!/^\d{6}$/.test(period) && !/^\d{4}Q[1-4]$/.test(period)) {
        return errorResponse('period must be YYYYMM or YYYYQ[1-4].', 400);
      }
      const report = generateWithholdingDatReport(tp, records, kind, period, {
        filterByPeriod,
      });

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: `EXPORT_${kind}_DAT`,
        taxpayerTin: tp.tin,
        entityType: 'StatutoryReport',
        entityId: String(report['filename']),
        details: `Generated BIR ${kind} ${report['filename']} with ${report['rowCount']} record(s).`,
      });

      if (archiveToStorage) {
        // const path = `${ctx.workspaceId}/${tp.id}/${report['filename']}`;
        // await ctx.serviceClient.storage
        //   .from('eis-exports')
        //   .upload(path, String(report['datContent']), {
        //     contentType: 'text/plain',
        //     upsert: true,
        //   });
        const safeName = sanitizeStorageName(report['filename']);
        if (!safeName) {
          return errorResponse('Invalid archive filename for withholding report.', 400);
        }
        const path = `${ctx.workspaceId}/${tp.id}/${safeName}`;
        const { error: uploadErr } = await ctx.serviceClient.storage
          .from('eis-exports')
          .upload(path, String(report['datContent']), {
            contentType: 'text/plain',
            upsert: true,
          });
        if (uploadErr) {
          return safeInternalError(uploadErr, 'eis-reports:upload_withholding');
        }
      }

      return jsonResponse(report);
    }

    // Gene - Dec, 25, 2026: expose BIR Form 2550Q and Form 1601-EQ statutory reports
    if (action === 'form_2550q' || action === 'form_1601eq') {
      const period = String(body['period'] ?? '2026Q4').trim().toUpperCase();
      if (!/^\d{6}$/.test(period) && !/^\d{4}Q[1-4]$/.test(period)) {
        return errorResponse('period must be YYYYMM or YYYYQ[1-4].', 400);
      }

      const is2550q = action === 'form_2550q';
      const report = is2550q
        ? generateForm2550qReport(tp, records, period, { filterByPeriod })
        : generateForm1601eqReport(tp, records, period, { filterByPeriod });

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: is2550q ? 'EXPORT_FORM_2550Q' : 'EXPORT_FORM_1601EQ',
        taxpayerTin: tp.tin,
        entityType: 'StatutoryReport',
        entityId: String(report['filename']),
        details: `Generated ${is2550q ? 'BIR Form 2550Q' : 'BIR Form 1601-EQ'} ${report['filename']} (${report['rowCount']} invoice(s)).`,
      });

      if (archiveToStorage) {
        const safeName = sanitizeStorageName(report['filename']);
        if (!safeName) {
          return errorResponse('Invalid archive filename for statutory report.', 400);
        }
        const path = `${ctx.workspaceId}/${tp.id}/${safeName}`;
        const { error: uploadErr } = await ctx.serviceClient.storage
          .from('eis-exports')
          .upload(path, String(report['csvContent']), {
            contentType: 'text/csv',
            upsert: true,
          });
        if (uploadErr) {
          return safeInternalError(uploadErr, `eis-reports:upload_${action}`);
        }
      }

      return jsonResponse(report);
    }

    // Gene - Dec, 30, 2026: Form 2306 (FWT), Annual 1604-E / 1604-F, and CAS Annex A-F readiness routes
    if (action === 'form_2306') {
      const period = String(body['period'] ?? '2026Q4').trim().toUpperCase();
      if (!/^\d{4}(\d{2}|Q[1-4])?$/.test(period)) {
        return errorResponse('period must be YYYY, YYYYMM, or YYYYQ[1-4].', 400);
      }
      const supplierTin =
        body['supplierTin'] != null ? String(body['supplierTin']).trim() : null;
      const report = buildForm2306({
        taxpayer: tp,
        invoices: records.map((r, i) => ({
          id: `row-${i}`,
          taxpayer_id: tp.id,
          direction: r.direction,
          status: r.status,
          payload: r.payload,
        })),
        period,
        supplierTin,
      });

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: 'EXPORT_FORM_2306',
        taxpayerTin: tp.tin,
        entityType: 'StatutoryReport',
        entityId: report.certificateNo,
        details: `Generated BIR Form 2306 (${period}): Total FWT PHP ${report.totalFinalTaxWithheld.toFixed(2)}.`,
      });

      if (archiveToStorage) {
        const safeName = sanitizeStorageName(`${report.certificateNo}.html`);
        if (!safeName) {
          return errorResponse('Invalid archive filename for Form 2306.', 400);
        }
        const path = `${ctx.workspaceId}/${tp.id}/${safeName}`;
        const { error: uploadErr } = await ctx.serviceClient.storage
          .from('eis-exports')
          .upload(path, report.htmlContent, {
            contentType: 'text/html',
            upsert: true,
          });
        if (uploadErr) {
          return safeInternalError(uploadErr, 'eis-reports:upload_form_2306');
        }
      }

      return jsonResponse(report);
    }

    if (action === 'form_1604e' || action === 'form_1604f') {
      const formCode = action === 'form_1604e' ? '1604-E' : '1604-F';
      const taxYear = Math.trunc(
        Number(body['taxYear'] ?? new Date().getUTCFullYear()),
      );
      if (!Number.isFinite(taxYear) || taxYear < 2000 || taxYear > 2100) {
        return errorResponse('taxYear must be a valid 4-digit year.', 400);
      }

      const report = buildAnnual1604Return({
        taxpayer: tp,
        invoices: records.map((r, i) => ({
          id: `row-${i}`,
          taxpayer_id: tp.id,
          direction: r.direction,
          status: r.status,
          payload: r.payload,
        })),
        formCode,
        taxYear,
      });

      await appendAuditEntry(ctx.serviceClient, {
        workspaceId: ctx.workspaceId,
        actorId: ctx.user.id,
        actor: ctx.actor,
        action: `EXPORT_ANNUAL_${formCode}`,
        taxpayerTin: tp.tin,
        entityType: 'StatutoryReport',
        entityId: report.filename,
        details: `Generated BIR Form ${formCode} (${taxYear}): ${report.rows.length} row(s), Tax Withheld PHP ${report.totalTaxWithheld.toFixed(2)}.`,
      });

      if (archiveToStorage) {
        const safeName = sanitizeStorageName(report.filename);
        if (!safeName) {
          return errorResponse(`Invalid archive filename for ${formCode}.`, 400);
        }
        const path = `${ctx.workspaceId}/${tp.id}/${safeName}`;
        const { error: uploadErr } = await ctx.serviceClient.storage
          .from('eis-exports')
          .upload(path, report.datContent, {
            contentType: 'text/plain',
            upsert: true,
          });
        if (uploadErr) {
          return safeInternalError(uploadErr, `eis-reports:upload_${action}`);
        }
      }

      return jsonResponse(report);
    }

    if (action === 'cas_annex_readiness') {
      const [
        { data: tpRow },
        { data: branchRows },
        { data: secretData },
        invFullRes,
        jeRes,
        { data: permits },
        { data: auditVer },
        customAccounts,
      ] = await Promise.all([
        ctx.serviceClient
          .from('taxpayers')
          .select('id, tin, registered_name, business_name, public_key_json')
          .eq('id', tp.id)
          .single(),
        ctx.serviceClient
          .from('taxpayer_branches')
          .select('branch_cd, address')
          .eq('taxpayer_id', tp.id),
        ctx.serviceClient.rpc('get_taxpayer_secret', { p_taxpayer_id: tp.id }),
        fetchAllPaginated((from, to) =>
          ctx.serviceClient
            .from('invoices')
            .select('id, taxpayer_id, direction, status, jws_token, payload')
            .eq('workspace_id', ctx.workspaceId)
            .eq('taxpayer_id', tp.id)
            .order('created_at', { ascending: true })
            .range(from, to),
        ),
        fetchAllPaginated((from, to) =>
          ctx.serviceClient
            .from('cas_journal_entries')
            .select('*, cas_journal_lines(*)')
            .eq('workspace_id', ctx.workspaceId)
            .eq('taxpayer_id', tp.id)
            .order('created_at', { ascending: true })
            .range(from, to),
        ),
        ctx.serviceClient
          .from('compliance_permits')
          .select('taxpayer_id, permit_type, permit_number, status, expires_at')
          .eq('workspace_id', ctx.workspaceId),
        ctx.serviceClient.rpc('verify_workspace_audit_trail', {
          p_workspace_id: ctx.workspaceId,
        }),
        loadWorkspaceCustomAccounts(ctx.serviceClient, ctx.workspaceId),
      ]);

      // Gene - Dec, 30, 2026: surface paginated query errors instead of reading empty data
      if (invFullRes.error) throw invFullRes.error;
      if (jeRes.error) throw jeRes.error;

      const secRow = Array.isArray(secretData) ? secretData[0] : secretData;
      const journalDrafts: Array<CasJournalEntryDraft & { taxpayerId: string }> =
        (jeRes.data ?? []).map((r) => {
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

      const readiness = evaluateCasAnnexReadiness({
        taxpayer: {
          id: tp.id,
          tin: tp.tin,
          registered_name: tp.registered_name,
          business_name: tp.business_name,
          public_key_json: String(tpRow?.public_key_json ?? ''),
          has_secrets: Boolean(secRow?.encrypted_private_key_jwk),
          branches: (branchRows ?? []).map((b) => ({
            branch_cd: String(b.branch_cd),
            address: (b.address as Record<string, unknown> | null) ?? null,
          })),
        },
        invoices: (invFullRes.data ?? []).map((r) => ({
          id: String(r.id),
          taxpayer_id: String(r.taxpayer_id),
          direction: String(r.direction),
          status: String(r.status),
          jws_token: String(r.jws_token ?? ''),
          payload: r.payload as BirEisPayloadV201,
        })),
        journalEntries: journalDrafts,
        permits: (permits ?? []).map((p) => ({
          taxpayer_id: p.taxpayer_id != null ? String(p.taxpayer_id) : null,
          permit_type: String(p.permit_type),
          permit_number: String(p.permit_number),
          status: String(p.status),
          expires_at: p.expires_at != null ? String(p.expires_at) : null,
        })),
        auditVerification:
          (auditVer as {
            valid?: boolean;
            totalEntries?: number;
            brokenAtSeq?: number | null;
          } | null) ?? { valid: false, totalEntries: 0 },
        customAccounts,
      });

      return jsonResponse(readiness);
    }

    return errorResponse(`Unsupported report action: ${action}`, 400);
  } catch (err) {
    if (err instanceof HttpAuthError || err instanceof HttpSecurityError) {
      return errorResponse(err.message, err.status);
    }
    return safeInternalError(err, 'eis-reports');
  }
  })();
  return withCors(req, response);
});
