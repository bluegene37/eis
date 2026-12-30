// Gene - Dec, 5, 2026: Shared middleware operations for outbound signed webhooks,
// 3-way reconciliation, 3-day SLA alerts, and workspace middleware demo seeding.
import type { SupabaseClient } from '@supabase/supabase-js';
// import { pfrsChartOfAccounts } from './cas_books.ts';
// import { fromCents, toCents } from './bir_tax.ts';
// Gene - Dec, 30, 2026: import 3-way reconciliation helpers and centavo math
import { pfrsChartOfAccounts, type CasJournalEntryDraft } from './cas_books.ts';
import { type BirEisPayloadV201, fromCents, toCents } from './bir_tax.ts';
import { fromCentavos, toCentavos } from './centavo_math.ts';
import {
  type ErpControlInvoiceRow,
  matchThreeWayExceptions,
  parseErpControlRegister,
} from './reconciliation_catalog.ts';
// Gene - Dec, 24, 2026: resolve DNS before outbound webhook delivery
// import { assertSafeOutboundUrl, computeHmacSha256Hex } from './security.ts';
// Gene - Dec, 25, 2026: paginate reconciliation queries past 1000-row PostgREST cap
import {
  assertSafeOutboundUrlResolved,
  computeHmacSha256Hex,
  fetchAllPaginated,
} from './security.ts';
import { decryptVaultSecret } from './vault.ts';

export const supportedConnectors = [
  'sap_b1',
  'netsuite',
  'dynamics365',
  'odoo',
  'xero',
  'quickbooks',
  'zoho_books',
  'qne',
  'csv',
  'generic_pos',
  'desktop',
] as const;

export function connectorTier(connector: string): string {
  switch (connector) {
    case 'sap_b1':
    case 'netsuite':
    case 'dynamics365':
      return 'enterprise';
    case 'qne':
      return 'local_ph';
    case 'generic_pos':
    case 'desktop':
    case 'csv':
      return 'desktop';
    default:
      return 'sme';
  }
}

export function sourceSystemForConnector(connector: string): string {
  switch (connector.toLowerCase()) {
    case 'sap_b1':
      return 'SAP_B1';
    case 'netsuite':
      return 'NETSUITE';
    case 'dynamics365':
      return 'DYNAMICS365';
    case 'xero':
      return 'XERO';
    case 'quickbooks':
      return 'QUICKBOOKS';
    case 'odoo':
      return 'ODOO';
    case 'zoho_books':
      return 'ZOHO_BOOKS';
    case 'qne':
      return 'QNE';
    case 'csv':
      return 'CSV_BATCH';
    default:
      return 'DESKTOP_BRIDGE';
  }
}

export async function enqueueOutboundWebhook(
  serviceClient: SupabaseClient,
  params: {
    workspaceId: string;
    connectionId?: string | null;
    invoiceId: string;
    sourceSystem: string;
    docType: string;
    status: string;
    payload: Record<string, unknown>;
    receipt: Record<string, unknown>;
  },
): Promise<void> {
  let connectionId = params.connectionId ?? null;
  let targetUrl: string | null = null;

  if (connectionId) {
    const { data } = await serviceClient
      .from('erp_connections')
      .select('id, outbound_webhook_url, status')
      .eq('id', connectionId)
      .eq('workspace_id', params.workspaceId)
      .maybeSingle();
    if (data && data.status === 'ACTIVE' && data.outbound_webhook_url) {
      targetUrl = String(data.outbound_webhook_url);
    }
  } else {
    const connKey = params.sourceSystem.toLowerCase();
    const { data } = await serviceClient
      .from('erp_connections')
      .select('id, outbound_webhook_url, status')
      .eq('workspace_id', params.workspaceId)
      .eq('connector', connKey)
      .eq('status', 'ACTIVE')
      .not('outbound_webhook_url', 'is', null)
      .limit(1)
      .maybeSingle();
    if (data && data.outbound_webhook_url) {
      connectionId = String(data.id);
      targetUrl = String(data.outbound_webhook_url);
    }
  }

  if (!targetUrl) return;

  const eventType =
    params.status === 'REJECTED'
      ? 'invoice.rejected'
      : params.status === 'QUEUED_RETRY'
      ? 'invoice.queued_retry'
      : params.docType === '03'
      ? 'credit_memo.transmitted'
      : params.docType === '04'
      ? 'debit_memo.transmitted'
      : 'invoice.transmitted';

  await serviceClient.from('outbound_webhook_deliveries').insert({
    workspace_id: params.workspaceId,
    connection_id: connectionId,
    invoice_id: params.invoiceId,
    event_type: eventType,
    target_url: targetUrl,
    payload: {
      event: eventType,
      timestamp: new Date().toISOString(),
      invoiceId: params.invoiceId,
      eisUniqueId: params.payload['EisUniqueId'] ?? null,
      compInvoiceId: params.payload['CompInvoiceId'] ?? null,
      status: params.status,
      birAckId: params.receipt['birAckId'] ?? null,
      ackCode: params.receipt['ackCode'] ?? null,
      errors: params.receipt['errors'] ?? [],
    },
    status: 'PENDING',
    next_attempt_at: new Date().toISOString(),
  });
}

export async function dispatchPendingOutboundWebhooks(
  serviceClient: SupabaseClient,
  workspaceId?: string | null,
): Promise<{ attempted: number; delivered: number; failed: number }> {
  let q = serviceClient
    .from('outbound_webhook_deliveries')
    .select('*')
    .in('status', ['PENDING', 'FAILED'])
    .lte('next_attempt_at', new Date().toISOString())
    .order('created_at', { ascending: true })
    // .limit(50);
    // Gene - Dec, 23, 2026: wire EIS_WEBHOOK_MAX_BATCH env var (clamped 1..200)
    .limit(
      (() => {
        const raw = Number(Deno.env.get('EIS_WEBHOOK_MAX_BATCH') ?? '50');
        return Number.isFinite(raw) ? Math.max(1, Math.min(200, Math.trunc(raw))) : 50;
      })(),
    );

  if (workspaceId) {
    q = q.eq('workspace_id', workspaceId);
  }

  const { data: rows } = await q;
  const list = rows ?? [];
  let delivered = 0;
  let failed = 0;

  for (const row of list) {
    const attemptCount = Number(row.attempt_count ?? 0) + 1;
    const bodyText = JSON.stringify(row.payload ?? {});
    const ts = Math.floor(Date.now() / 1000).toString();
    let signatureHeader: string | null = null;

    if (row.connection_id) {
      const { data: secRows } = await serviceClient.rpc(
        'get_erp_connection_secret',
        { p_connection_id: row.connection_id },
      );
      const secRow = Array.isArray(secRows) ? secRows[0] : secRows;
      if (secRow?.encrypted_outbound_secret) {
        const plain = await decryptVaultSecret(
          String(secRow.encrypted_outbound_secret),
        );
        const hex = await computeHmacSha256Hex(plain, `${ts}.${bodyText}`);
        signatureHeader = `sha256=${hex}`;
      }
    }

    try {
      // const safeUrl = assertSafeOutboundUrl(String(row.target_url));
      const safeUrl = await assertSafeOutboundUrlResolved(String(row.target_url));
      const res = await fetch(safeUrl.toString(), {
        method: 'POST',
        // Gene - Dec, 23, 2026: disallow redirects to block SSRF redirect bypasses
        redirect: 'error',
        headers: {
          'Content-Type': 'application/json',
          'X-EIS-Event': String(row.event_type),
          'X-EIS-Timestamp': ts,
          ...(signatureHeader ? { 'X-EIS-Signature': signatureHeader } : {}),
        },
        body: bodyText,
        signal: AbortSignal.timeout(5000),
      });

      if (res.status >= 200 && res.status < 300) {
        delivered += 1;
        await serviceClient
          .from('outbound_webhook_deliveries')
          .update({
            status: 'DELIVERED',
            attempt_count: attemptCount,
            last_http_status: res.status,
            last_error: null,
            delivered_at: new Date().toISOString(),
          })
          .eq('id', row.id);
      } else {
        throw new Error(`HTTP ${res.status}`);
      }
    } catch (err) {
      failed += 1;
      const isDead = attemptCount >= 5;
      const backoffSec = Math.min(3600, 30 * Math.pow(2, attemptCount - 1));
      const msg = err instanceof Error ? err.message : String(err);

      await serviceClient
        .from('outbound_webhook_deliveries')
        .update({
          status: isDead ? 'DEAD' : 'FAILED',
          attempt_count: attemptCount,
          last_error: msg,
          next_attempt_at: new Date(Date.now() + backoffSec * 1000).toISOString(),
        })
        .eq('id', row.id);

      if (isDead) {
        await serviceClient.from('compliance_alerts').insert({
          workspace_id: row.workspace_id,
          severity: 'WARNING',
          alert_type: 'WEBHOOK_FAILED',
          entity_id: String(row.id),
          message: `Outbound webhook to ${row.target_url} exhausted 5 delivery attempts: ${msg}`,
        });
      }
    }
  }

  return { attempted: list.length, delivered, failed };
}

export async function checkSlaAlertsForQueuedInvoices(
  serviceClient: SupabaseClient,
): Promise<{ checked: number; alertsCreated: number }> {
  const { data: queued } = await serviceClient
    .from('invoices')
    .select(
      'id, workspace_id, taxpayer_id, eis_unique_id, comp_invoice_id, created_at, three_day_deadline_at, sla_alert_level',
    )
    .eq('status', 'QUEUED_RETRY')
    .limit(200);

  const list = queued ?? [];
  let alertsCreated = 0;
  const nowMs = Date.now();

  for (const inv of list) {
    const deadlineMs = new Date(String(inv.three_day_deadline_at)).getTime();
    const createdMs = new Date(String(inv.created_at)).getTime();
    if (Number.isNaN(deadlineMs) || Number.isNaN(createdMs)) continue;

    const remainingHours = (deadlineMs - nowMs) / (1000 * 60 * 60);
    const elapsedHours = (nowMs - createdMs) / (1000 * 60 * 60);

    let nextLevel = 'NONE';
    let severity: 'INFO' | 'WARNING' | 'CRITICAL' = 'INFO';
    let message = '';

    if (remainingHours <= 0) {
      nextLevel = 'SLA_BREACHED';
      severity = 'CRITICAL';
      message = `BIR 3-calendar-day SLA breached for ${inv.comp_invoice_id} (${inv.eis_unique_id}).`;
    } else if (remainingHours <= 12 || elapsedHours >= 60) {
      nextLevel = 'SLA_60H';
      severity = 'CRITICAL';
      message = `Urgent: <12h left before BIR 3-day SLA deadline for ${inv.comp_invoice_id} (${inv.eis_unique_id}).`;
    } else if (elapsedHours >= 48) {
      nextLevel = 'SLA_48H';
      severity = 'WARNING';
      message = `48h elapsed in retry queue for ${inv.comp_invoice_id} (${inv.eis_unique_id}).`;
    } else if (elapsedHours >= 24) {
      nextLevel = 'SLA_24H';
      severity = 'INFO';
      message = `24h elapsed in retry queue for ${inv.comp_invoice_id} (${inv.eis_unique_id}).`;
    }

    if (nextLevel !== 'NONE' && nextLevel !== inv.sla_alert_level) {
      await serviceClient
        .from('invoices')
        .update({ sla_alert_level: nextLevel })
        .eq('id', inv.id);

      await serviceClient.from('compliance_alerts').insert({
        workspace_id: inv.workspace_id,
        taxpayer_id: inv.taxpayer_id,
        severity,
        alert_type: nextLevel,
        entity_id: String(inv.eis_unique_id),
        message,
      });
      alertsCreated += 1;
    }
  }

  return { checked: list.length, alertsCreated };
}

// Gene - Dec, 23, 2026: raise idempotent CERT_EXPIRING alerts for certs or permits expiring within 30 days
export async function checkExpiringCertificatesAndPermits(
  serviceClient: SupabaseClient,
): Promise<{ checked: number; alertsCreated: number }> {
  const cutoffIso = new Date(Date.now() + 30 * 24 * 60 * 60 * 1000).toISOString();
  const cutoffDate = cutoffIso.slice(0, 10);

  const [{ data: tps }, { data: permits }] = await Promise.all([
    serviceClient
      .from('taxpayers')
      .select('id, workspace_id, tin, key_id, cert_expires_at')
      .lte('cert_expires_at', cutoffIso)
      .limit(200),
    serviceClient
      .from('compliance_permits')
      .select('id, workspace_id, taxpayer_id, permit_type, permit_number, expires_at, status')
      .in('status', ['ACTIVE', 'EXPIRING_SOON'])
      .not('expires_at', 'is', null)
      .lte('expires_at', cutoffDate)
      .limit(200),
  ]);

  let alertsCreated = 0;

  for (const tp of tps ?? []) {
    const entityId = `CERT:${tp.id}:${String(tp.cert_expires_at).slice(0, 10)}`;
    const { count } = await serviceClient
      .from('compliance_alerts')
      .select('id', { count: 'exact', head: true })
      .eq('workspace_id', tp.workspace_id)
      .eq('alert_type', 'CERT_EXPIRING')
      .eq('entity_id', entityId)
      .eq('is_resolved', false);
    if ((count ?? 0) === 0) {
      await serviceClient.from('compliance_alerts').insert({
        workspace_id: tp.workspace_id,
        taxpayer_id: tp.id,
        severity: 'WARNING',
        alert_type: 'CERT_EXPIRING',
        entity_id: entityId,
        message: `Taxpayer ${tp.tin} certificate/key (${tp.key_id}) expires on ${String(tp.cert_expires_at).slice(0, 10)}.`,
      });
      alertsCreated += 1;
    }
  }

  for (const p of permits ?? []) {
    const entityId = `PERMIT:${p.id}:${String(p.expires_at).slice(0, 10)}`;
    const { count } = await serviceClient
      .from('compliance_alerts')
      .select('id', { count: 'exact', head: true })
      .eq('workspace_id', p.workspace_id)
      .eq('alert_type', 'CERT_EXPIRING')
      .eq('entity_id', entityId)
      .eq('is_resolved', false);
    if ((count ?? 0) === 0) {
      await serviceClient.from('compliance_alerts').insert({
        workspace_id: p.workspace_id,
        taxpayer_id: p.taxpayer_id,
        severity: 'WARNING',
        alert_type: 'CERT_EXPIRING',
        entity_id: entityId,
        message: `${p.permit_type} ${p.permit_number} expires on ${String(p.expires_at).slice(0, 10)}.`,
      });
      alertsCreated += 1;
    }
  }

  return {
    checked: (tps?.length ?? 0) + (permits?.length ?? 0),
    alertsCreated,
  };
}

export async function runWorkspaceReconciliation(
  serviceClient: SupabaseClient,
  params: {
    workspaceId: string;
    taxpayerId?: string | null;
    periodLabel?: string | null;
    actorId?: string | null;
    erpControlRaw?: string | null;
    erpControlRows?: ErpControlInvoiceRow[] | null;
  },
): Promise<Record<string, unknown>> {
  const periodLabel =
    params.periodLabel?.trim() ||
    new Date().toISOString().slice(0, 7).replace('-', '');

  let resolvedErpRows: ErpControlInvoiceRow[] | null =
    params.erpControlRows ?? null;
  if (
    (!resolvedErpRows || resolvedErpRows.length === 0) &&
    params.erpControlRaw &&
    params.erpControlRaw.trim().length > 0
  ) {
    resolvedErpRows = parseErpControlRegister(params.erpControlRaw);
  }

  /*
  let invQuery = serviceClient
    .from('invoices')
    .select(
      // Gene - Dec, 23, 2026: select issue_dtm so reconciliation can filter by explicit periodLabel
      'id, status, direction, doc_type, source_system, net_sales, issue_dtm, three_day_deadline_at',
    )
    .eq('workspace_id', params.workspaceId);
  if (params.taxpayerId) {
    invQuery = invQuery.eq('taxpayer_id', params.taxpayerId);
  }

  let dlqQuery = serviceClient
    .from('dead_letter_queue')
    .select('id', { count: 'exact', head: true })
    .eq('workspace_id', params.workspaceId)
    .eq('status', 'OPEN');
  if (params.taxpayerId) {
    dlqQuery = dlqQuery.eq('taxpayer_id', params.taxpayerId);
  }

  let casQuery = serviceClient
    .from('cas_journal_entries')
    .select('book_type, total_debit')
    .eq('workspace_id', params.workspaceId)
    .eq('book_type', 'SJ');
  if (params.taxpayerId) {
    casQuery = casQuery.eq('taxpayer_id', params.taxpayerId);
  }

  const [{ data: invs }, { count: dlqOpenCount }, { data: casRows }] =
    await Promise.all([invQuery, dlqQuery, casQuery]);
  */
  // Gene - Dec, 25, 2026: paginate invoices and CAS rows so reconciliation stays exact past 1000 rows
  // Gene - Dec, 30, 2026: load payload, external_ref_id, and SJ/PJ/GJ CAS entries for 3-way matching
  let dlqQuery = serviceClient
    .from('dead_letter_queue')
    .select('id', { count: 'exact', head: true })
    .eq('workspace_id', params.workspaceId)
    .eq('status', 'OPEN');
  if (params.taxpayerId) {
    dlqQuery = dlqQuery.eq('taxpayer_id', params.taxpayerId);
  }

  const [{ data: invs }, { count: dlqOpenCount }, { data: casRows }] =
    await Promise.all([
      fetchAllPaginated((from, to) => {
        let q = serviceClient
          .from('invoices')
          // .select(
          //   'id, status, direction, doc_type, source_system, net_sales, issue_dtm, three_day_deadline_at',
          // )
          .select(
            'id, status, direction, doc_type, source_system, external_ref_id, net_sales, total_amount_due, issue_dtm, three_day_deadline_at, payload',
          )
          .eq('workspace_id', params.workspaceId);
        if (params.taxpayerId) {
          q = q.eq('taxpayer_id', params.taxpayerId);
        }
        return q.order('created_at', { ascending: false }).range(from, to);
      }),
      dlqQuery,
      fetchAllPaginated((from, to) => {
        let q = serviceClient
          .from('cas_journal_entries')
          // .select('book_type, total_debit')
          // .eq('workspace_id', params.workspaceId)
          // .eq('book_type', 'SJ');
          .select('book_type, entry_date, reference_no, eis_unique_id, counterparty_name, counterparty_tin, particulars, total_debit, total_credit')
          .eq('workspace_id', params.workspaceId)
          .in('book_type', ['SJ', 'PJ', 'GJ']);
        if (params.taxpayerId) {
          q = q.eq('taxpayer_id', params.taxpayerId);
        }
        return q.order('created_at', { ascending: false }).range(from, to);
      }),
    ]);

  // const invoices = invs ?? [];
  // Gene - Dec, 23, 2026: filter reconciliation by periodLabel when explicitly passed and net Credit Memos
  const filterPeriod = params.periodLabel?.trim() ?? '';
  const invoices = (invs ?? []).filter((i) => {
    if (!filterPeriod || !/^\d{6}$/.test(filterPeriod)) return true;
    return String(i.issue_dtm ?? '').slice(0, 7).replace('-', '') === filterPeriod;
  });
  const transmitted = invoices.filter((i) => i.status === 'TRANSMITTED');
  const queued = invoices.filter((i) => i.status === 'QUEUED_RETRY');
  const rejected = invoices.filter((i) => i.status === 'REJECTED');
  const slaAtRisk = queued.filter((i) => {
    const ms = new Date(String(i.three_day_deadline_at)).getTime();
    return !Number.isNaN(ms) && ms - Date.now() <= 24 * 60 * 60 * 1000;
  }).length;

  let erpNetCents = 0;
  let birNetCents = 0;
  let eisTotalDueCents = 0;
  for (const inv of invoices) {
    // if (inv.direction !== 'SALES' || inv.doc_type === '03') continue;
    // const cents = toCents(Number(inv.net_sales ?? 0));
    // erpNetCents += cents;
    // if (inv.status === 'TRANSMITTED') {
    //   birNetCents += cents;
    // }
    eisTotalDueCents += toCentavos(Number(inv.total_amount_due ?? 0));
    if (inv.direction !== 'SALES' || inv.status === 'REJECTED') continue;
    const sign = inv.doc_type === '03' ? -1 : 1;
    const cents = sign * toCents(Number(inv.net_sales ?? 0));
    erpNetCents += cents;
    if (inv.status === 'TRANSMITTED') {
      birNetCents += cents;
    }
  }

  /*
  const casSalesTotalCents = (casRows ?? []).reduce(
    (acc, r) => acc + toCents(Number(r.total_debit ?? 0)),
    0,
  );
  const varianceCents = Math.abs(erpNetCents - birNetCents);
  const status =
    varianceCents === 0 && (dlqOpenCount ?? 0) === 0 && queued.length === 0
      ? 'MATCHED'
      : 'VARIANCE_DETECTED';

  const summary = {
    untransmittedCount: queued.length + rejected.length,
    casSalesJournalEntries: (casRows ?? []).length,
    bySourceCount: invoices.reduce((acc, inv) => {
      const k = String(inv.source_system ?? 'IES_UI');
      acc[k] = (acc[k] ?? 0) + 1;
      return acc;
    }, {} as Record<string, number>),
  };

  const { data: saved, error } = await serviceClient
    .from('reconciliation_runs')
    .insert({
      workspace_id: params.workspaceId,
      taxpayer_id: params.taxpayerId ?? null,
      period_label: periodLabel,
      erp_count: invoices.length,
      middleware_count: invoices.length,
      bir_transmitted_count: transmitted.length,
      queued_count: queued.length,
      rejected_count: rejected.length,
      dlq_open_count: dlqOpenCount ?? 0,
      sla_at_risk_count: slaAtRisk,
      erp_net_sales: fromCents(erpNetCents),
      bir_net_sales: fromCents(birNetCents),
      cas_sales_total: fromCents(casSalesTotalCents),
      variance_amt: fromCents(varianceCents),
      status,
      summary,
      created_by: params.actorId ?? null,
    })
    .select('*')
    .single();
  */
  // Gene - Dec, 30, 2026: run 3-way reconciliation across EIS, CAS, and optional ERP control register
  const casSalesRows = (casRows ?? []).filter((r) => r.book_type === 'SJ');
  const casSalesTotalCents = casSalesRows.reduce(
    (acc, r) => acc + toCents(Number(r.total_debit ?? 0)),
    0,
  );

  const casDrafts: CasJournalEntryDraft[] = (casRows ?? []).map((r) => ({
    bookType: String(r.book_type) as CasJournalEntryDraft['bookType'],
    entryDate: String(r.entry_date ?? ''),
    referenceNo: String(r.reference_no ?? ''),
    eisUniqueId: String(r.eis_unique_id ?? ''),
    counterpartyName: String(r.counterparty_name ?? ''),
    counterpartyTin: r.counterparty_tin != null ? String(r.counterparty_tin) : null,
    particulars: String(r.particulars ?? ''),
    lines: [],
    totalDebit: Number(r.total_debit ?? 0),
    totalCredit: Number(r.total_credit ?? 0),
  }));

  const exceptions = matchThreeWayExceptions({
    eisInvoices: invoices.map((i) => ({
      id: String(i.id),
      status: String(i.status),
      external_ref_id: i.external_ref_id != null ? String(i.external_ref_id) : null,
      payload: i.payload as BirEisPayloadV201,
    })),
    casEntries: casDrafts,
    erpControlRows: resolvedErpRows,
  });

  const erpControlCount = resolvedErpRows?.length ?? 0;
  const erpControlTotalDueCents = (resolvedErpRows ?? []).reduce(
    (acc, r) => acc + toCentavos(r.totalAmountDue),
    0,
  );
  const erpControlTotalDue = fromCentavos(erpControlTotalDueCents);
  const varianceCents =
    resolvedErpRows && resolvedErpRows.length > 0
      ? Math.abs(eisTotalDueCents - erpControlTotalDueCents)
      : Math.abs(erpNetCents - birNetCents);

  const openDlq = dlqOpenCount ?? 0;
  const discrepancyCount =
    exceptions.length + openDlq + (exceptions.length === 0 && varianceCents > 0 ? 1 : 0);
  const status =
    discrepancyCount === 0 && exceptions.length === 0
      ? 'MATCHED'
      : 'DISCREPANCY';

  const summary = {
    untransmittedCount: queued.length + rejected.length,
    casSalesJournalEntries: casSalesRows.length,
    erpControlCount,
    erpControlTotalDue,
    discrepancyCount,
    exceptionCount: exceptions.length,
    bySourceCount: invoices.reduce((acc, inv) => {
      const k = String(inv.source_system ?? 'IES_UI');
      acc[k] = (acc[k] ?? 0) + 1;
      return acc;
    }, {} as Record<string, number>),
  };

  const { data: saved, error } = await serviceClient
    .from('reconciliation_runs')
    .insert({
      workspace_id: params.workspaceId,
      taxpayer_id: params.taxpayerId ?? null,
      period_label: periodLabel,
      erp_count: invoices.length,
      middleware_count: invoices.length,
      bir_transmitted_count: transmitted.length,
      queued_count: queued.length,
      rejected_count: rejected.length,
      dlq_open_count: openDlq,
      sla_at_risk_count: slaAtRisk,
      erp_net_sales: fromCents(erpNetCents),
      bir_net_sales: fromCents(birNetCents),
      cas_sales_total: fromCents(casSalesTotalCents),
      variance_amt: fromCentavos(varianceCents),
      erp_control_count: erpControlCount,
      erp_control_total_due: erpControlTotalDue,
      exceptions,
      status,
      summary,
      created_by: params.actorId ?? null,
    })
    .select('*')
    .single();

  if (error || !saved) {
    throw new Error(`Failed to persist reconciliation run: ${error?.message}`);
  }

  return serializeReconciliationRun(saved as Record<string, unknown>);
}

export function serializeReconciliationRun(
  row: Record<string, unknown>,
): Record<string, unknown> {
  /*
  return {
    id: row['id'],
    workspaceId: row['workspace_id'],
    taxpayerId: row['taxpayer_id'],
    periodLabel: row['period_label'],
    erpCount: Number(row['erp_count'] ?? 0),
    middlewareCount: Number(row['middleware_count'] ?? 0),
    birTransmittedCount: Number(row['bir_transmitted_count'] ?? 0),
    queuedCount: Number(row['queued_count'] ?? 0),
    rejectedCount: Number(row['rejected_count'] ?? 0),
    dlqOpenCount: Number(row['dlq_open_count'] ?? 0),
    slaAtRiskCount: Number(row['sla_at_risk_count'] ?? 0),
    erpNetSales: Number(row['erp_net_sales'] ?? 0),
    birNetSales: Number(row['bir_net_sales'] ?? 0),
    casSalesTotal: Number(row['cas_sales_total'] ?? 0),
    varianceAmt: Number(row['variance_amt'] ?? 0),
    status: row['status'],
    summary: row['summary'] ?? {},
    createdAt: row['created_at'],
  };
  */
  // Gene - Dec, 30, 2026: include ERP control totals and 3-way exception rows
  const rawExceptions = Array.isArray(row['exceptions']) ? row['exceptions'] : [];
  const summary = (row['summary'] as Record<string, unknown> | undefined) ?? {};
  return {
    id: row['id'],
    workspaceId: row['workspace_id'],
    taxpayerId: row['taxpayer_id'],
    periodLabel: row['period_label'],
    erpCount: Number(row['erp_count'] ?? 0),
    middlewareCount: Number(row['middleware_count'] ?? 0),
    birTransmittedCount: Number(row['bir_transmitted_count'] ?? 0),
    queuedCount: Number(row['queued_count'] ?? 0),
    rejectedCount: Number(row['rejected_count'] ?? 0),
    dlqOpenCount: Number(row['dlq_open_count'] ?? 0),
    slaAtRiskCount: Number(row['sla_at_risk_count'] ?? 0),
    erpNetSales: Number(row['erp_net_sales'] ?? 0),
    birNetSales: Number(row['bir_net_sales'] ?? 0),
    casSalesTotal: Number(row['cas_sales_total'] ?? 0),
    varianceAmt: Number(row['variance_amt'] ?? 0),
    erpControlCount: Number(row['erp_control_count'] ?? 0),
    erpControlTotalDue: Number(row['erp_control_total_due'] ?? 0),
    discrepancyCount: Number(summary['discrepancyCount'] ?? rawExceptions.length),
    exceptions: rawExceptions,
    status: row['status'],
    summary,
    createdAt: row['created_at'],
  };
}

export async function seedWorkspaceMiddlewareDefaults(
  serviceClient: SupabaseClient,
  params: {
    workspaceId: string;
    taxpayerId: string;
    actorId: string | null;
  },
): Promise<void> {
  // 1. Seed PFRS Chart of Accounts
  await serviceClient.from('chart_of_accounts').upsert(
    pfrsChartOfAccounts.map((a) => ({
      workspace_id: params.workspaceId,
      code: a.code,
      name: a.name,
      category: a.category,
      normal_balance: a.normalBalance,
      is_system: true,
      is_active: true,
    })),
    { onConflict: 'workspace_id,code', ignoreDuplicates: true },
  );

  // 2. Seed ERP Tax Code Mappings (Big + Small ERPs)
  const taxMappings = [
    { connector: 'sap_b1', external_tax_code: 'OVAT', bir_tax_classification: 'VATABLE', default_atc_code: 'WC160', description: 'SAP B1 Output VAT 12%' },
    { connector: 'sap_b1', external_tax_code: 'OVAT-E', bir_tax_classification: 'VAT_EXEMPT', default_atc_code: null, description: 'SAP B1 Exempt Sales' },
    { connector: 'sap_b1', external_tax_code: 'OVAT-Z', bir_tax_classification: 'ZERO_RATED', default_atc_code: null, description: 'SAP B1 Zero-Rated Export' },
    { connector: 'netsuite', external_tax_code: 'VAT_PH:S-PH', bir_tax_classification: 'VATABLE', default_atc_code: 'WC160', description: 'NetSuite PH Standard VAT' },
    { connector: 'netsuite', external_tax_code: 'VAT_PH:E-PH', bir_tax_classification: 'VAT_EXEMPT', default_atc_code: null, description: 'NetSuite PH Exempt' },
    { connector: 'netsuite', external_tax_code: 'VAT_PH:Z-PH', bir_tax_classification: 'ZERO_RATED', default_atc_code: null, description: 'NetSuite PH Zero-Rated' },
    { connector: 'dynamics365', external_tax_code: 'VAT12', bir_tax_classification: 'VATABLE', default_atc_code: 'WC158', description: 'Dynamics 365 BC PH 12% VAT' },
    { connector: 'zoho_books', external_tax_code: 'VAT 12%', bir_tax_classification: 'VATABLE', default_atc_code: 'WC160', description: 'Zoho Books PH 12% VAT' },
    { connector: 'qne', external_tax_code: 'SR', bir_tax_classification: 'VATABLE', default_atc_code: 'WC160', description: 'QNE Standard-Rated 12% VAT' },
    { connector: 'qne', external_tax_code: 'ES', bir_tax_classification: 'VAT_EXEMPT', default_atc_code: null, description: 'QNE Exempt Supply' },
    { connector: 'qne', external_tax_code: 'ZR', bir_tax_classification: 'ZERO_RATED', default_atc_code: null, description: 'QNE Zero-Rated Supply' },
    { connector: 'xero', external_tax_code: 'OUTPUT', bir_tax_classification: 'VATABLE', default_atc_code: 'WC160', description: 'Xero PH Standard Output VAT' },
    { connector: 'quickbooks', external_tax_code: 'VAT12', bir_tax_classification: 'VATABLE', default_atc_code: 'WC160', description: 'QuickBooks PH VAT 12%' },
    { connector: 'odoo', external_tax_code: 'VAT_12', bir_tax_classification: 'VATABLE', default_atc_code: 'WC160', description: 'Odoo l10n_ph 12% VAT' },
  ];
  await serviceClient.from('tax_code_mappings').upsert(
    taxMappings.map((m) => ({
      workspace_id: params.workspaceId,
      ...m,
      is_active: true,
    })),
    { onConflict: 'workspace_id,connector,external_tax_code', ignoreDuplicates: true },
  );

  // 3. Seed Counterparty Master Directory
  const { count: cpCount } = await serviceClient
    .from('counterparties')
    .select('id', { count: 'exact', head: true })
    .eq('workspace_id', params.workspaceId);

  if ((cpCount ?? 0) === 0) {
    await serviceClient.from('counterparties').insert([
      {
        workspace_id: params.workspaceId,
        kind: 'BUYER',
        tin: '008445566',
        branch_cd: '0000',
        registered_name: 'Bayanihan Retail Holdings Corp.',
        business_name: 'Bayanihan Retail',
        default_atc_code: 'WC160',
        address: { Street: 'Ortigas Center, Emerald Ave', Barangay: 'San Antonio', City: 'Pasig City', Province: 'Metro Manila', ZipCode: '1605' },
        external_ids: { sap_b1: 'C10001', netsuite: 'NS-CUST-881' },
      },
      {
        workspace_id: params.workspaceId,
        kind: 'BUYER',
        tin: '007778899',
        branch_cd: '0000',
        registered_name: 'Pacific Rim Logistics Pte Ltd (PEZA Zero-Rated)',
        business_name: 'Pacific Rim Logistics',
        address: { Street: 'Laguna Technopark', Barangay: 'Loma', City: 'Binan', Province: 'Laguna', ZipCode: '4024' },
        external_ids: { xero: 'xero-contact-9001' },
      },
      {
        workspace_id: params.workspaceId,
        kind: 'SUPPLIER',
        tin: '006554433',
        branch_cd: '0000',
        registered_name: 'Rizal Cloud Infrastructure Inc.',
        business_name: 'Rizal Cloud PH',
        default_atc_code: 'WC160',
        address: { Street: 'Rockwell Business Center', Barangay: 'Ugong', City: 'Pasig City', Province: 'Metro Manila', ZipCode: '1604' },
        external_ids: { quickbooks: 'qbo-vend-442' },
      },
      {
        workspace_id: params.workspaceId,
        kind: 'BUYER',
        tin: '005332211',
        branch_cd: '0000',
        registered_name: 'Cebu Harbor Trading Corp.',
        business_name: 'Cebu Harbor',
        default_atc_code: 'WC160',
        address: { Street: 'SRP Coastal Road', Barangay: 'Mambaling', City: 'Cebu City', Province: 'Cebu', ZipCode: '6000' },
        external_ids: { odoo: 'partner_7021' },
      },
      {
        workspace_id: params.workspaceId,
        kind: 'BOTH',
        tin: '004223344',
        branch_cd: '0001',
        registered_name: 'Manila Metro Distributors Corp.',
        business_name: 'Metro Distributors',
        default_atc_code: 'WC158',
        address: { Street: '188 Shaw Blvd', Barangay: 'Highway Hills', City: 'Mandaluyong City', Province: 'Metro Manila', ZipCode: '1550' },
        external_ids: { sap_b1: 'C20450', qne: 'DB-0092' },
      },
    ]);
  }

  // 4. Seed Big + Small ERP Connections
  const { count: connCount } = await serviceClient
    .from('erp_connections')
    .select('id', { count: 'exact', head: true })
    .eq('workspace_id', params.workspaceId);

  if ((connCount ?? 0) === 0) {
    await serviceClient.from('erp_connections').insert([
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        connector: 'sap_b1',
        tier: 'enterprise',
        display_name: 'SAP Business One / S/4HANA',
        auth_mode: 'hmac_webhook',
        status: 'ACTIVE',
        config: { integrationMode: 'Service Layer Webhook / IDoc' },
        auto_transmit: true,
        require_hmac: false,
        created_by: params.actorId,
      },
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        connector: 'netsuite',
        tier: 'enterprise',
        display_name: 'Oracle NetSuite (SuiteTalk)',
        auth_mode: 'hmac_webhook',
        status: 'ACTIVE',
        config: { integrationMode: 'RESTlet + SuiteTalk JSON' },
        auto_transmit: true,
        require_hmac: false,
        created_by: params.actorId,
      },
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        connector: 'dynamics365',
        tier: 'enterprise',
        display_name: 'Microsoft Dynamics 365 BC',
        auth_mode: 'api_key',
        status: 'ACTIVE',
        config: { integrationMode: 'Business Central API v2.0' },
        auto_transmit: true,
        require_hmac: false,
        created_by: params.actorId,
      },
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        connector: 'xero',
        tier: 'sme',
        display_name: 'Xero Accounting',
        auth_mode: 'hmac_webhook',
        status: 'ACTIVE',
        config: { integrationMode: 'Xero Webhooks + ACCREC/ACCPAY' },
        auto_transmit: true,
        require_hmac: false,
        created_by: params.actorId,
      },
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        connector: 'quickbooks',
        tier: 'sme',
        display_name: 'QuickBooks Online (QBO)',
        auth_mode: 'hmac_webhook',
        status: 'ACTIVE',
        config: { integrationMode: 'Intuit Webhooks + TaxCodeRef' },
        auto_transmit: true,
        require_hmac: false,
        created_by: params.actorId,
      },
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        connector: 'odoo',
        tier: 'sme',
        display_name: 'Odoo ERP (l10n_ph)',
        auth_mode: 'api_key',
        status: 'ACTIVE',
        config: { integrationMode: 'account.move Webhook' },
        auto_transmit: true,
        require_hmac: false,
        created_by: params.actorId,
      },
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        connector: 'zoho_books',
        tier: 'sme',
        display_name: 'Zoho Books',
        auth_mode: 'api_key',
        status: 'ACTIVE',
        config: { integrationMode: 'Zoho Books Workflow Webhook' },
        auto_transmit: true,
        require_hmac: false,
        created_by: params.actorId,
      },
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        connector: 'qne',
        tier: 'local_ph',
        display_name: 'QNE Optimum / N3 AI Accounting',
        auth_mode: 'api_key',
        status: 'ACTIVE',
        config: { integrationMode: 'PH BIR-CAS Bridge' },
        auto_transmit: true,
        require_hmac: false,
        created_by: params.actorId,
      },
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        connector: 'generic_pos',
        tier: 'desktop',
        display_name: 'Desktop Accounting / POS Bridge',
        auth_mode: 'desktop_agent',
        status: 'ACTIVE',
        config: { integrationMode: 'tools/eis_sync_agent (QB Desktop, Tally, Sage, Yahshua)' },
        auto_transmit: true,
        require_hmac: false,
        created_by: params.actorId,
      },
    ]);
  }

  // 5. Seed Compliance Permits (PTI, EIS Cert, PTT, CAS AC, RMC 110-2026 ESP)
  const { count: permitCount } = await serviceClient
    .from('compliance_permits')
    .select('id', { count: 'exact', head: true })
    .eq('workspace_id', params.workspaceId);

  if ((permitCount ?? 0) === 0) {
    await serviceClient.from('compliance_permits').insert([
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        permit_type: 'PTI',
        permit_number: 'PTI-RDO044-2026-0112',
        rdo_code: '044',
        status: 'ACTIVE',
        issued_at: '2026-09-25',
        expires_at: '2027-03-25',
        officer_name: 'Compliance Officer (PH)',
        officer_email: 'compliance@example.ph',
        notes: 'RMC 98-2026 Permit to Issue Electronic Invoice; EIS cert due within 6 months.',
      },
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        permit_type: 'EIS_CERT',
        permit_number: 'EISC2026',
        rdo_code: '044',
        status: 'ACTIVE',
        issued_at: '2026-10-15',
        expires_at: '2027-10-15',
        notes: 'BIR eis-cert.bir.gov.ph sandbox JWS + AES-256 validation passed.',
      },
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        permit_type: 'PTT',
        permit_number: 'PTT-RDO044-2026-0881',
        rdo_code: '044',
        status: 'ACTIVE',
        issued_at: '2026-11-01',
        expires_at: '2027-11-01',
        notes: '3-calendar-day live sales data transmission permit.',
      },
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        permit_type: 'CAS_AC',
        permit_number: 'AC-044-2026-00419',
        rdo_code: '044',
        status: 'ACTIVE',
        issued_at: '2026-10-01',
        notes: 'BIR CAS Acknowledgment Certificate for 6 Mandatory Books + Annex B.',
      },
      {
        workspace_id: params.workspaceId,
        taxpayer_id: params.taxpayerId,
        permit_type: 'ESP_ACCREDITATION',
        permit_number: 'ESP-RMC110-PENDING-DEMO',
        rdo_code: '044',
        status: 'PENDING',
        officer_name: 'Data Protection Officer (PH)',
        officer_email: 'dpo@example.ph',
        notes: 'RMC 110-2026 ESP middleware accreditation checklist & VAPT evidence tracking.',
      },
    ]);
  }

  // Gene - Dec, 30, 2026: seed default 5-SKU product catalog for new workspaces
  const { count: catalogCount } = await serviceClient
    .from('product_catalog')
    .select('id', { count: 'exact', head: true })
    .eq('workspace_id', params.workspaceId);

  if ((catalogCount ?? 0) === 0) {
    await serviceClient.from('product_catalog').insert([
      {
        workspace_id: params.workspaceId,
        item_code: 'SKU-RETAIL-01',
        item_name: 'Enterprise POS Terminal Bundle',
        unit: 'UNIT',
        unit_price: 28000.0,
        currency_code: 'PHP',
        price_includes_vat: false,
        tax_classification: 'VATABLE',
        default_atc_code: 'WC158',
        category: 'GOODS',
        is_active: true,
      },
      {
        workspace_id: params.workspaceId,
        item_code: 'SKU-SAAS-01',
        item_name: 'Cloud ERP Annual Subscription',
        unit: 'SEAT',
        unit_price: 15000.0,
        currency_code: 'PHP',
        price_includes_vat: false,
        tax_classification: 'VATABLE',
        default_atc_code: 'WC160',
        category: 'SERVICES',
        is_active: true,
      },
      {
        workspace_id: params.workspaceId,
        item_code: 'SKU-PROF-01',
        item_name: 'BIR CAS Implementation & Advisory',
        unit: 'LOT',
        unit_price: 45000.0,
        currency_code: 'PHP',
        price_includes_vat: false,
        tax_classification: 'VATABLE',
        default_atc_code: 'WC010',
        category: 'SERVICES',
        is_active: true,
      },
      {
        workspace_id: params.workspaceId,
        item_code: 'SKU-MEAL-SC',
        item_name: 'Restaurant Set Meal (VAT-Inclusive)',
        unit: 'ORDER',
        unit_price: 560.0,
        currency_code: 'PHP',
        price_includes_vat: true,
        tax_classification: 'VATABLE',
        default_atc_code: null,
        category: 'GOODS',
        is_active: true,
      },
      {
        workspace_id: params.workspaceId,
        item_code: 'SKU-EXP-USD',
        item_name: 'Offshore BPO Software Engineering',
        unit: 'HR',
        unit_price: 85.0,
        currency_code: 'USD',
        price_includes_vat: false,
        tax_classification: 'ZERO_RATED',
        default_atc_code: null,
        category: 'SERVICES',
        is_active: true,
      },
    ]);
  }
}
