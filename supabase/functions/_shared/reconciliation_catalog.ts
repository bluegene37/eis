// Gene - Dec, 30, 2026: workspace SKU catalog serializer, ERP control register parser, and 3-way centavo reconciliation
import { type BirEisPayloadV201 } from './bir_tax.ts';
import { type CasJournalEntryDraft } from './cas_books.ts';
import { fromCentavos, toCentavos } from './centavo_math.ts';

export interface ErpControlInvoiceRow {
  invoiceNo: string;
  issueDate: string;
  netSales: number;
  vatAmt: number;
  totalAmountDue: number;
  currencyCode: string;
}

export interface ReconciliationExceptionItem {
  invoiceNo: string;
  eisUniqueId: string | null;
  category: string;
  erpNetSales: number;
  eisNetSales: number;
  erpVatAmt: number;
  eisVatAmt: number;
  erpTotalDue: number;
  eisTotalDue: number;
  variancePhp: number;
  detail: string;
}

function normKey(key: string): string {
  return key.toLowerCase().replace(/[^a-z0-9]/g, '');
}

function parseMoney(raw: unknown): number | null {
  if (raw == null) return null;
  if (typeof raw === 'number') return Number.isFinite(raw) ? raw : null;
  const cleaned = String(raw)
    .trim()
    .replace(/(PHP|USD|EUR|JPY|\u20B1|\$)/gi, '')
    .replaceAll(',', '')
    .trim();
  if (!cleaned) return null;
  const parsed = Number(cleaned);
  return Number.isFinite(parsed) ? parsed : null;
}

function parseCsvRows(input: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let cell = '';
  let inQuotes = false;

  for (let i = 0; i < input.length; i++) {
    const ch = input[i];
    if (inQuotes) {
      if (ch === '"') {
        if (i + 1 < input.length && input[i + 1] === '"') {
          cell += '"';
          i += 1;
        } else {
          inQuotes = false;
        }
      } else {
        cell += ch;
      }
    } else if (ch === '"') {
      inQuotes = true;
    } else if (ch === ',') {
      row.push(cell.trim());
      cell = '';
    } else if (ch === '\r' || ch === '\n') {
      if (ch === '\r' && i + 1 < input.length && input[i + 1] === '\n') {
        i += 1;
      }
      row.push(cell.trim());
      cell = '';
      if (row.some((c) => c.length > 0)) rows.push(row);
      row = [];
    } else {
      cell += ch;
    }
  }
  row.push(cell.trim());
  if (row.some((c) => c.length > 0)) rows.push(row);
  return rows;
}

function rowFromNormalizedMap(
  rawMap: Record<string, unknown>,
): ErpControlInvoiceRow | null {
  const norm: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(rawMap)) {
    norm[normKey(k)] = v;
  }

  const pickStr = (keys: string[]): string | null => {
    for (const k of keys) {
      const v = norm[k] != null ? String(norm[k]).trim() : '';
      if (v.length > 0) return v;
    }
    return null;
  };
  const pickNum = (keys: string[]): number | null => {
    for (const k of keys) {
      if (!(k in norm)) continue;
      const v = parseMoney(norm[k]);
      if (v != null) return v;
    }
    return null;
  };

  const invoiceNo = pickStr([
    'invoiceno',
    'compinvoiceid',
    'docnum',
    'externalrefid',
    'invoicenumber',
    'docno',
    'invno',
    'referenceno',
  ]);
  if (!invoiceNo) return null;

  const issueDate =
    pickStr([
      'issuedate',
      'issuedtm',
      'date',
      'docdate',
      'postingdate',
      'txndate',
    ]) ?? '';
  const parsedNet = pickNum([
    'netsales',
    'net',
    'netamount',
    'subtotal',
    'taxablesales',
  ]);
  const parsedVat = pickNum(['vatamt', 'vat', 'vatamount', 'taxamt', 'tax']);
  const parsedTotal = pickNum([
    'totaldue',
    'totalamountdue',
    'total',
    'gross',
    'grossamount',
    'amountdue',
    'grandtotal',
  ]);

  if (parsedNet == null && parsedTotal == null) return null;

  const vatAmt = parsedVat ?? -1.0;
  const netSales =
    parsedNet ??
    (vatAmt >= 0
      ? fromCentavos(toCentavos(parsedTotal!) - toCentavos(vatAmt))
      : parsedTotal!);
  const totalAmountDue =
    parsedTotal ??
    (vatAmt >= 0
      ? fromCentavos(toCentavos(netSales) + toCentavos(vatAmt))
      : netSales);
  const currencyCode = (
    pickStr(['currency', 'currencycode', 'curcd']) ?? 'PHP'
  ).toUpperCase();

  return {
    invoiceNo,
    issueDate: issueDate.length >= 10 ? issueDate.slice(0, 10) : issueDate,
    netSales,
    vatAmt,
    totalAmountDue,
    currencyCode,
  };
}

export function parseErpControlRegister(
  rawInput: string,
): ErpControlInvoiceRow[] {
  const trimmed = rawInput.trim();
  if (!trimmed) return [];

  if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
    let decoded: unknown;
    try {
      decoded = JSON.parse(trimmed);
    } catch (e) {
      throw new Error(`Invalid ERP control JSON payload: ${e}`);
    }

    let items: unknown[] | null = null;
    if (Array.isArray(decoded)) {
      items = decoded;
    } else if (decoded && typeof decoded === 'object') {
      const obj = decoded as Record<string, unknown>;
      for (const key of ['rows', 'data', 'invoices', 'items']) {
        if (Array.isArray(obj[key])) {
          items = obj[key] as unknown[];
          break;
        }
      }
    }

    if (!items) {
      throw new Error(
        'ERP control JSON must be an array or an object with a rows list.',
      );
    }

    const parsed: ErpControlInvoiceRow[] = [];
    for (const item of items) {
      if (!item || typeof item !== 'object' || Array.isArray(item)) continue;
      const row = rowFromNormalizedMap(item as Record<string, unknown>);
      if (row) parsed.push(row);
    }
    if (parsed.length === 0) {
      throw new Error(
        'No recognizable ERP control invoice rows found in JSON payload.',
      );
    }
    return parsed;
  }

  const csvRows = parseCsvRows(trimmed);
  if (csvRows.length < 2) {
    throw new Error(
      'ERP control CSV requires a header row and at least one invoice row.',
    );
  }
  const headers = csvRows[0];
  const parsed: ErpControlInvoiceRow[] = [];
  for (let i = 1; i < csvRows.length; i++) {
    const cells = csvRows[i];
    const rowMap: Record<string, unknown> = {};
    for (let c = 0; c < headers.length && c < cells.length; c++) {
      rowMap[headers[c]] = cells[c];
    }
    const row = rowFromNormalizedMap(rowMap);
    if (row) parsed.push(row);
  }
  if (parsed.length === 0) {
    throw new Error(
      'No recognizable ERP control invoice rows found in CSV payload.',
    );
  }
  return parsed;
}

export function matchThreeWayExceptions(params: {
  eisInvoices: Array<{
    id: string;
    status: string;
    external_ref_id?: string | null;
    payload: BirEisPayloadV201;
  }>;
  casEntries: Array<
    CasJournalEntryDraft & { taxpayerId?: string }
  >;
  erpControlRows?: ErpControlInvoiceRow[] | null;
}): ReconciliationExceptionItem[] {
  const { eisInvoices, casEntries, erpControlRows } = params;
  const exceptions: ReconciliationExceptionItem[] = [];

  const casByEisId = new Map<string, CasJournalEntryDraft[]>();
  for (const entry of casEntries) {
    if (!entry.eisUniqueId) continue;
    if (
      entry.bookType !== 'SJ' &&
      entry.bookType !== 'PJ' &&
      entry.bookType !== 'GJ'
    ) {
      continue;
    }
    const list = casByEisId.get(entry.eisUniqueId) ?? [];
    list.push(entry);
    casByEisId.set(entry.eisUniqueId, list);
  }

  const hasBalancedCas = (eisUniqueId: string): boolean => {
    const entries = casByEisId.get(eisUniqueId);
    if (!entries || entries.length === 0) return false;
    let hasPositive = false;
    for (const e of entries) {
      const dr = toCentavos(e.totalDebit);
      const cr = toCentavos(e.totalCredit);
      if (dr !== cr) return false;
      if (dr > 0) hasPositive = true;
    }
    return hasPositive;
  };

  const checkBirAndCas = (
    inv: { status: string; payload: BirEisPayloadV201 },
    erpNet: number,
    erpVat: number,
    erpTotal: number,
  ) => {
    const s = inv.payload.Summary;
    if (inv.status !== 'TRANSMITTED') {
      exceptions.push({
        invoiceNo: inv.payload.CompInvoiceId,
        eisUniqueId: inv.payload.EisUniqueId,
        category: 'BIR_ACK_PENDING_OR_REJECTED',
        erpNetSales: erpNet,
        eisNetSales: s.NetSales,
        erpVatAmt: erpVat,
        eisVatAmt: s.VATAmt,
        erpTotalDue: erpTotal,
        eisTotalDue: s.TotalAmountDue,
        variancePhp: fromCentavos(
          toCentavos(s.TotalAmountDue) - toCentavos(erpTotal),
        ),
        detail: `Invoice ${inv.payload.CompInvoiceId} has BIR status ${inv.status} (ACK missing or rejected).`,
      });
    }
    if (inv.status !== 'REJECTED' && !hasBalancedCas(inv.payload.EisUniqueId)) {
      exceptions.push({
        invoiceNo: inv.payload.CompInvoiceId,
        eisUniqueId: inv.payload.EisUniqueId,
        category: 'CAS_JOURNAL_MISSING_OR_UNBALANCED',
        erpNetSales: erpNet,
        eisNetSales: s.NetSales,
        erpVatAmt: erpVat,
        eisVatAmt: s.VATAmt,
        erpTotalDue: erpTotal,
        eisTotalDue: s.TotalAmountDue,
        variancePhp: fromCentavos(
          toCentavos(s.TotalAmountDue) - toCentavos(erpTotal),
        ),
        detail: `Invoice ${inv.payload.CompInvoiceId} (${inv.payload.EisUniqueId}) lacks a balanced SJ/PJ/GJ CAS journal entry.`,
      });
    }
  };

  if (!erpControlRows || erpControlRows.length === 0) {
    for (const inv of eisInvoices) {
      const s = inv.payload.Summary;
      checkBirAndCas(inv, s.NetSales, s.VATAmt, s.TotalAmountDue);
    }
    return exceptions;
  }

  const byCompId = new Map<string, (typeof eisInvoices)[number]>();
  const byExtRef = new Map<string, (typeof eisInvoices)[number]>();
  for (const inv of eisInvoices) {
    const compKey = inv.payload.CompInvoiceId.trim().toUpperCase();
    if (compKey) byCompId.set(compKey, inv);
    const extKey = inv.external_ref_id?.trim().toUpperCase() ?? '';
    if (extKey) byExtRef.set(extKey, inv);
  }

  const matchedIds = new Set<string>();
  for (const row of erpControlRows) {
    const key = row.invoiceNo.trim().toUpperCase();
    const inv = byCompId.get(key) ?? byExtRef.get(key);
    const erpVatForDisplay = row.vatAmt >= 0 ? row.vatAmt : 0.0;

    if (!inv) {
      exceptions.push({
        invoiceNo: row.invoiceNo,
        eisUniqueId: null,
        category: 'MISSING_IN_EIS',
        erpNetSales: row.netSales,
        eisNetSales: 0,
        erpVatAmt: erpVatForDisplay,
        eisVatAmt: 0,
        erpTotalDue: row.totalAmountDue,
        eisTotalDue: 0,
        variancePhp: fromCentavos(-toCentavos(row.totalAmountDue)),
        detail: `ERP invoice ${row.invoiceNo} (${row.issueDate}) was not found in the EIS ledger.`,
      });
      continue;
    }

    matchedIds.add(inv.id);
    const s = inv.payload.Summary;
    const netDiffCents = Math.abs(
      toCentavos(row.netSales) - toCentavos(s.NetSales),
    );
    const vatDiffCents =
      row.vatAmt >= 0
        ? Math.abs(toCentavos(row.vatAmt) - toCentavos(s.VATAmt))
        : 0;
    const totalDiffCents = Math.abs(
      toCentavos(row.totalAmountDue) - toCentavos(s.TotalAmountDue),
    );

    if (netDiffCents >= 1 || vatDiffCents >= 1 || totalDiffCents >= 1) {
      const variancePhp = fromCentavos(
        toCentavos(s.TotalAmountDue) - toCentavos(row.totalAmountDue),
      );
      exceptions.push({
        invoiceNo: inv.payload.CompInvoiceId,
        eisUniqueId: inv.payload.EisUniqueId,
        category: 'CENTAVO_VARIANCE',
        erpNetSales: row.netSales,
        eisNetSales: s.NetSales,
        erpVatAmt: erpVatForDisplay,
        eisVatAmt: s.VATAmt,
        erpTotalDue: row.totalAmountDue,
        eisTotalDue: s.TotalAmountDue,
        variancePhp,
        detail: `Centavo mismatch on ${inv.payload.CompInvoiceId}: ERP total ${row.totalAmountDue.toFixed(2)} vs EIS total ${s.TotalAmountDue.toFixed(2)} (diff ${variancePhp.toFixed(2)} PHP).`,
      });
    }

    checkBirAndCas(
      inv,
      row.netSales,
      row.vatAmt >= 0 ? row.vatAmt : s.VATAmt,
      row.totalAmountDue,
    );
  }

  for (const inv of eisInvoices) {
    if (matchedIds.has(inv.id)) continue;
    const s = inv.payload.Summary;
    exceptions.push({
      invoiceNo: inv.payload.CompInvoiceId,
      eisUniqueId: inv.payload.EisUniqueId,
      category: 'UNMATCHED_IN_ERP',
      erpNetSales: 0,
      eisNetSales: s.NetSales,
      erpVatAmt: 0,
      eisVatAmt: s.VATAmt,
      erpTotalDue: 0,
      eisTotalDue: s.TotalAmountDue,
      variancePhp: fromCentavos(toCentavos(s.TotalAmountDue)),
      detail: `EIS invoice ${inv.payload.CompInvoiceId} (${inv.payload.EisUniqueId}) is missing from the ERP control extract.`,
    });
  }

  return exceptions;
}

export function serializeCatalogItem(
  row: Record<string, unknown>,
): Record<string, unknown> {
  return {
    id: row['id'],
    workspaceId: row['workspace_id'],
    itemCode: row['item_code'],
    itemName: row['item_name'],
    unit: row['unit'] ?? 'UNIT',
    unitPrice: Number(row['unit_price'] ?? 0),
    currencyCode: row['currency_code'] ?? 'PHP',
    priceIncludesVat: row['price_includes_vat'] === true,
    taxClassification: row['tax_classification'] ?? 'VATABLE',
    defaultAtcCode: row['default_atc_code'] ?? null,
    category: row['category'] ?? 'GOODS',
    isActive: row['is_active'] !== false,
  };
}
