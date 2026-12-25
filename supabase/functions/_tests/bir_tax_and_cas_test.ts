// Gene - Dec, 25, 2026: unit tests for BIR v2.01 tax breakdown, RA 10754/9994 SC/PWD math, and CAS 6-book balancing
import {
  type BirEisPayloadV201,
  computeBirTaxBreakdown,
  validateBirArithmetic,
  validateBirSchemaV201,
} from '../_shared/bir_tax.ts';
import {
  createJournalEntriesForInvoice,
  createReversalJournalEntriesForRejectedInvoice,
} from '../_shared/cas_books.ts';
import { assert, assertEquals } from './assert.ts';

function makeBasePayload(
  overrides?: Partial<BirEisPayloadV201>,
): BirEisPayloadV201 {
  const { itemList, summary } = computeBirTaxBreakdown(
    [
      {
        itemCd: 'SRV-01',
        itemNm: 'Retainer',
        unit: 'LOT',
        qty: 1,
        unitPrice: 10000,
        taxClassification: 'VATABLE',
        atcCode: 'WC160',
      },
    ],
    'VAT',
  );
  return {
    SchemaVer: 'v2.01',
    SystemType: 'CAS',
    EisUniqueId: '20261225EISC202600000001',
    CompInvoiceId: 'SI-0000-000001',
    IssueDtm: '2026-12-25T10:30:00',
    DocType: '01',
    TransClass: 'B2B',
    CorrYN: 'N',
    CorrectionCd: null,
    RefEisUniqueId: null,
    Currency: 'PHP',
    Seller: {
      TIN: '009123456',
      BranchCd: '0000',
      Type: 'VAT',
      RegNm: 'Mabuhay Tech Inc.',
      BusinessNm: 'Mabuhay Tech',
      Address: {
        Street: 'Ayala Ave',
        Barangay: 'Bel-Air',
        City: 'Makati City',
        Province: 'Metro Manila',
        ZipCode: '1226',
      },
      Email: 'billing@example.ph',
    },
    Buyer: {
      TIN: '008445566',
      BranchCd: '0000',
      RegNm: 'Bayanihan Corp.',
      Address: null,
      BuyerCategory: 'REGULAR',
    },
    ItemList: itemList,
    Summary: summary,
    ...overrides,
  };
}

Deno.test('computeBirTaxBreakdown strips 12% VAT before 20% SC/PWD discount (RA 10754/9994)', () => {
  const res = computeBirTaxBreakdown(
    [
      {
        itemNm: 'Assistive Terminal',
        qty: 1,
        unitPrice: 5600,
        priceIncludesVat: true,
        taxClassification: 'VATABLE',
      },
    ],
    'VAT',
    { buyerCategory: 'SENIOR_CITIZEN' },
  );

  assertEquals(res.itemList[0].UnitCost, 5000);
  assertEquals(res.itemList[0].DiscountAmt, 1000);
  assertEquals(res.itemList[0].NetSales, 4000);
  assertEquals(res.itemList[0].VATAmt, 0);
  assertEquals(res.itemList[0].TaxClassification, 'VAT_EXEMPT');
  assertEquals(res.summary.ScPwdDiscountAmt, 1000);
  assertEquals(res.summary.VATExemptSales, 4000);
  assertEquals(res.summary.TotalAmountDue, 4000);
});

Deno.test('computeBirTaxBreakdown avoids float drift across multi-line VAT + CWT items', () => {
  const res = computeBirTaxBreakdown(
    [
      {
        itemNm: 'Item A',
        qty: 3,
        unitPrice: 10.005,
        taxClassification: 'VATABLE',
        atcCode: 'WC160',
      },
      {
        itemNm: 'Item B',
        qty: 2,
        unitPrice: 33.33,
        taxClassification: 'VATABLE',
        atcCode: 'WC158',
      },
    ],
    'VAT',
  );

  // Item A: 1001 cents * 3 = 3003 cents (30.03), VAT = 360 cents (3.60), CWT 2% = 60 cents (0.60)
  // Item B: 3333 cents * 2 = 6666 cents (66.66), VAT = 800 cents (8.00), CWT 1% = 67 cents (0.67)
  assertEquals(res.summary.NetSales, 96.69);
  assertEquals(res.summary.VATAmt, 11.6);
  assertEquals(res.summary.WithholdingTaxAmt, 1.27);
  assertEquals(res.summary.TotalAmountDue, 107.02);

  const payload = makeBasePayload({
    ItemList: res.itemList,
    Summary: res.summary,
  });
  assertEquals(validateBirArithmetic(payload), []);
  assertEquals(validateBirSchemaV201(payload), []);
});

Deno.test('validateBirSchemaV201 catches ERR002 date mismatch and missing B2B TIN', () => {
  const bad = makeBasePayload({
    EisUniqueId: '20261224EISC202600000001',
    Buyer: {
      TIN: null,
      BranchCd: null,
      RegNm: 'Missing TIN Corp.',
      Address: null,
      BuyerCategory: 'REGULAR',
    },
  });
  const errs = validateBirSchemaV201(bad);
  assert(errs.some((e) => e.startsWith('ERR002:')));
  assert(errs.some((e) => e.includes('Buyer.TIN')));
});

Deno.test('CAS journal entries stay balanced for POS clearing, Credit Memo, Purchase, and Reversals', () => {
  const salesPayload = makeBasePayload({ SystemType: 'POS', DocType: '01' });
  const posEntries = createJournalEntriesForInvoice({
    direction: 'SALES',
    isPaid: true,
    sourceSystem: 'IES_UI',
    payload: salesPayload,
  });
  assertEquals(posEntries.length, 2);
  assertEquals(posEntries[0].bookType, 'SJ');
  assertEquals(posEntries[1].bookType, 'CRJ');
  for (const e of posEntries) {
    assertEquals(e.totalDebit, e.totalCredit);
  }

  const cmPayload = makeBasePayload({
    DocType: '03',
    CorrYN: 'Y',
    CorrectionCd: '01',
    RefEisUniqueId: salesPayload.EisUniqueId,
  });
  const cmEntries = createJournalEntriesForInvoice({
    direction: 'SALES',
    isPaid: false,
    sourceSystem: 'IES_UI',
    payload: cmPayload,
  });
  assertEquals(cmEntries[0].bookType, 'GJ');
  assertEquals(cmEntries[0].totalDebit, cmEntries[0].totalCredit);

  const reversals = createReversalJournalEntriesForRejectedInvoice({
    direction: 'PURCHASE',
    isPaid: false,
    sourceSystem: 'QBO',
    payload: makeBasePayload(),
    ackCode: 'VAL001',
  });
  assertEquals(reversals[0].bookType, 'GJ');
  assertEquals(reversals[0].totalDebit, reversals[0].totalCredit);
});
