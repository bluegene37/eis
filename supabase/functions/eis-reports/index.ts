// Gene - Nov, 24, 2026: Edge Function for BIR Statutory Reports (RELIEF SLSP, SAWT, QAP 1601-EQ, Form 2307)
// with optional archival to private Supabase Storage (`eis-exports`).
import type { SupabaseClient } from '@supabase/supabase-js';
import { HttpAuthError, requireWorkspaceAuth } from '../_shared/auth.ts';
import type { BirAddress, BirEisPayloadV201 } from '../_shared/bir_tax.ts';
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
