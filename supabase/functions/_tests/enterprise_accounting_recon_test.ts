// Gene - Dec, 30, 2026: unit tests for FX, FWT 2130, settlements, aging, COA/period close, 2306/1604/Annex A-F, and 3-way recon
import {
  type BirEisPayloadV201,
  computeBirTaxBreakdown,
  computeBirTaxBreakdownWithFx,
} from '../_shared/bir_tax.ts';
import {
  createJournalEntriesForInvoice,
  pfrsChartOfAccounts,
} from '../_shared/cas_books.ts';
import {
  computeOpenBalanceCents,
  buildSettlementAndJournal,
  validateManualJournal,
  computeAgingReport,
} from '../_shared/settlement_aging.ts';
import {
  mergeChartOfAccounts,
  validateCustomAccount,
  buildPeriodClosingEntry,
  computeDynamicIncomeStatement,
  computeDynamicBalanceSheet,
} from '../_shared/period_close_coa.ts';
import {
  buildForm2306,
  buildAnnual1604Return,
  evaluateCasAnnexReadiness,
} from '../_shared/annual_returns_fx.ts';
import {
  parseErpControlRegister,
  matchThreeWayExceptions,
} from '../_shared/reconciliation_catalog.ts';
import { assert, assertEquals, assertThrows } from './assert.ts';

function makeInvoice(params: {
  id?: string;
  eisUniqueId?: string;
  compInvoiceId?: string;
  direction?: 'SALES' | 'PURCHASE';
  docType?: string;
  status?: string;
  issueDtm?: string;
  dueDate?: string;
  amountPaid?: number;
  isPaid?: boolean;
  refEisUniqueId?: string | null;
  curCd?: string;
  fxRate?: number;
  unitPrice?: number;
  taxClassification?: string;
  atcCode?: string | null;
  sellerTin?: string;
  sellerName?: string;
  buyerTin?: string;
  buyerName?: string;
}): {
  id: string;
  taxpayer_id: string;
  branch_cd: string;
  direction: string;
  status: string;
  is_paid: boolean;
  amount_paid: number;
  due_date: string;
  jws_token: string;
  payload: BirEisPayloadV201;
} {
  const curCd = params.curCd ?? 'PHP';
  const fxRate = params.fxRate ?? 1.0;
  const calc = computeBirTaxBreakdownWithFx(
    [
      {
        itemCd: 'SRV-01',
        itemNm: 'Enterprise License',
        unit: 'LOT',
        qty: 1,
        unitPrice: params.unitPrice ?? 10000,
        taxClassification: params.taxClassification ?? 'VATABLE',
        atcCode: params.atcCode ?? null,
      },
    ],
    'VAT',
    { curCd, fxRate },
  );

  const issueDtm = params.issueDtm ?? '2026-10-15T10:00:00';
  const eisUniqueId = params.eisUniqueId ?? '20261015EISC202600000001';
  const direction = params.direction ?? 'SALES';
  const payload: BirEisPayloadV201 = {
    SchemaVer: 'v2.01',
    SystemType: 'CAS',
    EisUniqueId: eisUniqueId,
    CompInvoiceId: params.compInvoiceId ?? 'SI-0000-000001',
    IssueDtm: issueDtm,
    DocType: params.docType ?? '01',
    TransClass: 'B2B',
    CorrYN: params.docType === '03' || params.docType === '04' ? 'Y' : 'N',
    CorrectionCd: null,
    RefEisUniqueId: params.refEisUniqueId ?? null,
    Currency: 'PHP',
    ...(curCd !== 'PHP'
      ? {
          CurCd: curCd,
          FxRate: fxRate,
          ForeignTotalAmountDue: calc.foreignTotalAmountDue ?? undefined,
        }
      : {}),
    Seller: {
      TIN: direction === 'SALES' ? '009123456' : (params.sellerTin ?? '008111222'),
      BranchCd: '0000',
      Type: 'VAT',
      RegNm:
        direction === 'SALES'
          ? 'Mabuhay Tech Inc.'
          : (params.sellerName ?? 'Global Licensor Inc.'),
      BusinessNm: 'Mabuhay Tech',
      Address: {
        Street: 'Ayala Ave',
        Barangay: 'Bel-Air',
        City: 'Makati City',
        Province: 'Metro Manila',
        ZipCode: '1226',
      },
      Email: 'tax@example.ph',
    },
    Buyer: {
      TIN: direction === 'SALES' ? (params.buyerTin ?? '007445566') : '009123456',
      BranchCd: '0000',
      RegNm:
        direction === 'SALES'
          ? (params.buyerName ?? 'Bayanihan Retail Corp.')
          : 'Mabuhay Tech Inc.',
      Address: null,
      BuyerCategory: 'REGULAR',
    },
    ItemList: calc.itemList,
    Summary: calc.summary,
  };

  return {
    id: params.id ?? 'inv-1',
    taxpayer_id: 'tp-1',
    branch_cd: '0000',
    direction,
    status: params.status ?? 'TRANSMITTED',
    is_paid: params.isPaid === true,
    amount_paid:
      params.amountPaid ?? (params.isPaid ? calc.summary.TotalAmountDue : 0),
    due_date: params.dueDate ?? issueDtm.slice(0, 10),
    jws_token: 'hdr.body.sig',
    payload,
  };
}

Deno.test('computeBirTaxBreakdownWithFx converts foreign currency to PHP centavos while keeping PHP unchanged', () => {
  const php = computeBirTaxBreakdownWithFx(
    [{ itemNm: 'PHP Service', qty: 1, unitPrice: 1000, taxClassification: 'VATABLE' }],
    'VAT',
    { curCd: 'PHP', fxRate: 1 },
  );
  assertEquals(php.curCd, 'PHP');
  assertEquals(php.foreignTotalAmountDue, null);
  assertEquals(php.summary.TotalAmountDue, 1120);

  const usd = computeBirTaxBreakdownWithFx(
    [{ itemNm: 'USD SaaS', qty: 1, unitPrice: 1000, taxClassification: 'ZERO_RATED' }],
    'VAT',
    { curCd: 'USD', fxRate: 58.25 },
  );
  assertEquals(usd.curCd, 'USD');
  assertEquals(usd.fxRate, 58.25);
  assertEquals(usd.foreignTotalAmountDue, 1000);
  assertEquals(usd.summary.NetSales, 58250);
  assertEquals(usd.summary.TotalAmountDue, 58250);
});

Deno.test('cas_books routes FWT purchase withholding to account 2130 and keeps 2120 for EWT', () => {
  const fwtInv = makeInvoice({
    id: 'inv-fwt',
    direction: 'PURCHASE',
    docType: '02',
    unitPrice: 100000,
    taxClassification: 'VAT_EXEMPT',
    atcCode: 'WC260',
  });
  const entries = createJournalEntriesForInvoice({
    direction: 'PURCHASE',
    isPaid: false,
    sourceSystem: 'IES_UI',
    payload: fwtInv.payload,
  });
  assertEquals(entries.length, 1);
  assertEquals(entries[0].bookType, 'PJ');
  assertEquals(entries[0].totalDebit, entries[0].totalCredit);
  const fwtLine = entries[0].lines.find((l) => l.accountCode === '2130');
  assert(fwtLine != null, 'Expected FWT Payable 2130 line');
  assertEquals(fwtLine.credit, 20000);
  assertEquals(entries[0].lines.find((l) => l.accountCode === '2120'), undefined);
});

Deno.test('settlement_aging handles memo-adjusted open balance, partial CRJ + 2307, PAS 21 FX gain/loss, manual GJ, and aging buckets', () => {
  const inv = makeInvoice({
    id: 'inv-ar-1',
    eisUniqueId: '20261001EISC202600000001',
    compInvoiceId: 'SI-0001',
    issueDtm: '2026-10-01T09:00:00',
    dueDate: '2026-10-15',
    unitPrice: 10000,
  });
  const cm = makeInvoice({
    id: 'inv-cm-1',
    eisUniqueId: '20261005EISC202600000002',
    compInvoiceId: 'CM-0001',
    docType: '03',
    refEisUniqueId: inv.payload.EisUniqueId,
    unitPrice: 1000,
  });
  // 11200 - 1120 = 10080 PHP open balance
  assertEquals(computeOpenBalanceCents(inv, [inv, cm]), 1008000);

  const partial = buildSettlementAndJournal({
    invoice: inv,
    allInvoices: [inv, cm],
    settlementDate: '2026-10-20',
    amountSettledPhp: 5000,
    cwt2307Amt: 200,
    paymentMethod: 'BANK_TRANSFER',
    referenceNo: 'OR-1001',
  });
  assertEquals(partial.journalEntry.bookType, 'CRJ');
  assertEquals(partial.journalEntry.totalDebit, 5200);
  assertEquals(partial.journalEntry.totalCredit, 5200);
  assertEquals(partial.updatedInvoice.amountPaid, 5200);
  assertEquals(partial.updatedInvoice.paymentStatus, 'PARTIAL');

  // Foreign USD collection with FX gain (booked 58.00 -> settled 59.00)
  const usdInv = makeInvoice({
    id: 'inv-usd-1',
    eisUniqueId: '20261010EISC202600000003',
    compInvoiceId: 'SI-USD-1',
    curCd: 'USD',
    fxRate: 58.0,
    unitPrice: 1000,
    taxClassification: 'ZERO_RATED',
  });
  const fxSettle = buildSettlementAndJournal({
    invoice: usdInv,
    allInvoices: [usdInv],
    settlementDate: '2026-10-25',
    amountSettledPhp: 59000,
    settlementCurrency: 'USD',
    settlementFxRate: 59.0,
  });
  assertEquals(fxSettle.settlement.realizedFxVariancePhp, 1000);
  assertEquals(fxSettle.updatedInvoice.paymentStatus, 'PAID');
  const gainLine = fxSettle.journalEntry.lines.find((l) => l.accountCode === '4090');
  assert(gainLine != null && gainLine.credit === 1000);

  // Manual GJ validation
  assertThrows(
    () =>
      validateManualJournal({
        entryDate: '2026-10-30',
        referenceNo: 'GJ-BAD',
        particulars: 'Unbalanced',
        lines: [
          { accountCode: '1010', debit: 100, credit: 0 },
          { accountCode: '4010', debit: 0, credit: 90 },
        ],
      }),
    'balance',
  );
  // Reject reserved CLOSE- prefix on manual GJ entries
  assertThrows(
    () =>
      validateManualJournal({
        entryDate: '2026-10-31',
        referenceNo: 'close-2026-10',
        particulars: 'Attempted manual close',
        lines: [
          { accountCode: '4010', debit: 100, credit: 0 },
          { accountCode: '3020', debit: 0, credit: 100 },
        ],
      }),
    'CLOSE-',
  );
  const gj = validateManualJournal({
    entryDate: '2026-10-30',
    referenceNo: 'GJ-001',
    particulars: 'Bank fee adjustment',
    lines: [
      { accountCode: '6010', debit: 500, credit: 0 },
      { accountCode: '1010', debit: 0, credit: 500 },
    ],
  });
  assertEquals(gj.bookType, 'GJ');
  assertEquals(gj.totalDebit, 500);

  // Aging report
  const aging = computeAgingReport({
    taxpayerId: 'tp-1',
    invoices: [inv, cm],
    direction: 'SALES',
    asOfDate: '2026-11-20', // 36 days past 2026-10-15 -> DAYS_31_60
  });
  assertEquals(aging.days31To60Amt, 10080);
  assertEquals(aging.items.length, 1);
  assertEquals(aging.items[0].bucket, 'DAYS_31_60');
});

Deno.test('period_close_coa validates custom COA, closes nominal accounts to 3020, and builds PFRS statements', () => {
  assertThrows(
    () =>
      validateCustomAccount({
        code: '4010',
        name: 'Override Sales',
        category: 'REVENUE',
      }),
    '4010',
  );
  const custom = validateCustomAccount({
    code: '6200',
    name: 'Cloud Hosting Expense',
    category: 'EXPENSE',
  });
  const merged = mergeChartOfAccounts([custom]);
  assert(merged.some((a) => a.code === '6200' && a.isSystem === false));
  assert(merged.length === pfrsChartOfAccounts.length + 1);

  const jeSales = validateManualJournal({
    entryDate: '2026-11-10',
    referenceNo: 'SJ-10',
    particulars: 'Sales',
    lines: [
      { accountCode: '1110', debit: 10000, credit: 0 },
      { accountCode: '4010', debit: 0, credit: 10000 },
    ],
  });
  const jeExp = validateManualJournal({
    entryDate: '2026-11-15',
    referenceNo: 'GJ-11',
    particulars: 'Hosting',
    lines: [
      { accountCode: '6200', debit: 2500, credit: 0 },
      { accountCode: '1010', debit: 0, credit: 2500 },
    ],
    customAccounts: [custom],
  });

  const closed = buildPeriodClosingEntry({
    taxpayerId: 'tp-1',
    periodYm: '2026-11',
    journalEntries: [jeSales, jeExp],
    existingLocks: [],
    customAccounts: [custom],
  });
  assertEquals(closed.lock.netIncomeTransferred, 7500);
  assert(closed.closingEntry != null);
  assertEquals(closed.closingEntry.referenceNo, 'CLOSE-2026-11');
  assertEquals(closed.closingEntry.entryDate, '2026-11-30');
  assertEquals(closed.closingEntry.totalDebit, 10000);
  assertEquals(closed.closingEntry.totalCredit, 10000);

  const pnl = computeDynamicIncomeStatement({
    entries: [jeSales, jeExp, closed.closingEntry],
    taxpayerName: 'Mabuhay Tech Inc.',
    customAccounts: [custom],
  });
  assertEquals(pnl.netRevenue, 10000);
  assertEquals(pnl.totalExpenses, 2500);
  assertEquals(pnl.netIncome, 7500);

  const bs = computeDynamicBalanceSheet({
    entries: [jeSales, jeExp, closed.closingEntry],
    taxpayerName: 'Mabuhay Tech Inc.',
    customAccounts: [custom],
  });
  assertEquals(bs.isBalanced, true);
});

Deno.test('annual_returns_fx generates Form 2306, Annual 1604-E / 1604-F .DAT, and CAS Annex A-F readiness', () => {
  const tp = {
    id: 'tp-1',
    tin: '009123456',
    registered_name: 'Mabuhay Tech Inc.',
    business_name: 'Mabuhay Tech',
    public_key_json: '{"kty":"RSA"}',
    has_secrets: true,
    branches: [
      {
        branchCd: '0000',
        address: {
          Street: 'Ayala Ave',
          Barangay: 'Bel-Air',
          City: 'Makati City',
          Province: 'Metro Manila',
          ZipCode: '1226',
        },
      },
    ],
  };
  const fwtPurchase = makeInvoice({
    id: 'inv-fwt-1',
    eisUniqueId: '20261015EISC202600000001',
    compInvoiceId: 'AP-2026-01',
    direction: 'PURCHASE',
    docType: '02',
    unitPrice: 50000,
    taxClassification: 'VAT_EXEMPT',
    atcCode: 'WC260',
    sellerTin: '008111222',
    sellerName: 'Royalty Licensor Corp.',
  });
  const ewtPurchase = makeInvoice({
    id: 'inv-ewt-1',
    eisUniqueId: '20261016EISC202600000002',
    compInvoiceId: 'AP-2026-02',
    direction: 'PURCHASE',
    docType: '02',
    unitPrice: 20000,
    taxClassification: 'VATABLE',
    atcCode: 'WC160',
    sellerTin: '007999888',
    sellerName: 'PH Services Inc.',
  });

  const f2306 = buildForm2306({
    taxpayer: tp,
    invoices: [fwtPurchase, ewtPurchase],
    period: '2026Q4',
  });
  assertEquals(f2306.lines.length, 1);
  assertEquals(f2306.lines[0].atcCode, 'WC260');
  assertEquals(f2306.totalFinalTaxWithheld, 10000);

  const r1604e = buildAnnual1604Return({
    taxpayer: tp,
    invoices: [fwtPurchase, ewtPurchase],
    formCode: '1604-E',
    taxYear: 2026,
  });
  assertEquals(r1604e.rows.length, 1);
  assertEquals(r1604e.totalTaxWithheld, 400);
  assert(r1604e.datContent.includes('H1604E,009123456'));

  const r1604f = buildAnnual1604Return({
    taxpayer: tp,
    invoices: [fwtPurchase, ewtPurchase],
    formCode: '1604-F',
    taxYear: 2026,
  });
  assertEquals(r1604f.rows.length, 1);
  assertEquals(r1604f.totalTaxWithheld, 10000);
  assert(r1604f.datContent.includes('H1604F,009123456'));

  const casEntry = createJournalEntriesForInvoice({
    direction: 'PURCHASE',
    isPaid: false,
    sourceSystem: 'IES_UI',
    payload: fwtPurchase.payload,
  })[0];
  const readiness = evaluateCasAnnexReadiness({
    taxpayer: tp,
    invoices: [fwtPurchase],
    journalEntries: [{ ...casEntry, taxpayerId: 'tp-1' }],
    permits: [{ taxpayer_id: 'tp-1', permit_type: 'CAS_AC', permit_number: 'AC-01', status: 'ACTIVE', expires_at: '2027-12-31' }],
    auditVerification: { valid: true, totalEntries: 3 },
  });
  assertEquals(readiness.overallScore, 7);
  assertEquals(readiness.isEafsReady, true);
});

Deno.test('reconciliation_catalog parses ERP CSV/JSON and detects centavo, missing, and unmatched exceptions', () => {
  const csv = [
    'comp_invoice_id,issuedtm,net,vat,total,curcd',
    '"SI-0001",2026-10-15,"10,000.00","1,200.00","11,200.00",PHP',
    '"SI-MISS",2026-10-15,"500.00","60.00","560.00",PHP',
  ].join('\n');
  const rows = parseErpControlRegister(csv);
  assertEquals(rows.length, 2);
  assertEquals(rows[0].totalAmountDue, 11200);

  const inv1 = makeInvoice({
    id: 'inv-1',
    eisUniqueId: '20261015EISC202600000001',
    compInvoiceId: 'SI-0001',
    unitPrice: 10001, // 1 peso variance vs ERP 10000
  });
  const invExtra = makeInvoice({
    id: 'inv-2',
    eisUniqueId: '20261015EISC202600000002',
    compInvoiceId: 'SI-EXTRA',
    unitPrice: 1000,
  });
  const cas1 = {
    ...createJournalEntriesForInvoice({
      direction: 'SALES',
      isPaid: false,
      sourceSystem: 'IES_UI',
      payload: inv1.payload,
    })[0],
    taxpayerId: 'tp-1',
  };
  const cas2 = {
    ...createJournalEntriesForInvoice({
      direction: 'SALES',
      isPaid: false,
      sourceSystem: 'IES_UI',
      payload: invExtra.payload,
    })[0],
    taxpayerId: 'tp-1',
  };

  const exceptions = matchThreeWayExceptions({
    eisInvoices: [inv1, invExtra],
    casEntries: [cas1, cas2],
    erpControlRows: rows,
  });
  const categories = exceptions.map((e) => e.category);
  assert(categories.includes('CENTAVO_VARIANCE'));
  assert(categories.includes('MISSING_IN_EIS'));
  assert(categories.includes('UNMATCHED_IN_ERP'));
});
