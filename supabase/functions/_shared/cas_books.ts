// Gene - Nov, 24, 2026: PFRS Chart of Accounts & BIR CAS 6 Mandatory Books double-entry generator
// using exact integer-centavo accounting math.
// import { type BirEisPayloadV201, fromCents, toCents } from './bir_tax.ts';
// Gene - Dec, 25, 2026: route CAS debit and credit math through centavo_math.ts
// import { type BirEisPayloadV201 } from './bir_tax.ts';
// Gene - Dec, 30, 2026: expand PFRS COA (2130, 3010, 3020, 4090, 6090), support custom COA merge, and route FWT to 2130
import { birAtcCatalog, type BirEisPayloadV201 } from './bir_tax.ts';
import { fromCentavos, toCentavos } from './centavo_math.ts';

/*
export interface ChartOfAccountItem {
  code: string;
  name: string;
  category: string;
  normalBalance: string;
}

export const pfrsChartOfAccounts: ChartOfAccountItem[] = [
  { code: '1010', name: 'Cash on Hand and in Banks', category: 'ASSET', normalBalance: 'DEBIT' },
  { code: '1110', name: 'Accounts Receivable - Trade', category: 'ASSET', normalBalance: 'DEBIT' },
  { code: '1150', name: 'Creditable Withholding Tax (BIR 2307)', category: 'ASSET', normalBalance: 'DEBIT' },
  { code: '1160', name: 'Input VAT Receivable', category: 'ASSET', normalBalance: 'DEBIT' },
  { code: '2010', name: 'Accounts Payable - Trade', category: 'LIABILITY', normalBalance: 'CREDIT' },
  { code: '2110', name: 'Output VAT Payable', category: 'LIABILITY', normalBalance: 'CREDIT' },
  { code: '2120', name: 'Expanded Withholding Tax Payable (1601-EQ)', category: 'LIABILITY', normalBalance: 'CREDIT' },
  { code: '4010', name: 'Sales Revenue - Goods', category: 'REVENUE', normalBalance: 'CREDIT' },
  { code: '4020', name: 'Service Revenue', category: 'REVENUE', normalBalance: 'CREDIT' },
  { code: '4050', name: 'Sales Discounts (Regular / SC / PWD)', category: 'REVENUE', normalBalance: 'DEBIT' },
  { code: '4060', name: 'Sales Returns & Allowances (Credit Memo)', category: 'REVENUE', normalBalance: 'DEBIT' },
  { code: '5010', name: 'Purchases / Cost of Goods & Services', category: 'EXPENSE', normalBalance: 'DEBIT' },
  { code: '6010', name: 'Operating & Professional Expenses', category: 'EXPENSE', normalBalance: 'DEBIT' },
];
*/
export interface ChartOfAccountItem {
  code: string;
  name: string;
  category: string;
  normalBalance: string;
  isSystem?: boolean;
}

export const pfrsChartOfAccounts: ChartOfAccountItem[] = [
  { code: '1010', name: 'Cash on Hand and in Banks', category: 'ASSET', normalBalance: 'DEBIT', isSystem: true },
  { code: '1110', name: 'Accounts Receivable - Trade', category: 'ASSET', normalBalance: 'DEBIT', isSystem: true },
  { code: '1150', name: 'Creditable Withholding Tax (BIR 2307)', category: 'ASSET', normalBalance: 'DEBIT', isSystem: true },
  { code: '1160', name: 'Input VAT Receivable', category: 'ASSET', normalBalance: 'DEBIT', isSystem: true },
  { code: '2010', name: 'Accounts Payable - Trade', category: 'LIABILITY', normalBalance: 'CREDIT', isSystem: true },
  { code: '2110', name: 'Output VAT Payable', category: 'LIABILITY', normalBalance: 'CREDIT', isSystem: true },
  { code: '2120', name: 'Expanded Withholding Tax Payable (1601-EQ)', category: 'LIABILITY', normalBalance: 'CREDIT', isSystem: true },
  { code: '2130', name: 'Final Withholding Tax Payable (1601-FQ / 2306)', category: 'LIABILITY', normalBalance: 'CREDIT', isSystem: true },
  { code: '3010', name: 'Owner / Share Capital', category: 'EQUITY', normalBalance: 'CREDIT', isSystem: true },
  { code: '3020', name: 'Retained Earnings', category: 'EQUITY', normalBalance: 'CREDIT', isSystem: true },
  { code: '4010', name: 'Sales Revenue - Goods', category: 'REVENUE', normalBalance: 'CREDIT', isSystem: true },
  { code: '4020', name: 'Service Revenue', category: 'REVENUE', normalBalance: 'CREDIT', isSystem: true },
  { code: '4050', name: 'Sales Discounts (Regular / SC / PWD)', category: 'REVENUE', normalBalance: 'DEBIT', isSystem: true },
  { code: '4060', name: 'Sales Returns & Allowances (Credit Memo)', category: 'REVENUE', normalBalance: 'DEBIT', isSystem: true },
  { code: '4090', name: 'Realized Foreign Exchange Gain', category: 'REVENUE', normalBalance: 'CREDIT', isSystem: true },
  { code: '5010', name: 'Purchases / Cost of Goods & Services', category: 'EXPENSE', normalBalance: 'DEBIT', isSystem: true },
  { code: '6010', name: 'Operating & Professional Expenses', category: 'EXPENSE', normalBalance: 'DEBIT', isSystem: true },
  { code: '6090', name: 'Realized Foreign Exchange Loss', category: 'EXPENSE', normalBalance: 'DEBIT', isSystem: true },
];

export function mergeCoaList(
  customAccounts?: ChartOfAccountItem[] | null,
): ChartOfAccountItem[] {
  if (!customAccounts || customAccounts.length === 0) {
    return pfrsChartOfAccounts;
  }
  const byCode = new Map<string, ChartOfAccountItem>(
    pfrsChartOfAccounts.map((a) => [a.code, a]),
  );
  for (const c of customAccounts) {
    const code = c.code.trim().toUpperCase();
    if (code.length > 0 && !byCode.has(code)) {
      byCode.set(code, { ...c, code, isSystem: false });
    }
  }
  return Array.from(byCode.values()).sort((a, b) =>
    a.code.localeCompare(b.code)
  );
}

const coaMap = new Map(pfrsChartOfAccounts.map((a) => [a.code, a]));

export interface JournalLineDraft {
  accountCode: string;
  accountName: string;
  debit: number;
  credit: number;
}

export interface CasJournalEntryDraft {
  bookType: 'GJ' | 'GL' | 'SJ' | 'PJ' | 'CRJ' | 'CDJ';
  entryDate: string;
  referenceNo: string;
  eisUniqueId: string;
  counterpartyName: string;
  counterpartyTin: string | null;
  particulars: string;
  lines: JournalLineDraft[];
  totalDebit: number;
  totalCredit: number;
}

function makeLine(
  accountCode: string,
  debitCents: number,
  creditCents: number,
  customMap?: Map<string, ChartOfAccountItem>,
): JournalLineDraft {
  // const acct = coaMap.get(accountCode);
  // Gene - Dec, 30, 2026: check workspace custom COA accounts before falling back to system COA
  const acct = (customMap ?? coaMap).get(accountCode);
  return {
    accountCode,
    accountName: acct?.name ?? `Account ${accountCode}`,
    // debit: fromCents(debitCents),
    // credit: fromCents(creditCents),
    // Gene - Dec, 25, 2026: use centavo_math.fromCentavos for line amounts
    debit: fromCentavos(debitCents),
    credit: fromCentavos(creditCents),
  };
}

function buildEntry(params: {
  bookType: CasJournalEntryDraft['bookType'];
  entryDate: string;
  referenceNo: string;
  eisUniqueId: string;
  counterpartyName: string;
  counterpartyTin: string | null;
  particulars: string;
  lines: JournalLineDraft[];
}): CasJournalEntryDraft {
  const filtered = params.lines.filter((l) => l.debit !== 0 || l.credit !== 0);
  // const totalDebitCents = filtered.reduce((acc, l) => acc + toCents(l.debit), 0);
  // const totalCreditCents = filtered.reduce((acc, l) => acc + toCents(l.credit), 0);
  // if (totalDebitCents !== totalCreditCents) {
  //   throw new Error(
  //     `Unbalanced CAS journal entry (${params.referenceNo}): debit=${fromCents(totalDebitCents)}, credit=${fromCents(totalCreditCents)}`,
  //   );
  // }
  // Gene - Dec, 25, 2026: sum debits and credits using toCentavos/fromCentavos
  const totalDebitCents = filtered.reduce((acc, l) => acc + toCentavos(l.debit), 0);
  const totalCreditCents = filtered.reduce((acc, l) => acc + toCentavos(l.credit), 0);
  if (totalDebitCents !== totalCreditCents) {
    throw new Error(
      `Unbalanced CAS journal entry (${params.referenceNo}): debit=${fromCentavos(totalDebitCents)}, credit=${fromCentavos(totalCreditCents)}`,
    );
  }
  return {
    bookType: params.bookType,
    entryDate: params.entryDate,
    referenceNo: params.referenceNo,
    eisUniqueId: params.eisUniqueId,
    counterpartyName: params.counterpartyName,
    counterpartyTin: params.counterpartyTin,
    particulars: params.particulars,
    lines: filtered,
    // totalDebit: fromCents(totalDebitCents),
    // totalCredit: fromCents(totalCreditCents),
    totalDebit: fromCentavos(totalDebitCents),
    totalCredit: fromCentavos(totalCreditCents),
  };
}

// Gene - Dec, 30, 2026: split EWT (2120) vs FWT (2130) on purchase withholding
function splitPurchaseWithholdingCents(
  payload: BirEisPayloadV201,
): { ewtCents: number; fwtCents: number } {
  const totalWhtCents = toCentavos(payload.Summary.WithholdingTaxAmt);
  if (totalWhtCents <= 0) return { ewtCents: 0, fwtCents: 0 };
  let fwtCents = 0;
  for (const item of payload.ItemList ?? []) {
    const code = item.AtcCode?.trim().toUpperCase();
    const def = code ? birAtcCatalog[code] : undefined;
    if (def?.taxKind === 'FWT') {
      fwtCents += toCentavos(item.CwtAmt);
    }
  }
  const clampedFwt = Math.min(totalWhtCents, Math.max(0, fwtCents));
  return { ewtCents: totalWhtCents - clampedFwt, fwtCents: clampedFwt };
}

export function createJournalEntriesForInvoice(params: {
  direction: string;
  isPaid: boolean;
  sourceSystem: string;
  payload: BirEisPayloadV201;
  customAccounts?: ChartOfAccountItem[] | null;
}): CasJournalEntryDraft[] {
  const customMap = params.customAccounts?.length
    ? new Map(mergeCoaList(params.customAccounts).map((a) => [a.code, a]))
    : coaMap;
  const line = (code: string, dr: number, cr: number) =>
    makeLine(code, dr, cr, customMap);
  const p = params.payload;
  const s = p.Summary;
  const entryDate = p.IssueDtm.slice(0, 10);
  const entries: CasJournalEntryDraft[] = [];

  // const netSalesCents = toCents(s.NetSales);
  // const vatCents = toCents(s.VATAmt);
  // const cwtCents = toCents(s.WithholdingTaxAmt);
  // const totalDueCents = toCents(s.TotalAmountDue);
  // const discountCents = toCents(s.TotalDiscountAmt);
  // const grossCents = toCents(s.GrossSalesAmt);
  // const chargesCents = toCents(s.OtherChargesAmt);
  // Gene - Dec, 25, 2026: convert summary amounts with centavo_math.toCentavos
  const netSalesCents = toCentavos(s.NetSales);
  const vatCents = toCentavos(s.VATAmt);
  const cwtCents = toCentavos(s.WithholdingTaxAmt);
  const totalDueCents = toCentavos(s.TotalAmountDue);
  const discountCents = toCentavos(s.TotalDiscountAmt);
  const grossCents = toCentavos(s.GrossSalesAmt);
  const chargesCents = toCentavos(s.OtherChargesAmt);

  if (params.direction === 'SALES') {
    const isCreditMemo = p.DocType === '03';
    const revenueAcct = p.DocType === '02' ? '4020' : '4010';

    if (isCreditMemo) {
      const lines: JournalLineDraft[] = [];
      if (netSalesCents + chargesCents > 0) {
        lines.push(makeLine('4060', netSalesCents + chargesCents, 0));
      }
      if (vatCents > 0) lines.push(makeLine('2110', vatCents, 0));
      if (cwtCents > 0) lines.push(makeLine('1150', 0, cwtCents));
      lines.push(makeLine(params.isPaid ? '1010' : '1110', 0, totalDueCents));

      entries.push(
        buildEntry({
          bookType: 'GJ',
          entryDate,
          referenceNo: p.CompInvoiceId,
          eisUniqueId: p.EisUniqueId,
          counterpartyName: p.Buyer.RegNm,
          counterpartyTin: p.Buyer.TIN,
          particulars: `Credit Memo (${p.RefEisUniqueId ?? ''}) via ${params.sourceSystem}`,
          lines,
        }),
      );
      return entries;
    }

    // Gene - Dec, 5, 2026: support Debit Memo (DocType 04) in GJ and clear paid POS via AR -> Cash in CRJ
    if (p.DocType === '04') {
      const lines: JournalLineDraft[] = [
        makeLine(params.isPaid ? '1010' : '1110', totalDueCents, 0),
      ];
      if (cwtCents > 0) lines.push(makeLine('1150', cwtCents, 0));
      if (discountCents > 0) lines.push(makeLine('4050', discountCents, 0));
      if (grossCents + chargesCents > 0) {
        lines.push(makeLine(revenueAcct, 0, grossCents + chargesCents));
      }
      if (vatCents > 0) lines.push(makeLine('2110', 0, vatCents));

      entries.push(
        buildEntry({
          bookType: 'GJ',
          entryDate,
          referenceNo: p.CompInvoiceId,
          eisUniqueId: p.EisUniqueId,
          counterpartyName: p.Buyer.RegNm,
          counterpartyTin: p.Buyer.TIN,
          particulars: `Debit Memo (${p.RefEisUniqueId ?? ''}) via ${params.sourceSystem}`,
          lines,
        }),
      );
      return entries;
    }

    // const lines: JournalLineDraft[] = [
    //   makeLine(params.isPaid ? '1010' : '1110', totalDueCents, 0),
    // ];
    const useCrjClearing = params.isPaid && p.SystemType === 'POS';
    const lines: JournalLineDraft[] = [
      makeLine(
        params.isPaid && !useCrjClearing ? '1010' : '1110',
        totalDueCents,
        0,
      ),
    ];
    if (cwtCents > 0) lines.push(makeLine('1150', cwtCents, 0));
    if (discountCents > 0) lines.push(makeLine('4050', discountCents, 0));
    if (grossCents + chargesCents > 0) {
      lines.push(makeLine(revenueAcct, 0, grossCents + chargesCents));
    }
    if (vatCents > 0) lines.push(makeLine('2110', 0, vatCents));

    entries.push(
      buildEntry({
        bookType: 'SJ',
        entryDate,
        referenceNo: p.CompInvoiceId,
        eisUniqueId: p.EisUniqueId,
        counterpartyName: p.Buyer.RegNm,
        counterpartyTin: p.Buyer.TIN,
        particulars: `BIR DocType ${p.DocType} (${p.TransClass}) via ${params.sourceSystem}`,
        lines,
      }),
    );

    if (useCrjClearing) {
      entries.push(
        buildEntry({
          bookType: 'CRJ',
          entryDate,
          referenceNo: `OR-${p.CompInvoiceId}`,
          eisUniqueId: p.EisUniqueId,
          counterpartyName: p.Buyer.RegNm,
          counterpartyTin: p.Buyer.TIN,
          particulars: `Cash Receipt for POS Invoice ${p.CompInvoiceId}`,
          lines: [
            makeLine('1010', totalDueCents, 0),
            // makeLine('1010', 0, totalDueCents),
            makeLine('1110', 0, totalDueCents),
          ],
        }),
      );
    }

    return entries;
  }

  // Gene - Dec, 23, 2026: post Purchase Credit Memo (DocType 03) as a balanced GJ reversal
  // Gene - Dec, 30, 2026: route FWT lines to 2130 and EWT lines to 2120
  const splitWht = splitPurchaseWithholdingCents(p);
  if (p.DocType === '03') {
    /*
    const revLines: JournalLineDraft[] = [
      makeLine(params.isPaid ? '1010' : '2010', totalDueCents, 0),
    ];
    if (cwtCents > 0) revLines.push(makeLine('2120', cwtCents, 0));
    if (netSalesCents + chargesCents > 0) {
      revLines.push(makeLine('5010', 0, netSalesCents + chargesCents));
    }
    if (vatCents > 0) revLines.push(makeLine('1160', 0, vatCents));
    */
    const revLines: JournalLineDraft[] = [
      line(params.isPaid ? '1010' : '2010', totalDueCents, 0),
    ];
    if (splitWht.ewtCents > 0) revLines.push(line('2120', splitWht.ewtCents, 0));
    if (splitWht.fwtCents > 0) revLines.push(line('2130', splitWht.fwtCents, 0));
    if (netSalesCents + chargesCents > 0) {
      revLines.push(line('5010', 0, netSalesCents + chargesCents));
    }
    if (vatCents > 0) revLines.push(line('1160', 0, vatCents));

    entries.push(
      buildEntry({
        bookType: 'GJ',
        entryDate,
        referenceNo: p.CompInvoiceId,
        eisUniqueId: p.EisUniqueId,
        counterpartyName: p.Seller.RegNm,
        counterpartyTin: p.Seller.TIN,
        particulars: `Purchase Credit Memo (${p.RefEisUniqueId ?? ''}) via ${params.sourceSystem}`,
        lines: revLines,
      }),
    );
    return entries;
  }

  /*
  const lines: JournalLineDraft[] = [
    makeLine('5010', netSalesCents + chargesCents, 0),
  ];
  if (vatCents > 0) lines.push(makeLine('1160', vatCents, 0));
  if (cwtCents > 0) lines.push(makeLine('2120', 0, cwtCents));
  lines.push(makeLine(params.isPaid ? '1010' : '2010', 0, totalDueCents));
  */
  const lines: JournalLineDraft[] = [
    line('5010', netSalesCents + chargesCents, 0),
  ];
  if (vatCents > 0) lines.push(line('1160', vatCents, 0));
  if (splitWht.ewtCents > 0) lines.push(line('2120', 0, splitWht.ewtCents));
  if (splitWht.fwtCents > 0) lines.push(line('2130', 0, splitWht.fwtCents));
  lines.push(line(params.isPaid ? '1010' : '2010', 0, totalDueCents));

  entries.push(
    buildEntry({
      bookType: params.isPaid ? 'CDJ' : 'PJ',
      entryDate,
      referenceNo: p.CompInvoiceId,
      eisUniqueId: p.EisUniqueId,
      counterpartyName: p.Seller.RegNm,
      counterpartyTin: p.Seller.TIN,
      particulars: `Purchase / Expense Bill via ${params.sourceSystem}`,
      lines,
    }),
  );

  return entries;
}

// Gene - Dec, 25, 2026: build balanced GJ reversals when a queued invoice is permanently rejected on retry
export function createReversalJournalEntriesForRejectedInvoice(params: {
  direction: string;
  isPaid: boolean;
  sourceSystem: string;
  payload: BirEisPayloadV201;
  ackCode: string;
}): CasJournalEntryDraft[] {
  const originals = createJournalEntriesForInvoice(params);
  return originals.map((orig) =>
    buildEntry({
      bookType: 'GJ',
      entryDate: orig.entryDate,
      referenceNo: `REV-${orig.referenceNo}`,
      eisUniqueId: orig.eisUniqueId,
      counterpartyName: orig.counterpartyName,
      counterpartyTin: orig.counterpartyTin,
      particulars: `Auto-reversal for BIR retry rejection (${params.ackCode}) of ${orig.referenceNo}`,
      lines: orig.lines.map((ln) => ({
        accountCode: ln.accountCode,
        accountName: ln.accountName,
        debit: ln.credit,
        credit: ln.debit,
      })),
    }),
  );
}
