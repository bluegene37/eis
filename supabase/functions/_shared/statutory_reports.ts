// Gene - Nov, 24, 2026: BIR Statutory Report Generators (RELIEF SLSP, SAWT, QAP 1601-EQ, Form 2307)
// with exact centavo totals and HTML-escaped printable certificates.
import {
  type BirAddress,
  birAtcCatalog,
  type BirEisPayloadV201,
  fromCents,
  round2,
  toCents,
} from './bir_tax.ts';
// Gene - Dec, 25, 2026: use centavo_math helpers for Form 2550Q and Form 1601-EQ summaries
import { fromCentavos, toCentavos } from './centavo_math.ts';

export interface StatutoryTaxpayerInfo {
  tin: string;
  registered_name: string;
  business_name: string;
  head_office_address?: BirAddress | null;
  // Gene - Dec, 23, 2026: carry taxpayer RDO code for BIR .DAT headers
  rdo_code?: string | null;
}

export interface StatutoryInvoiceRow {
  direction: string;
  payload: BirEisPayloadV201;
  status?: string | null;
}

function escapeHtml(text: string): string {
  return text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

// Gene - Dec, 5, 2026: prefix leading spreadsheet formula characters to block CSV injection
function sanitizeCsvCell(value: string): string {
  const clean = value.replaceAll('"', '').replace(/[\r\n]+/g, ' ').trim();
  if (/^[=+\-@\t]/.test(clean)) {
    return `'${clean}`;
  }
  return clean;
}

// Gene - Dec, 23, 2026: strip line breaks and quotes from .DAT text fields and support period filtering
function sanitizeDatField(value: string): string {
  return value.replaceAll('"', '').replace(/[\r\n]+/g, ' ').trim();
}

function matchesFiscalPeriod(issueDtm: string, period: string): boolean {
  const clean = period.trim().toUpperCase();
  const ym = issueDtm.slice(0, 7).replace('-', '');
  if (/^\d{6}$/.test(clean)) return ym === clean;
  const qMatch = /^(\d{4})Q([1-4])$/.exec(clean);
  if (qMatch && ym.length === 6) {
    const year = qMatch[1];
    const q = Number(qMatch[2]);
    const month = Number(ym.slice(4, 6));
    return ym.slice(0, 4) === year && month >= (q - 1) * 3 + 1 && month <= q * 3;
  }
  return true;
}

export function generateSlspReport(
  taxpayer: StatutoryTaxpayerInfo,
  records: StatutoryInvoiceRow[],
  kind: 'SALES' | 'PURCHASES' | string,
  fiscalPeriod: string,
  options?: { filterByPeriod?: boolean },
): Record<string, unknown> {
  // const filtered = records.filter((r) =>
  //   kind === 'SALES' ? r.direction === 'SALES' : r.direction === 'PURCHASE',
  // );
  const filterByPeriod = options?.filterByPeriod === true;
  const filtered = records.filter((r) => {
    if (r.status === 'REJECTED') return false;
    const matchDir =
      kind === 'SALES' ? r.direction === 'SALES' : r.direction === 'PURCHASE';
    if (!matchDir) return false;
    if (filterByPeriod && !matchesFiscalPeriod(r.payload.IssueDtm, fiscalPeriod)) {
      return false;
    }
    return true;
  });
  const headOffice = taxpayer.head_office_address ?? null;
  const rdoCode = sanitizeDatField(taxpayer.rdo_code ?? '044') || '044';
  // Gene - Dec, 24, 2026: strip line breaks and unsafe chars from period before writing .DAT headers or filenames
  const safePeriod = sanitizeDatField(fiscalPeriod);
  const signFor = (r: StatutoryInvoiceRow) => (r.payload.DocType === '03' ? -1 : 1);

  const totalExempt = fromCents(
    filtered.reduce(
      (s, r) => s + signFor(r) * toCents(r.payload.Summary.VATExemptSales),
      0,
    ),
  );
  const totalZero = fromCents(
    filtered.reduce(
      (s, r) => s + signFor(r) * toCents(r.payload.Summary.ZeroRatedSales),
      0,
    ),
  );
  const totalVatable = fromCents(
    filtered.reduce(
      (s, r) => s + signFor(r) * toCents(r.payload.Summary.VATableSales),
      0,
    ),
  );
  const totalVat = fromCents(
    filtered.reduce(
      (s, r) => s + signFor(r) * toCents(r.payload.Summary.VATAmt),
      0,
    ),
  );

  const headerType = kind === 'SALES' ? 'H,S' : 'H,P';
  const detailType = kind === 'SALES' ? 'D,S' : 'D,P';

  const datLines: string[] = [
    [
      headerType,
      `"${taxpayer.tin}"`,
      `"${sanitizeDatField(taxpayer.registered_name)}"`,
      '""',
      '""',
      '""',
      `"${sanitizeDatField(taxpayer.business_name)}"`,
      `"${sanitizeDatField(`${headOffice?.Street ?? ''} ${headOffice?.Barangay ?? ''}`)}"`,
      `"${sanitizeDatField(`${headOffice?.City ?? ''} ${headOffice?.Province ?? ''}`)}"`,
      totalExempt.toFixed(2),
      totalZero.toFixed(2),
      totalVatable.toFixed(2),
      totalVat.toFixed(2),
      `"${rdoCode}"`,
      // fiscalPeriod,
      safePeriod,
      '12',
    ].join(','),
  ];

  const csvLines: string[] = [
    'TAXABLE_MONTH,TIN,REGISTERED_NAME,ADDRESS,EXEMPT_SALES,ZERO_RATED_SALES,TAXABLE_SALES,OUTPUT_INPUT_VAT,REFERENCE_INVOICE',
  ];

  for (const r of filtered) {
    const p = r.payload;
    const sign = signFor(r);
    const exempt = fromCents(sign * toCents(p.Summary.VATExemptSales));
    const zero = fromCents(sign * toCents(p.Summary.ZeroRatedSales));
    const vatable = fromCents(sign * toCents(p.Summary.VATableSales));
    const vat = fromCents(sign * toCents(p.Summary.VATAmt));
    const partyTin =
      (kind === 'SALES' ? p.Buyer.TIN : p.Seller.TIN) ?? '000000000';
    const partyName = kind === 'SALES' ? p.Buyer.RegNm : p.Seller.RegNm;
    const partyAddrObj = kind === 'SALES' ? p.Buyer.Address : p.Seller.Address;
    const addr = partyAddrObj
      ? `${partyAddrObj.Street} ${partyAddrObj.City}`.trim()
      : 'PHILIPPINES';

    datLines.push(
      [
        detailType,
        `"${partyTin}"`,
        `"${sanitizeDatField(partyName)}"`,
        '""',
        '""',
        '""',
        `"${sanitizeDatField(addr)}"`,
        '""',
        exempt.toFixed(2),
        zero.toFixed(2),
        vatable.toFixed(2),
        vat.toFixed(2),
        `"${taxpayer.tin}"`,
        `${p.IssueDtm.slice(0, 7).replace(/-/g, '')}01`,
      ].join(','),
    );

    csvLines.push(
      [
        p.IssueDtm.slice(0, 7),
        partyTin,
        `"${sanitizeCsvCell(partyName)}"`,
        `"${sanitizeCsvCell(addr)}"`,
        exempt.toFixed(2),
        zero.toFixed(2),
        vatable.toFixed(2),
        vat.toFixed(2),
        `"${sanitizeCsvCell(p.CompInvoiceId)}"`,
      ].join(','),
    );
  }

  return {
    // filename: `${taxpayer.tin}${kind === 'SALES' ? 'S' : 'P'}${fiscalPeriod}.DAT`,
    filename: `${taxpayer.tin}${kind === 'SALES' ? 'S' : 'P'}${safePeriod}.DAT`,
    datContent: datLines.join('\n'),
    csvContent: csvLines.join('\n'),
    rowCount: filtered.length,
  };
}

export function generateWithholdingDatReport(
  taxpayer: StatutoryTaxpayerInfo,
  records: StatutoryInvoiceRow[],
  reportKind: 'SAWT' | 'QAP' | string,
  periodQuarter: string,
  options?: { filterByPeriod?: boolean },
): Record<string, unknown> {
  // const applicable = records.filter((r) => {
  //   if (r.payload.Summary.WithholdingTaxAmt <= 0) return false;
  //   return reportKind === 'SAWT'
  //     ? r.direction === 'SALES'
  //     : r.direction === 'PURCHASE';
  // });
  const filterByPeriod = options?.filterByPeriod === true;
  const rdoCode = sanitizeDatField(taxpayer.rdo_code ?? '044') || '044';
  // Gene - Dec, 24, 2026: sanitize quarter string before writing .DAT rows or filenames
  const safeQuarter = sanitizeDatField(periodQuarter);
  const applicable = records.filter((r) => {
    if (r.status === 'REJECTED') return false;
    if (r.payload.Summary.WithholdingTaxAmt <= 0) return false;
    const matchDir =
      reportKind === 'SAWT'
        ? r.direction === 'SALES'
        : r.direction === 'PURCHASE';
    if (!matchDir) return false;
    if (
      filterByPeriod &&
      !matchesFiscalPeriod(r.payload.IssueDtm, periodQuarter)
    ) {
      return false;
    }
    return true;
  });

  const formCode = reportKind === 'SAWT' ? '1702Q' : '1601EQ';
  const headerCode = reportKind === 'SAWT' ? 'HSAWT' : 'HQAP';
  const detailCode = reportKind === 'SAWT' ? 'DSAWT' : 'DQAP';

  const datLines: string[] = [
    [
      headerCode,
      `H${formCode}`,
      taxpayer.tin,
      '0000',
      `"${sanitizeDatField(taxpayer.registered_name)}"`,
      // periodQuarter,
      safeQuarter,
      `"${rdoCode}"`,
    ].join(','),
  ];

  const csvLines: string[] = [
    'SEQ,COUNTERPARTY_TIN,BRANCH_CD,REGISTERED_NAME,ATC_CODE,TAX_BASE,TAX_RATE_PCT,TAX_WITHHELD,INVOICE_NO',
  ];

  // Gene - Dec, 23, 2026: group withholding rows by per-line ATC code and negate Credit Memos
  let seq = 0;
  let totalBaseCents = 0;
  let totalTaxWithheldCents = 0;

  for (const rec of applicable) {
    const p = rec.payload;
    const sign = p.DocType === '03' ? -1 : 1;
    const partyTin =
      (reportKind === 'SAWT' ? p.Buyer.TIN : p.Seller.TIN) ?? '000000000';
    const partyBranch =
      (reportKind === 'SAWT' ? p.Buyer.BranchCd : p.Seller.BranchCd) ?? '0000';
    const partyName = reportKind === 'SAWT' ? p.Buyer.RegNm : p.Seller.RegNm;

    const byAtc = new Map<
      string,
      { baseCents: number; withheldCents: number; ratePct: number }
    >();
    const cwtItems = p.ItemList.filter((i) => i.CwtAmt > 0);
    if (cwtItems.length > 0) {
      for (const item of cwtItems) {
        const atc = (item.AtcCode ?? 'WC160').toUpperCase();
        const prev = byAtc.get(atc) ?? {
          baseCents: 0,
          withheldCents: 0,
          ratePct: round2((item.CwtRate ?? 0.02) * 100),
        };
        byAtc.set(atc, {
          baseCents: prev.baseCents + sign * toCents(item.NetSales),
          withheldCents: prev.withheldCents + sign * toCents(item.CwtAmt),
          ratePct: prev.ratePct,
        });
      }
    } else {
      const atcItem = p.ItemList.find((i) => i.AtcCode != null);
      const atc = (atcItem?.AtcCode ?? 'WC160').toUpperCase();
      byAtc.set(atc, {
        baseCents: sign * toCents(p.Summary.NetSales),
        withheldCents: sign * toCents(p.Summary.WithholdingTaxAmt),
        ratePct: round2((atcItem?.CwtRate ?? 0.02) * 100),
      });
    }

    for (const [atc, grp] of byAtc.entries()) {
      seq += 1;
      totalBaseCents += grp.baseCents;
      totalTaxWithheldCents += grp.withheldCents;
      const base = fromCents(grp.baseCents);
      const withheld = fromCents(grp.withheldCents);

      datLines.push(
        [
          detailCode,
          `D${formCode}`,
          seq,
          partyTin,
          partyBranch,
          `"${sanitizeDatField(partyName)}"`,
          // periodQuarter,
          safeQuarter,
          atc,
          base.toFixed(2),
          grp.ratePct.toFixed(2),
          withheld.toFixed(2),
        ].join(','),
      );

      csvLines.push(
        [
          seq,
          partyTin,
          partyBranch,
          `"${sanitizeCsvCell(partyName)}"`,
          atc,
          base.toFixed(2),
          grp.ratePct.toFixed(2),
          withheld.toFixed(2),
          `"${sanitizeCsvCell(p.CompInvoiceId)}"`,
        ].join(','),
      );
    }
  }

  const totalBase = fromCents(totalBaseCents);
  const totalTaxWithheld = fromCents(totalTaxWithheldCents);

  datLines.push(
    [
      reportKind === 'SAWT' ? 'CSAWT' : 'CQAP',
      `C${formCode}`,
      taxpayer.tin,
      '0000',
      // periodQuarter,
      safeQuarter,
      totalBase.toFixed(2),
      totalTaxWithheld.toFixed(2),
    ].join(','),
  );

  return {
    // filename: `${taxpayer.tin}0000${periodQuarter}${formCode}.DAT`,
    filename: `${taxpayer.tin}0000${safeQuarter}${formCode}.DAT`,
    datContent: datLines.join('\n'),
    csvContent: csvLines.join('\n'),
    rowCount: seq,
  };
}

export function generateBirForm2307(
  p: BirEisPayloadV201,
): Record<string, unknown> {
  const issueDate = new Date(p.IssueDtm);
  const year = issueDate.getFullYear();
  const quarterIndex = Math.floor(issueDate.getMonth() / 3);
  const startMonth = quarterIndex * 3 + 1;
  const monthInQuarter = (issueDate.getMonth() % 3) + 1;

  const periodFrom = `${year}-${startMonth.toString().padStart(2, '0')}-01`;
  const endMonth = startMonth + 2;
  const lastDay = endMonth === 6 || endMonth === 9 ? '30' : '31';
  const periodTo = `${year}-${endMonth.toString().padStart(2, '0')}-${lastDay}`;

  const lines = p.ItemList.filter((i) => i.CwtAmt > 0).map((item) => ({
    atcCode: item.AtcCode ?? 'WC160',
    description: item.ItemNm,
    month1Base: monthInQuarter === 1 ? item.NetSales : 0,
    month2Base: monthInQuarter === 2 ? item.NetSales : 0,
    month3Base: monthInQuarter === 3 ? item.NetSales : 0,
    totalIncomePayment: item.NetSales,
    taxRatePct: round2(item.CwtRate * 100),
    taxWithheld: item.CwtAmt,
  }));

  const payeeAddr = `${p.Seller.Address.Street}, ${p.Seller.Address.City}, ${p.Seller.Address.Province}`;
  const payorAddr = p.Buyer.Address
    ? `${p.Buyer.Address.Street}, ${p.Buyer.Address.City}, ${p.Buyer.Address.Province}`
    : 'Metro Manila, Philippines';

  const rowsHtml = lines
    .map(
      (l) =>
        `<tr><td>${escapeHtml(String(l.atcCode))}</td><td>${escapeHtml(String(l.description))}</td>` +
        `<td>${Number(l.totalIncomePayment).toFixed(2)}</td>` +
        `<td>${l.taxRatePct}%</td>` +
        `<td>${Number(l.taxWithheld).toFixed(2)}</td></tr>`,
    )
    .join('');

  const printableHtml =
    `<!DOCTYPE html><html><head><meta charset="utf-8"><title>BIR Form 2307 - ${escapeHtml(p.CompInvoiceId)}</title>` +
    '<style>body{font-family:Arial,sans-serif;font-size:12px;margin:24px;}table{width:100%;border-collapse:collapse;margin-top:12px;}th,td{border:1px solid #333;padding:6px;text-align:left;}th{background:#f1f5f9;}</style></head>' +
    '<body><h2>BIR Form No. 2307 - Certificate of Creditable Tax Withheld at Source</h2>' +
    `<p><strong>Period:</strong> ${escapeHtml(periodFrom)} to ${escapeHtml(periodTo)} | <strong>Invoice:</strong> ${escapeHtml(p.CompInvoiceId)} | <strong>EisUniqueId:</strong> ${escapeHtml(p.EisUniqueId)}</p>` +
    `<p><strong>Payee:</strong> ${escapeHtml(p.Seller.RegNm)} (TIN: ${escapeHtml(p.Seller.TIN)}-${escapeHtml(p.Seller.BranchCd)})</p>` +
    `<p><strong>Payor (Withholding Agent):</strong> ${escapeHtml(p.Buyer.RegNm)} (TIN: ${escapeHtml(p.Buyer.TIN ?? '000000000')}-${escapeHtml(p.Buyer.BranchCd ?? '0000')})</p>` +
    '<table><tr><th>ATC</th><th>Income Payment Description</th><th>Total Payment (PHP)</th><th>Rate</th><th>Tax Withheld (PHP)</th></tr>' +
    rowsHtml +
    `</table><h3>Total Tax Withheld: PHP ${p.Summary.WithholdingTaxAmt.toFixed(2)}</h3></body></html>`;

  return {
    formTitle:
      'BIR Form No. 2307 - Certificate of Creditable Tax Withheld at Source',
    periodFrom,
    periodTo,
    payee: {
      tin: p.Seller.TIN,
      branchCd: p.Seller.BranchCd,
      name: p.Seller.RegNm,
      address: payeeAddr,
    },
    payor: {
      tin: p.Buyer.TIN ?? '000000000',
      branchCd: p.Buyer.BranchCd ?? '0000',
      name: p.Buyer.RegNm,
      address: payorAddr,
    },
    referenceInvoice: p.CompInvoiceId,
    eisUniqueId: p.EisUniqueId,
    lines,
    totalTaxWithheld: p.Summary.WithholdingTaxAmt,
    printableHtml,
  };
}

// Gene - Dec, 25, 2026: add BIR Form 2550Q Quarterly VAT Return generator
export function generateForm2550qReport(
  taxpayer: StatutoryTaxpayerInfo,
  invoices: StatutoryInvoiceRow[],
  period: string,
  options?: { filterByPeriod?: boolean },
): Record<string, unknown> {
  const filterByPeriod = options?.filterByPeriod === true;
  const safePeriod = sanitizeDatField(period);
  const rdoCode = sanitizeDatField(taxpayer.rdo_code ?? '044') || '044';

  const included = invoices.filter((r) => {
    if (r.status === 'REJECTED') return false;
    if (filterByPeriod && !matchesFiscalPeriod(r.payload.IssueDtm, period)) {
      return false;
    }
    return true;
  });

  let vatableSalesCents = 0;
  let governmentSalesCents = 0;
  let zeroRatedSalesCents = 0;
  let exemptSalesCents = 0;
  let outputVatCents = 0;
  let domesticPurchasesCents = 0;
  let inputVatCents = 0;

  for (const r of included) {
    const p = r.payload;
    const sign = p.DocType === '03' ? -1 : 1;
    if (r.direction === 'SALES') {
      const cat = String(p.Buyer.BuyerCategory ?? 'REGULAR').toUpperCase();
      const vatable = sign * toCentavos(p.Summary.VATableSales);
      if (cat === 'GOVERNMENT' || cat === 'GOVT') {
        governmentSalesCents += vatable;
      } else {
        vatableSalesCents += vatable;
      }
      zeroRatedSalesCents += sign * toCentavos(p.Summary.ZeroRatedSales);
      exemptSalesCents += sign * toCentavos(p.Summary.VATExemptSales);
      outputVatCents += sign * toCentavos(p.Summary.VATAmt);
    } else if (r.direction === 'PURCHASE') {
      domesticPurchasesCents += sign * toCentavos(p.Summary.VATableSales);
      inputVatCents += sign * toCentavos(p.Summary.VATAmt);
    }
  }

  const totalSalesCents =
    vatableSalesCents +
    governmentSalesCents +
    zeroRatedSalesCents +
    exemptSalesCents;
  const netVatPayableCents = outputVatCents - inputVatCents;

  const vatableSales = fromCentavos(vatableSalesCents);
  const governmentSales = fromCentavos(governmentSalesCents);
  const zeroRatedSales = fromCentavos(zeroRatedSalesCents);
  const exemptSales = fromCentavos(exemptSalesCents);
  const totalSales = fromCentavos(totalSalesCents);
  const outputVat = fromCentavos(outputVatCents);
  const domesticPurchases = fromCentavos(domesticPurchasesCents);
  const inputVat = fromCentavos(inputVatCents);
  const netVatPayable = fromCentavos(netVatPayableCents);
  const vatPayable = netVatPayableCents >= 0 ? netVatPayable : 0;
  const excessInputVat =
    netVatPayableCents < 0 ? fromCentavos(-netVatPayableCents) : 0;

  const csvRows = [
    'LINE_ITEM,DESCRIPTION,TAX_BASE_PHP,VAT_AMOUNT_PHP',
    `15A,"Vatable Sales/Receipts - Private",${vatableSales.toFixed(2)},${outputVat.toFixed(2)}`,
    `15B,"Sales to Government",${governmentSales.toFixed(2)},0.00`,
    `16,"Zero-Rated Sales/Receipts",${zeroRatedSales.toFixed(2)},0.00`,
    `17,"Exempt Sales/Receipts",${exemptSales.toFixed(2)},0.00`,
    `18,"Total Sales/Receipts and Output Tax Due",${totalSales.toFixed(2)},${outputVat.toFixed(2)}`,
    `21,"Domestic Purchases of Goods and Services",${domesticPurchases.toFixed(2)},${inputVat.toFixed(2)}`,
    `25,"Net VAT Payable / (Excess Input Tax)",0.00,${netVatPayable.toFixed(2)}`,
  ];

  const printableHtml =
    `<!DOCTYPE html><html><head><meta charset="utf-8"><title>BIR Form 2550Q - ${escapeHtml(safePeriod)}</title>` +
    '<style>body{font-family:Arial,sans-serif;font-size:12px;margin:24px;}table{width:100%;border-collapse:collapse;margin-top:12px;}th,td{border:1px solid #333;padding:6px;text-align:left;}th{background:#f1f5f9;}td.num{text-align:right;}</style></head>' +
    '<body><h2>BIR Form No. 2550Q - Quarterly Value-Added Tax Return</h2>' +
    `<p><strong>Taxable Period:</strong> ${escapeHtml(safePeriod)} | <strong>RDO:</strong> ${escapeHtml(rdoCode)}</p>` +
    `<p><strong>Taxpayer:</strong> ${escapeHtml(taxpayer.registered_name)} (TIN: ${escapeHtml(taxpayer.tin)}-0000)</p>` +
    '<table><tr><th>Line</th><th>Description</th><th>Tax Base (PHP)</th><th>VAT (PHP)</th></tr>' +
    `<tr><td>15A</td><td>Vatable Sales - Private</td><td class="num">${vatableSales.toFixed(2)}</td><td class="num">${outputVat.toFixed(2)}</td></tr>` +
    `<tr><td>15B</td><td>Sales to Government</td><td class="num">${governmentSales.toFixed(2)}</td><td class="num">0.00</td></tr>` +
    `<tr><td>16</td><td>Zero-Rated Sales</td><td class="num">${zeroRatedSales.toFixed(2)}</td><td class="num">0.00</td></tr>` +
    `<tr><td>17</td><td>VAT-Exempt Sales</td><td class="num">${exemptSales.toFixed(2)}</td><td class="num">0.00</td></tr>` +
    `<tr><td>18</td><td>Total Sales and Output VAT</td><td class="num">${totalSales.toFixed(2)}</td><td class="num">${outputVat.toFixed(2)}</td></tr>` +
    `<tr><td>21</td><td>Domestic Purchases and Input VAT</td><td class="num">${domesticPurchases.toFixed(2)}</td><td class="num">${inputVat.toFixed(2)}</td></tr>` +
    `<tr><td>25</td><td>${netVatPayableCents >= 0 ? 'Net VAT Payable' : 'Excess Input VAT'}</td><td class="num">-</td><td class="num">${Math.abs(netVatPayable).toFixed(2)}</td></tr>` +
    '</table></body></html>';

  return {
    formTitle: 'BIR Form No. 2550Q - Quarterly Value-Added Tax Return',
    filename: `${taxpayer.tin}-2550Q-${safePeriod}.csv`,
    period: safePeriod,
    tin: taxpayer.tin,
    registeredName: taxpayer.registered_name,
    businessName: taxpayer.business_name,
    rdoCode,
    vatableSales,
    governmentSales,
    zeroRatedSales,
    exemptSales,
    totalSales,
    outputVat,
    domesticPurchases,
    inputVat,
    netVatPayable,
    vatPayable,
    excessInputVat,
    rowCount: included.length,
    csvContent: csvRows.join('\n'),
    printableHtml,
  };
}

// Gene - Dec, 25, 2026: add BIR Form 1601-EQ Quarterly EWT summary grouped by ATC matching QAP
export function generateForm1601eqReport(
  taxpayer: StatutoryTaxpayerInfo,
  invoices: StatutoryInvoiceRow[],
  period: string,
  options?: { filterByPeriod?: boolean },
): Record<string, unknown> {
  const filterByPeriod = options?.filterByPeriod === true;
  const safePeriod = sanitizeDatField(period);
  const rdoCode = sanitizeDatField(taxpayer.rdo_code ?? '044') || '044';

  const applicable = invoices.filter((r) => {
    if (r.status === 'REJECTED') return false;
    if (r.direction !== 'PURCHASE') return false;
    if (r.payload.Summary.WithholdingTaxAmt <= 0) return false;
    if (filterByPeriod && !matchesFiscalPeriod(r.payload.IssueDtm, period)) {
      return false;
    }
    return true;
  });

  const grouped = new Map<
    string,
    {
      atcCode: string;
      description: string;
      taxRatePct: number;
      taxBaseCents: number;
      taxWithheldCents: number;
      transactionCount: number;
    }
  >();

  for (const rec of applicable) {
    const p = rec.payload;
    const sign = p.DocType === '03' ? -1 : 1;
    const cwtItems = p.ItemList.filter((i) => i.CwtAmt > 0);
    const seenAtcsInInvoice = new Set<string>();

    if (cwtItems.length > 0) {
      for (const item of cwtItems) {
        const atc = (item.AtcCode ?? 'WC160').toUpperCase();
        const catalogDef = birAtcCatalog[atc];
        const prev = grouped.get(atc) ?? {
          atcCode: atc,
          description:
            catalogDef?.description ?? `Expanded Withholding (${atc})`,
          taxRatePct: round2((item.CwtRate ?? catalogDef?.rate ?? 0.02) * 100),
          taxBaseCents: 0,
          taxWithheldCents: 0,
          transactionCount: 0,
        };
        prev.taxBaseCents += sign * toCentavos(item.NetSales);
        prev.taxWithheldCents += sign * toCentavos(item.CwtAmt);
        if (!seenAtcsInInvoice.has(atc)) {
          prev.transactionCount += 1;
          seenAtcsInInvoice.add(atc);
        }
        grouped.set(atc, prev);
      }
    } else {
      const atcItem = p.ItemList.find((i) => i.AtcCode != null);
      const atc = (atcItem?.AtcCode ?? 'WC160').toUpperCase();
      const catalogDef = birAtcCatalog[atc];
      const prev = grouped.get(atc) ?? {
        atcCode: atc,
        description:
          catalogDef?.description ?? `Expanded Withholding (${atc})`,
        taxRatePct: round2((atcItem?.CwtRate ?? catalogDef?.rate ?? 0.02) * 100),
        taxBaseCents: 0,
        taxWithheldCents: 0,
        transactionCount: 0,
      };
      prev.taxBaseCents += sign * toCentavos(p.Summary.NetSales);
      prev.taxWithheldCents += sign * toCentavos(p.Summary.WithholdingTaxAmt);
      prev.transactionCount += 1;
      grouped.set(atc, prev);
    }
  }

  const atcSummary = Array.from(grouped.values())
    .sort((a, b) => a.atcCode.localeCompare(b.atcCode))
    .map((g) => ({
      atcCode: g.atcCode,
      description: g.description,
      taxRatePct: g.taxRatePct,
      taxBase: fromCentavos(g.taxBaseCents),
      taxWithheld: fromCentavos(g.taxWithheldCents),
      transactionCount: g.transactionCount,
    }));

  const totalTaxBaseCents = Array.from(grouped.values()).reduce(
    (sum, g) => sum + g.taxBaseCents,
    0,
  );
  const totalTaxWithheldCents = Array.from(grouped.values()).reduce(
    (sum, g) => sum + g.taxWithheldCents,
    0,
  );
  const totalTaxBase = fromCentavos(totalTaxBaseCents);
  const totalTaxWithheld = fromCentavos(totalTaxWithheldCents);

  const csvLines = [
    'ATC_CODE,NATURE_OF_INCOME_PAYMENT,TAX_BASE_PHP,TAX_RATE_PCT,TAX_WITHHELD_PHP,TX_COUNT',
    ...atcSummary.map((row) =>
      [
        sanitizeCsvCell(row.atcCode),
        `"${sanitizeCsvCell(row.description)}"`,
        row.taxBase.toFixed(2),
        row.taxRatePct.toFixed(2),
        row.taxWithheld.toFixed(2),
        row.transactionCount,
      ].join(',')
    ),
  ];

  const rowsHtml = atcSummary
    .map(
      (row) =>
        `<tr><td>${escapeHtml(row.atcCode)}</td><td>${escapeHtml(row.description)}</td>` +
        `<td class="num">${row.taxBase.toFixed(2)}</td><td class="num">${row.taxRatePct.toFixed(2)}%</td>` +
        `<td class="num">${row.taxWithheld.toFixed(2)}</td><td class="num">${row.transactionCount}</td></tr>`,
    )
    .join('');

  const printableHtml =
    `<!DOCTYPE html><html><head><meta charset="utf-8"><title>BIR Form 1601-EQ - ${escapeHtml(safePeriod)}</title>` +
    '<style>body{font-family:Arial,sans-serif;font-size:12px;margin:24px;}table{width:100%;border-collapse:collapse;margin-top:12px;}th,td{border:1px solid #333;padding:6px;text-align:left;}th{background:#f1f5f9;}td.num{text-align:right;}</style></head>' +
    '<body><h2>BIR Form No. 1601-EQ - Quarterly Remittance Return of Creditable Income Taxes Withheld (Expanded)</h2>' +
    `<p><strong>Period:</strong> ${escapeHtml(safePeriod)} | <strong>RDO:</strong> ${escapeHtml(rdoCode)}</p>` +
    `<p><strong>Withholding Agent:</strong> ${escapeHtml(taxpayer.registered_name)} (TIN: ${escapeHtml(taxpayer.tin)}-0000)</p>` +
    '<table><tr><th>ATC</th><th>Nature of Income Payment</th><th>Tax Base (PHP)</th><th>Rate</th><th>Tax Withheld (PHP)</th><th>Count</th></tr>' +
    rowsHtml +
    `</table><h3>Total Tax Base: PHP ${totalTaxBase.toFixed(2)} | Total Tax Withheld: PHP ${totalTaxWithheld.toFixed(2)}</h3></body></html>`;

  return {
    formTitle:
      'BIR Form No. 1601-EQ - Quarterly Remittance Return of Creditable Income Taxes Withheld (Expanded)',
    filename: `${taxpayer.tin}-1601EQ-${safePeriod}.csv`,
    period: safePeriod,
    tin: taxpayer.tin,
    registeredName: taxpayer.registered_name,
    businessName: taxpayer.business_name,
    rdoCode,
    atcSummary,
    totalTaxBase,
    totalTaxWithheld,
    rowCount: applicable.length,
    csvContent: csvLines.join('\n'),
    printableHtml,
  };
}
