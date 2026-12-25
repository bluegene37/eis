// Gene - Dec, 25, 2026: unit tests for BIR SLSP, SAWT/QAP, Form 2550Q, and Form 1601-EQ reports
import {
  type BirEisPayloadV201,
  computeBirTaxBreakdown,
} from '../_shared/bir_tax.ts';
import {
  generateForm1601eqReport,
  generateForm2550qReport,
  generateSlspReport,
  generateWithholdingDatReport,
  type StatutoryInvoiceRow,
  type StatutoryTaxpayerInfo,
} from '../_shared/statutory_reports.ts';
import { assert, assertEquals } from './assert.ts';

const taxpayer: StatutoryTaxpayerInfo = {
  tin: '009123456',
  registered_name: 'Mabuhay Tech & Solutions Inc.',
  business_name: 'Mabuhay Tech PH',
  rdo_code: '044',
};

function makeInvoice(params: {
  id: string;
  direction: 'SALES' | 'PURCHASE';
  docType?: string;
  status?: string;
  issueDtm?: string;
  buyerCategory?: string;
  buyerName?: string;
  unitPrice: number;
  taxClass?: string;
  atcCode?: string | null;
}): StatutoryInvoiceRow {
  const { itemList, summary } = computeBirTaxBreakdown(
    [
      {
        itemNm: 'Line Item',
        qty: 1,
        unitPrice: params.unitPrice,
        taxClassification: params.taxClass ?? 'VATABLE',
        atcCode: params.atcCode ?? null,
      },
    ],
    'VAT',
    { buyerCategory: params.buyerCategory ?? 'REGULAR' },
  );

  const payload: BirEisPayloadV201 = {
    SchemaVer: 'v2.01',
    SystemType: 'CAS',
    EisUniqueId: params.id,
    CompInvoiceId: `INV-${params.id.slice(-4)}`,
    IssueDtm: params.issueDtm ?? '2026-10-15T09:00:00',
    DocType: params.docType ?? '01',
    TransClass: 'B2B',
    CorrYN: params.docType === '03' ? 'Y' : 'N',
    RefEisUniqueId: params.docType === '03' ? '20261015EISC202600000001' : null,
    Currency: 'PHP',
    Seller: {
      TIN: params.direction === 'SALES' ? taxpayer.tin : '008111222',
      BranchCd: '0000',
      Type: 'VAT',
      RegNm: params.direction === 'SALES' ? taxpayer.registered_name : 'Supplier Corp.',
      BusinessNm: 'Seller Biz',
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
      TIN: params.direction === 'SALES' ? '007333444' : taxpayer.tin,
      BranchCd: '0000',
      RegNm: params.buyerName ?? 'Counterparty Inc.',
      Address: null,
      BuyerCategory: params.buyerCategory ?? 'REGULAR',
    },
    ItemList: itemList,
    Summary: summary,
  };

  return {
    direction: params.direction,
    status: params.status ?? 'TRANSMITTED',
    payload,
  };
}

Deno.test('generateForm2550qReport computes VAT buckets, credit memos, and net VAT payable', () => {
  const rows: StatutoryInvoiceRow[] = [
    makeInvoice({ id: '20261015EISC202600000001', direction: 'SALES', unitPrice: 100000 }),
    makeInvoice({
      id: '20261016EISC202600000002',
      direction: 'SALES',
      docType: '03',
      unitPrice: 20000,
    }),
    makeInvoice({
      id: '20261017EISC202600000003',
      direction: 'SALES',
      buyerCategory: 'GOVERNMENT',
      unitPrice: 50000,
    }),
    makeInvoice({
      id: '20261018EISC202600000004',
      direction: 'SALES',
      taxClass: 'ZERO_RATED',
      unitPrice: 30000,
    }),
    makeInvoice({
      id: '20261019EISC202600000005',
      direction: 'SALES',
      taxClass: 'VAT_EXEMPT',
      unitPrice: 10000,
    }),
    makeInvoice({
      id: '20261020EISC202600000006',
      direction: 'PURCHASE',
      unitPrice: 40000,
    }),
    makeInvoice({
      id: '20261021EISC202600000007',
      direction: 'SALES',
      status: 'REJECTED',
      unitPrice: 999999,
    }),
    makeInvoice({
      id: '20260901EISC202600000008',
      direction: 'SALES',
      issueDtm: '2026-09-01T10:00:00',
      unitPrice: 50000,
    }),
  ];

  const report = generateForm2550qReport(taxpayer, rows, '2026Q4', {
    filterByPeriod: true,
  });

  assertEquals(report['vatableSales'], 80000);
  assertEquals(report['governmentSales'], 50000);
  assertEquals(report['zeroRatedSales'], 30000);
  assertEquals(report['exemptSales'], 10000);
  assertEquals(report['totalSales'], 170000);
  assertEquals(report['outputVat'], 15600);
  assertEquals(report['domesticPurchases'], 40000);
  assertEquals(report['inputVat'], 4800);
  assertEquals(report['netVatPayable'], 10800);
  assertEquals(report['vatPayable'], 10800);
  assertEquals(report['excessInputVat'], 0);
  assertEquals(report['rowCount'], 6);
  assert(String(report['csvContent']).includes('15A,"Vatable Sales/Receipts - Private",80000.00,15600.00'));
});

Deno.test('generateForm1601eqReport groups ATC totals matching QAP and escapes CSV/HTML', () => {
  const rows: StatutoryInvoiceRow[] = [
    makeInvoice({
      id: '20261015EISC202600000010',
      direction: 'PURCHASE',
      unitPrice: 50000,
      atcCode: 'WC160',
    }),
    makeInvoice({
      id: '20261016EISC202600000011',
      direction: 'PURCHASE',
      docType: '03',
      unitPrice: 10000,
      atcCode: 'WC160',
    }),
    makeInvoice({
      id: '20261017EISC202600000012',
      direction: 'PURCHASE',
      unitPrice: 20000,
      atcCode: 'WC010',
    }),
    makeInvoice({
      id: '20261018EISC202600000013',
      direction: 'SALES',
      buyerName: '=HYPERLINK("http://bad")<script>',
      unitPrice: 10000,
      atcCode: 'WC160',
    }),
  ];

  const eq = generateForm1601eqReport(taxpayer, rows, '2026Q4', {
    filterByPeriod: true,
  });
  const qap = generateWithholdingDatReport(taxpayer, rows, 'QAP', '2026Q4', {
    filterByPeriod: true,
  });

  assertEquals(eq['totalTaxBase'], 60000);
  assertEquals(eq['totalTaxWithheld'], 2800);
  const summary = eq['atcSummary'] as Array<Record<string, unknown>>;
  assertEquals(summary.length, 2);
  assertEquals(summary[0]['atcCode'], 'WC010');
  assertEquals(summary[0]['taxWithheld'], 2000);
  assertEquals(summary[1]['atcCode'], 'WC160');
  assertEquals(summary[1]['taxBase'], 40000);
  assertEquals(summary[1]['taxWithheld'], 800);
  assert(String(qap['datContent']).includes('60000.00,2800.00'));

  const slsp = generateSlspReport(taxpayer, rows, 'SALES', '202610', {
    filterByPeriod: true,
  });
  assert(String(slsp['csvContent']).includes("'=HYPERLINK"));
});
