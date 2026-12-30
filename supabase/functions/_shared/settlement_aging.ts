// Gene - Dec, 30, 2026: invoice settlements (CRJ/CDJ), PAS 21 FX gain/loss, manual GJ validation, and AR/AP aging
import type { SupabaseClient } from '@supabase/supabase-js';
import { type BirEisPayloadV201 } from './bir_tax.ts';
import {
  type CasJournalEntryDraft,
  type ChartOfAccountItem,
  type JournalLineDraft,
  mergeCoaList,
} from './cas_books.ts';
import { fromCentavos, roundHalfAwayFromZero, toCentavos } from './centavo_math.ts';

const VALID_PAYMENT_METHODS = new Set([
  'CASH',
  'BANK_TRANSFER',
  'CHECK',
  'EWALLET',
]);
const ISO_DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

export interface InvoiceBalanceRow {
  id: string;
  taxpayer_id: string;
  branch_cd?: string;
  direction: string;
  status: string;
  is_paid?: boolean;
  amount_paid?: number;
  payment_status?: string;
  due_date?: string | null;
  payload: BirEisPayloadV201;
}

export interface SettlementDraft {
  taxpayerId: string;
  invoiceId: string;
  eisUniqueId: string;
  compInvoiceId: string;
  direction: string;
  settlementDate: string;
  amountSettledPhp: number;
  cwt2307Amt: number;
  settlementCurrency: string;
  settlementFxRate: number;
  realizedFxVariancePhp: number;
  paymentMethod: string;
  referenceNo: string;
}

export interface ManualJournalLineInput {
  accountCode: string;
  debit?: number;
  credit?: number;
}

function parseStrictIsoDate(raw: string, fieldName: string): Date {
  const trimmed = raw.trim();
  if (!ISO_DATE_RE.test(trimmed)) {
    throw new Error(`${fieldName} must follow YYYY-MM-DD format.`);
  }
  const [yStr, mStr, dStr] = trimmed.split('-');
  const year = Number(yStr);
  const month = Number(mStr);
  const day = Number(dStr);
  if (month < 1 || month > 12) {
    throw new Error(`${fieldName} has invalid month: ${trimmed}`);
  }
  const parsed = new Date(Date.UTC(year, month - 1, day));
  if (
    parsed.getUTCFullYear() !== year ||
    parsed.getUTCMonth() + 1 !== month ||
    parsed.getUTCDate() !== day
  ) {
    throw new Error(`${fieldName} is not a valid calendar date: ${trimmed}`);
  }
  return parsed;
}

function sanitizeCsvCell(value: string): string {
  const clean = value.replaceAll('"', '').replace(/[\r\n]+/g, ' ').trim();
  if (/^[=+\-@\t]/.test(clean)) {
    return `'${clean}`;
  }
  return clean;
}

function memoDeltaCents(
  invoice: InvoiceBalanceRow,
  allInvoices: InvoiceBalanceRow[],
): number {
  let delta = 0;
  const eisId = invoice.payload.EisUniqueId;
  for (const memo of allInvoices) {
    if (memo.status === 'REJECTED') continue;
    if (memo.payload.RefEisUniqueId !== eisId) continue;
    const amtCents = toCentavos(Number(memo.payload.Summary?.TotalAmountDue ?? 0));
    if (memo.payload.DocType === '03') {
      delta -= amtCents;
    } else if (memo.payload.DocType === '04') {
      delta += amtCents;
    }
  }
  return delta;
}

export function computeOpenBalanceCents(
  invoice: InvoiceBalanceRow,
  allInvoices: InvoiceBalanceRow[],
): number {
  if (
    invoice.status === 'REJECTED' ||
    invoice.payload.DocType === '03' ||
    invoice.payload.DocType === '04'
  ) {
    return 0;
  }
  const baseCents = toCentavos(Number(invoice.payload.Summary?.TotalAmountDue ?? 0));
  const adjustedDueCents = Math.max(0, baseCents + memoDeltaCents(invoice, allInvoices));
  const paidRaw =
    invoice.amount_paid != null
      ? Number(invoice.amount_paid)
      : invoice.is_paid
      ? Number(invoice.payload.Summary?.TotalAmountDue ?? 0)
      : 0;
  const paidCents = toCentavos(paidRaw);
  return Math.max(0, adjustedDueCents - paidCents);
}

export function buildSettlementAndJournal(params: {
  invoice: InvoiceBalanceRow;
  allInvoices: InvoiceBalanceRow[];
  settlementDate: string;
  amountSettledPhp: number;
  cwt2307Amt?: number;
  settlementCurrency?: string;
  settlementFxRate?: number;
  arClearedPhp?: number | null;
  paymentMethod?: string;
  referenceNo?: string;
  customAccounts?: ChartOfAccountItem[] | null;
}): {
  settlement: SettlementDraft;
  journalEntry: CasJournalEntryDraft;
  updatedInvoice: { amountPaid: number; paymentStatus: 'PARTIAL' | 'PAID'; isPaid: boolean };
} {
  const { invoice, allInvoices } = params;
  if (invoice.status === 'REJECTED') {
    throw new Error('Cannot settle a REJECTED invoice.');
  }
  if (invoice.payload.DocType === '03' || invoice.payload.DocType === '04') {
    throw new Error('Cannot settle a Credit or Debit Memo directly.');
  }
  parseStrictIsoDate(params.settlementDate, 'settlementDate');

  const amountSettledPhp = Number(params.amountSettledPhp);
  const cwt2307Amt = Number(params.cwt2307Amt ?? 0);
  const settlementFxRate = Number(params.settlementFxRate ?? 1.0);
  if (!Number.isFinite(amountSettledPhp) || amountSettledPhp < 0) {
    throw new Error('amountSettledPhp must be non-negative.');
  }
  if (!Number.isFinite(cwt2307Amt) || cwt2307Amt < 0) {
    throw new Error('cwt2307Amt must be non-negative.');
  }
  if (!Number.isFinite(settlementFxRate) || settlementFxRate <= 0) {
    throw new Error('settlementFxRate must be greater than zero.');
  }

  const normMethod = (params.paymentMethod ?? 'BANK_TRANSFER').trim().toUpperCase();
  if (!VALID_PAYMENT_METHODS.has(normMethod)) {
    throw new Error(`Unsupported paymentMethod: ${params.paymentMethod}`);
  }

  const cashPhpCents = toCentavos(amountSettledPhp);
  const cwtCents = toCentavos(cwt2307Amt);
  if (invoice.direction === 'PURCHASE' && cwtCents > 0) {
    throw new Error('cwt2307Amt is only supported for SALES collections.');
  }

  const openCents = computeOpenBalanceCents(invoice, allInvoices);
  if (openCents <= 0) {
    throw new Error(`Invoice ${invoice.id} has no remaining open balance.`);
  }

  const invCur = (invoice.payload.CurCd ?? 'PHP').trim().toUpperCase();
  const invFx = Number(invoice.payload.FxRate ?? 1.0);
  const normCurrency = (params.settlementCurrency ?? 'PHP').trim().toUpperCase();
  const isForeign =
    invCur !== 'PHP' && invFx > 0 && Math.abs(settlementFxRate - invFx) > 1e-9;

  let arOrApClearedCents: number;
  if (params.arClearedPhp != null) {
    arOrApClearedCents = toCentavos(Number(params.arClearedPhp));
  } else if (
    isForeign ||
    (invCur !== 'PHP' && normCurrency === invCur && settlementFxRate > 0)
  ) {
    const rawCleared =
      roundHalfAwayFromZero((cashPhpCents / settlementFxRate) * invFx) + cwtCents;
    arOrApClearedCents =
      rawCleared > openCents && rawCleared - openCents <= 2
        ? openCents
        : rawCleared;
  } else {
    arOrApClearedCents = cashPhpCents + cwtCents;
  }

  if (arOrApClearedCents <= 0) {
    throw new Error('Settlement amount must be greater than zero.');
  }
  if (arOrApClearedCents > openCents) {
    throw new Error(
      `Settlement (${fromCentavos(arOrApClearedCents).toFixed(2)}) exceeds open balance (${fromCentavos(openCents).toFixed(2)}).`,
    );
  }

  const coaMap = new Map(
    mergeCoaList(params.customAccounts).map((a) => [a.code, a]),
  );
  const line = (code: string, drCents: number, crCents: number): JournalLineDraft => ({
    accountCode: code,
    accountName: coaMap.get(code)?.name ?? `Account ${code}`,
    debit: fromCentavos(drCents),
    credit: fromCentavos(crCents),
  });

  const lines: JournalLineDraft[] = [];
  let fxVarianceCents: number;
  let bookType: 'CRJ' | 'CDJ';
  let counterpartyName: string;
  let counterpartyTin: string | null;
  let defaultRef: string;

  if (invoice.direction === 'SALES') {
    bookType = 'CRJ';
    counterpartyName = invoice.payload.Buyer.RegNm;
    counterpartyTin = invoice.payload.Buyer.TIN;
    defaultRef = `OR-${invoice.payload.CompInvoiceId}`;
    fxVarianceCents = cashPhpCents + cwtCents - arOrApClearedCents;

    if (cashPhpCents > 0) lines.push(line('1010', cashPhpCents, 0));
    if (cwtCents > 0) lines.push(line('1150', cwtCents, 0));
    if (fxVarianceCents < 0) lines.push(line('6090', -fxVarianceCents, 0));
    lines.push(line('1110', 0, arOrApClearedCents));
    if (fxVarianceCents > 0) lines.push(line('4090', 0, fxVarianceCents));
  } else {
    bookType = 'CDJ';
    counterpartyName = invoice.payload.Seller.RegNm;
    counterpartyTin = invoice.payload.Seller.TIN;
    defaultRef = `PV-${invoice.payload.CompInvoiceId}`;
    fxVarianceCents = arOrApClearedCents - cashPhpCents;

    lines.push(line('2010', arOrApClearedCents, 0));
    if (fxVarianceCents < 0) lines.push(line('6090', -fxVarianceCents, 0));
    if (cashPhpCents > 0) lines.push(line('1010', 0, cashPhpCents));
    if (fxVarianceCents > 0) lines.push(line('4090', 0, fxVarianceCents));
  }

  const totalDrCents = lines.reduce((acc, l) => acc + toCentavos(l.debit), 0);
  const totalCrCents = lines.reduce((acc, l) => acc + toCentavos(l.credit), 0);
  const ref =
    params.referenceNo && params.referenceNo.trim().length > 0
      ? params.referenceNo.trim()
      : defaultRef;

  const journalEntry: CasJournalEntryDraft = {
    bookType,
    entryDate: params.settlementDate.trim(),
    referenceNo: ref,
    eisUniqueId: invoice.payload.EisUniqueId,
    counterpartyName,
    counterpartyTin,
    particulars: `${invoice.direction === 'SALES' ? 'Collection' : 'Disbursement'} (${normMethod}) for ${invoice.payload.CompInvoiceId}`,
    lines,
    totalDebit: fromCentavos(totalDrCents),
    totalCredit: fromCentavos(totalCrCents),
  };

  const settlement: SettlementDraft = {
    taxpayerId: invoice.taxpayer_id,
    invoiceId: invoice.id,
    eisUniqueId: invoice.payload.EisUniqueId,
    compInvoiceId: invoice.payload.CompInvoiceId,
    direction: invoice.direction,
    settlementDate: params.settlementDate.trim(),
    amountSettledPhp: fromCentavos(cashPhpCents),
    cwt2307Amt: fromCentavos(cwtCents),
    settlementCurrency: normCurrency,
    settlementFxRate,
    realizedFxVariancePhp: fromCentavos(fxVarianceCents),
    paymentMethod: normMethod,
    referenceNo: ref,
  };

  const baseCents = toCentavos(Number(invoice.payload.Summary?.TotalAmountDue ?? 0));
  const adjustedDueCents = Math.max(0, baseCents + memoDeltaCents(invoice, allInvoices));
  const prevPaidCents = toCentavos(
    invoice.amount_paid != null
      ? Number(invoice.amount_paid)
      : invoice.is_paid
      ? Number(invoice.payload.Summary?.TotalAmountDue ?? 0)
      : 0,
  );
  const nextPaidCents = prevPaidCents + arOrApClearedCents;
  const paymentStatus: 'PARTIAL' | 'PAID' =
    nextPaidCents >= adjustedDueCents ? 'PAID' : 'PARTIAL';

  return {
    settlement,
    journalEntry,
    updatedInvoice: {
      amountPaid: fromCentavos(nextPaidCents),
      paymentStatus,
      isPaid: paymentStatus === 'PAID',
    },
  };
}

export function validateManualJournal(params: {
  entryDate: string;
  referenceNo: string;
  particulars: string;
  counterpartyName?: string;
  counterpartyTin?: string | null;
  lines: ManualJournalLineInput[];
  customAccounts?: ChartOfAccountItem[] | null;
}): CasJournalEntryDraft {
  parseStrictIsoDate(params.entryDate, 'entryDate');
  if (!params.referenceNo.trim()) {
    throw new Error('referenceNo is required.');
  }
  // Gene - Dec, 30, 2026: reserve CLOSE- prefix for automated period closing entries
  if (params.referenceNo.trim().toUpperCase().startsWith('CLOSE-')) {
    throw new Error(
      'Reference numbers starting with CLOSE- are reserved for automated fiscal period closing entries.',
    );
  }
  if (!params.particulars.trim()) {
    throw new Error('particulars is required.');
  }
  if (!params.lines || params.lines.length < 2) {
    throw new Error('Manual journal entry requires at least 2 lines.');
  }

  const coaMap = new Map(
    mergeCoaList(params.customAccounts).map((a) => [a.code.toUpperCase(), a]),
  );

  const builtLines: JournalLineDraft[] = [];
  let totalDrCents = 0;
  let totalCrCents = 0;

  for (const raw of params.lines) {
    const code = String(raw.accountCode ?? '').trim().toUpperCase();
    const acct = coaMap.get(code);
    if (!acct) {
      throw new Error(`Unknown chart of account code: ${code}`);
    }
    const debit = Number(raw.debit ?? 0);
    const credit = Number(raw.credit ?? 0);
    if (
      !Number.isFinite(debit) ||
      !Number.isFinite(credit) ||
      debit < 0 ||
      credit < 0
    ) {
      throw new Error(`Negative or invalid debit/credit on account ${code}.`);
    }
    const drCents = toCentavos(debit);
    const crCents = toCentavos(credit);
    if (drCents > 0 && crCents > 0) {
      throw new Error(
        `Journal line ${code} cannot have both debit and credit amounts.`,
      );
    }
    if (drCents === 0 && crCents === 0) {
      throw new Error(
        `Journal line ${code} must have a non-zero debit or credit.`,
      );
    }
    totalDrCents += drCents;
    totalCrCents += crCents;
    builtLines.push({
      accountCode: acct.code,
      accountName: acct.name,
      debit: fromCentavos(drCents),
      credit: fromCentavos(crCents),
    });
  }

  if (totalDrCents <= 0 || totalDrCents !== totalCrCents) {
    throw new Error(
      `Manual journal entry must balance (Debits ${fromCentavos(totalDrCents).toFixed(2)} != Credits ${fromCentavos(totalCrCents).toFixed(2)}).`,
    );
  }

  return {
    bookType: 'GJ',
    entryDate: params.entryDate.trim(),
    referenceNo: params.referenceNo.trim(),
    eisUniqueId: '',
    counterpartyName:
      params.counterpartyName && params.counterpartyName.trim().length > 0
        ? params.counterpartyName.trim()
        : 'Internal Adjustment',
    counterpartyTin: params.counterpartyTin ?? null,
    particulars: params.particulars.trim(),
    lines: builtLines,
    totalDebit: fromCentavos(totalDrCents),
    totalCredit: fromCentavos(totalCrCents),
  };
}

function agingBucket(daysPastDue: number): string {
  if (daysPastDue <= 0) return 'CURRENT';
  if (daysPastDue <= 30) return 'DAYS_1_30';
  if (daysPastDue <= 60) return 'DAYS_31_60';
  if (daysPastDue <= 90) return 'DAYS_61_90';
  return 'DAYS_90_PLUS';
}

export function computeAgingReport(params: {
  taxpayerId: string;
  invoices: InvoiceBalanceRow[];
  direction?: string;
  asOfDate?: string | null;
}): {
  taxpayerId: string;
  direction: string;
  asOfDate: string;
  currentAmt: number;
  days1To30Amt: number;
  days31To60Amt: number;
  days61To90Amt: number;
  days90PlusAmt: number;
  totalOpenAmt: number;
  counterpartyRows: Array<Record<string, unknown>>;
  items: Array<Record<string, unknown>>;
  csvContent: string;
} {
  const normDir = (params.direction ?? 'SALES').trim().toUpperCase();
  if (normDir !== 'SALES' && normDir !== 'PURCHASE') {
    throw new Error('direction must be SALES or PURCHASE.');
  }
  const effectiveAsOf =
    params.asOfDate && params.asOfDate.trim().length > 0
      ? params.asOfDate.trim()
      : new Date().toISOString().slice(0, 10);
  const asOfDt = parseStrictIsoDate(effectiveAsOf, 'asOfDate');

  let totalCurrent = 0;
  let total1To30 = 0;
  let total31To60 = 0;
  let total61To90 = 0;
  let total90Plus = 0;

  const items: Array<Record<string, unknown>> = [];
  const byCounterparty = new Map<
    string,
    {
      name: string;
      tin: string | null;
      current: number;
      d1To30: number;
      d31To60: number;
      d61To90: number;
      d90Plus: number;
    }
  >();

  for (const inv of params.invoices) {
    if (inv.taxpayer_id !== params.taxpayerId) continue;
    if (inv.direction !== normDir) continue;
    if (inv.status === 'REJECTED') continue;
    if (inv.payload.DocType !== '01' && inv.payload.DocType !== '02') continue;

    const issueDate =
      inv.payload.IssueDtm.length >= 10
        ? inv.payload.IssueDtm.slice(0, 10)
        : effectiveAsOf;
    const issueDt = parseStrictIsoDate(issueDate, 'issueDate');
    if (issueDt.getTime() > asOfDt.getTime()) continue;

    const openCents = computeOpenBalanceCents(inv, params.invoices);
    if (openCents <= 0) continue;

    const rawDue = inv.due_date ? String(inv.due_date).slice(0, 10) : '';
    const effectiveDueDate = ISO_DATE_RE.test(rawDue) ? rawDue : issueDate;
    const dueDt = parseStrictIsoDate(effectiveDueDate, 'dueDate');
    const daysPastDue = Math.floor(
      (asOfDt.getTime() - dueDt.getTime()) / (24 * 60 * 60 * 1000),
    );
    const bucket = agingBucket(daysPastDue);

    const cpName =
      normDir === 'SALES' ? inv.payload.Buyer.RegNm : inv.payload.Seller.RegNm;
    const cpTin =
      normDir === 'SALES' ? inv.payload.Buyer.TIN : inv.payload.Seller.TIN;

    const origDueCents = toCentavos(Number(inv.payload.Summary?.TotalAmountDue ?? 0));
    const memoCents = memoDeltaCents(inv, params.invoices);
    const settledCents = toCentavos(Number(inv.amount_paid ?? 0));

    items.push({
      invoiceId: inv.id,
      eisUniqueId: inv.payload.EisUniqueId,
      compInvoiceId: inv.payload.CompInvoiceId,
      counterpartyName: cpName,
      counterpartyTin: cpTin,
      issueDate,
      dueDate: effectiveDueDate,
      daysPastDue,
      bucket,
      originalDuePhp: fromCentavos(origDueCents),
      memoAdjustmentPhp: fromCentavos(memoCents),
      settledPhp: fromCentavos(settledCents),
      openBalancePhp: fromCentavos(openCents),
    });

    if (bucket === 'CURRENT') totalCurrent += openCents;
    else if (bucket === 'DAYS_1_30') total1To30 += openCents;
    else if (bucket === 'DAYS_31_60') total31To60 += openCents;
    else if (bucket === 'DAYS_61_90') total61To90 += openCents;
    else total90Plus += openCents;

    const cpKey = `${cpTin ?? ''}|${cpName.trim().toUpperCase()}`;
    const prev = byCounterparty.get(cpKey) ?? {
      name: cpName,
      tin: cpTin,
      current: 0,
      d1To30: 0,
      d31To60: 0,
      d61To90: 0,
      d90Plus: 0,
    };
    if (bucket === 'CURRENT') prev.current += openCents;
    else if (bucket === 'DAYS_1_30') prev.d1To30 += openCents;
    else if (bucket === 'DAYS_31_60') prev.d31To60 += openCents;
    else if (bucket === 'DAYS_61_90') prev.d61To90 += openCents;
    else prev.d90Plus += openCents;
    byCounterparty.set(cpKey, prev);
  }

  items.sort((a, b) => {
    const byDays = Number(b['daysPastDue']) - Number(a['daysPastDue']);
    return byDays !== 0
      ? byDays
      : Number(b['openBalancePhp']) - Number(a['openBalancePhp']);
  });

  const counterpartyRows = Array.from(byCounterparty.values())
    .map((v) => {
      const totalCents =
        v.current + v.d1To30 + v.d31To60 + v.d61To90 + v.d90Plus;
      return {
        counterpartyName: v.name,
        counterpartyTin: v.tin,
        currentAmt: fromCentavos(v.current),
        days1To30Amt: fromCentavos(v.d1To30),
        days31To60Amt: fromCentavos(v.d31To60),
        days61To90Amt: fromCentavos(v.d61To90),
        days90PlusAmt: fromCentavos(v.d90Plus),
        totalOpenAmt: fromCentavos(totalCents),
      };
    })
    .sort((a, b) => {
      const byTotal = Number(b['totalOpenAmt']) - Number(a['totalOpenAmt']);
      return byTotal !== 0
        ? byTotal
        : String(a['counterpartyName']).localeCompare(String(b['counterpartyName']));
    });

  const csvLines = [
    'DIRECTION,AS_OF_DATE,COUNTERPARTY_NAME,COUNTERPARTY_TIN,COMP_INVOICE_ID,EIS_UNIQUE_ID,ISSUE_DATE,DUE_DATE,DAYS_PAST_DUE,BUCKET,ORIGINAL_DUE_PHP,MEMO_ADJUSTMENT_PHP,SETTLED_PHP,OPEN_BALANCE_PHP',
    ...items.map((item) =>
      [
        normDir,
        effectiveAsOf,
        `"${sanitizeCsvCell(String(item['counterpartyName']))}"`,
        item['counterpartyTin'] ?? '',
        `"${sanitizeCsvCell(String(item['compInvoiceId']))}"`,
        item['eisUniqueId'],
        item['issueDate'],
        item['dueDate'],
        item['daysPastDue'],
        item['bucket'],
        Number(item['originalDuePhp']).toFixed(2),
        Number(item['memoAdjustmentPhp']).toFixed(2),
        Number(item['settledPhp']).toFixed(2),
        Number(item['openBalancePhp']).toFixed(2),
      ].join(','),
    ),
  ];

  const totalOpenCents =
    totalCurrent + total1To30 + total31To60 + total61To90 + total90Plus;

  return {
    taxpayerId: params.taxpayerId,
    direction: normDir,
    asOfDate: effectiveAsOf,
    currentAmt: fromCentavos(totalCurrent),
    days1To30Amt: fromCentavos(total1To30),
    days31To60Amt: fromCentavos(total31To60),
    days61To90Amt: fromCentavos(total61To90),
    days90PlusAmt: fromCentavos(total90Plus),
    totalOpenAmt: fromCentavos(totalOpenCents),
    counterpartyRows,
    items,
    csvContent: csvLines.join('\n'),
  };
}

export async function loadWorkspaceCustomAccounts(
  serviceClient: SupabaseClient,
  workspaceId: string,
): Promise<ChartOfAccountItem[]> {
  const { data } = await serviceClient
    .from('workspace_chart_of_accounts')
    .select('code, name, category, normal_balance, is_system')
    .eq('workspace_id', workspaceId)
    .order('code', { ascending: true });
  return (data ?? []).map((r) => ({
    code: String(r.code),
    name: String(r.name),
    category: String(r.category),
    normalBalance: String(r.normal_balance),
    isSystem: r.is_system === true,
  }));
}

export function serializeSettlementRow(
  row: Record<string, unknown>,
): Record<string, unknown> {
  return {
    id: row['id'],
    taxpayerId: row['taxpayer_id'],
    invoiceId: row['invoice_id'],
    eisUniqueId: row['eis_unique_id'],
    compInvoiceId: row['comp_invoice_id'],
    direction: row['direction'],
    settlementDate: row['settlement_date'],
    amountSettledPhp: Number(row['amount_settled_php'] ?? 0),
    cwt2307Amt: Number(row['cwt_2307_amt'] ?? 0),
    settlementCurrency: row['settlement_currency'] ?? 'PHP',
    settlementFxRate: Number(row['settlement_fx_rate'] ?? 1),
    realizedFxVariancePhp: Number(row['realized_fx_variance_php'] ?? 0),
    paymentMethod: row['payment_method'] ?? 'BANK_TRANSFER',
    referenceNo: row['reference_no'] ?? '',
    casEntryId: row['cas_entry_id'] ?? '',
    createdAt: row['created_at'] ?? '',
  };
}
