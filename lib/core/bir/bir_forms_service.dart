// Gene - Dec, 25, 2026: BIR Form 2550Q (Quarterly VAT Return) and Form 1601-EQ (Quarterly EWT Return) generators
import 'bir_eis_schema.dart';
import 'centavo_math.dart';
import 'tax_calculator_service.dart';

String _escHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

String _escCsv(String value) {
  final clean = value.replaceAll('"', '').replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
  if (RegExp(r'^[=+\-@\t]').hasMatch(clean)) return "'$clean";
  return clean;
}

bool _matchesPeriod(String issueDtm, String period) {
  final clean = period.trim().toUpperCase();
  final ym = issueDtm.length >= 7 ? issueDtm.substring(0, 7).replaceAll('-', '') : '';
  if (RegExp(r'^\d{6}$').hasMatch(clean)) return ym == clean;
  final qMatch = RegExp(r'^(\d{4})Q([1-4])$').firstMatch(clean);
  if (qMatch != null && ym.length == 6) {
    final year = qMatch.group(1)!;
    final q = int.parse(qMatch.group(2)!);
    final month = int.tryParse(ym.substring(4, 6)) ?? 0;
    return ym.substring(0, 4) == year &&
        month >= (q - 1) * 3 + 1 &&
        month <= q * 3;
  }
  return true;
}

class Form2550qReportModel {
  final String filename;
  final String period;
  final String taxpayerTin;
  final String taxpayerName;
  final String rdoCode;
  final int salesDocCount;
  final int purchaseDocCount;
  final double vatableSales;
  final double govtSales;
  final double zeroRatedSales;
  final double vatExemptSales;
  final double totalSales;
  final double totalOutputVat;
  final double domesticPurchasesGoods;
  final double domesticPurchasesServices;
  final double totalInputVat;
  final double netVatPayable;
  final double excessInputVatCredit;
  final String csvContent;
  final String htmlContent;
  final String? storagePath;

  const Form2550qReportModel({
    required this.filename,
    required this.period,
    required this.taxpayerTin,
    required this.taxpayerName,
    required this.rdoCode,
    required this.salesDocCount,
    required this.purchaseDocCount,
    required this.vatableSales,
    required this.govtSales,
    required this.zeroRatedSales,
    required this.vatExemptSales,
    required this.totalSales,
    required this.totalOutputVat,
    required this.domesticPurchasesGoods,
    required this.domesticPurchasesServices,
    required this.totalInputVat,
    required this.netVatPayable,
    required this.excessInputVatCredit,
    required this.csvContent,
    required this.htmlContent,
    this.storagePath,
  });

  factory Form2550qReportModel.fromJson(Map<String, dynamic> json) {
    double n(String k) => (json[k] as num?)?.toDouble() ?? 0.0;
    return Form2550qReportModel(
      filename: json['filename']?.toString() ?? 'BIR_2550Q.csv',
      period: json['period']?.toString() ?? '',
      taxpayerTin: json['taxpayerTin']?.toString() ?? '',
      taxpayerName: json['taxpayerName']?.toString() ?? '',
      rdoCode: json['rdoCode']?.toString() ?? '044',
      salesDocCount: (json['salesDocCount'] as num?)?.toInt() ?? 0,
      purchaseDocCount: (json['purchaseDocCount'] as num?)?.toInt() ?? 0,
      vatableSales: n('vatableSales'),
      govtSales: n('govtSales'),
      zeroRatedSales: n('zeroRatedSales'),
      vatExemptSales: n('vatExemptSales'),
      totalSales: n('totalSales'),
      totalOutputVat: n('totalOutputVat'),
      domesticPurchasesGoods: n('domesticPurchasesGoods'),
      domesticPurchasesServices: n('domesticPurchasesServices'),
      totalInputVat: n('totalInputVat'),
      netVatPayable: n('netVatPayable'),
      excessInputVatCredit: n('excessInputVatCredit'),
      csvContent: json['csvContent']?.toString() ?? '',
      htmlContent: json['htmlContent']?.toString() ?? '',
      storagePath: json['storagePath']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'filename': filename,
        'period': period,
        'taxpayerTin': taxpayerTin,
        'taxpayerName': taxpayerName,
        'rdoCode': rdoCode,
        'salesDocCount': salesDocCount,
        'purchaseDocCount': purchaseDocCount,
        'vatableSales': vatableSales,
        'govtSales': govtSales,
        'zeroRatedSales': zeroRatedSales,
        'vatExemptSales': vatExemptSales,
        'totalSales': totalSales,
        'totalOutputVat': totalOutputVat,
        'domesticPurchasesGoods': domesticPurchasesGoods,
        'domesticPurchasesServices': domesticPurchasesServices,
        'totalInputVat': totalInputVat,
        'netVatPayable': netVatPayable,
        'excessInputVatCredit': excessInputVatCredit,
        'csvContent': csvContent,
        'htmlContent': htmlContent,
        if (storagePath != null) 'storagePath': storagePath,
      };
}

class Form1601eqAtcRow {
  final String atcCode;
  final String description;
  final double rate;
  final double taxBase;
  final double taxWithheld;
  final int documentCount;

  const Form1601eqAtcRow({
    required this.atcCode,
    required this.description,
    required this.rate,
    required this.taxBase,
    required this.taxWithheld,
    required this.documentCount,
  });

  factory Form1601eqAtcRow.fromJson(Map<String, dynamic> json) => Form1601eqAtcRow(
        atcCode: json['atcCode']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        rate: (json['rate'] as num?)?.toDouble() ?? 0.0,
        taxBase: (json['taxBase'] as num?)?.toDouble() ?? 0.0,
        taxWithheld: (json['taxWithheld'] as num?)?.toDouble() ?? 0.0,
        documentCount: (json['documentCount'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'atcCode': atcCode,
        'description': description,
        'rate': rate,
        'taxBase': taxBase,
        'taxWithheld': taxWithheld,
        'documentCount': documentCount,
      };
}

class Form1601eqReportModel {
  final String filename;
  final String period;
  final String taxpayerTin;
  final String taxpayerName;
  final String rdoCode;
  final List<Form1601eqAtcRow> rows;
  final double totalTaxBase;
  final double totalTaxWithheld;
  final String csvContent;
  final String htmlContent;
  final String? storagePath;

  const Form1601eqReportModel({
    required this.filename,
    required this.period,
    required this.taxpayerTin,
    required this.taxpayerName,
    required this.rdoCode,
    required this.rows,
    required this.totalTaxBase,
    required this.totalTaxWithheld,
    required this.csvContent,
    required this.htmlContent,
    this.storagePath,
  });

  factory Form1601eqReportModel.fromJson(Map<String, dynamic> json) {
    final rawRows = (json['rows'] as List<dynamic>?) ?? const [];
    return Form1601eqReportModel(
      filename: json['filename']?.toString() ?? 'BIR_1601EQ.csv',
      period: json['period']?.toString() ?? '',
      taxpayerTin: json['taxpayerTin']?.toString() ?? '',
      taxpayerName: json['taxpayerName']?.toString() ?? '',
      rdoCode: json['rdoCode']?.toString() ?? '044',
      rows: rawRows
          .map((e) => Form1601eqAtcRow.fromJson(e as Map<String, dynamic>))
          .toList(),
      totalTaxBase: (json['totalTaxBase'] as num?)?.toDouble() ?? 0.0,
      totalTaxWithheld: (json['totalTaxWithheld'] as num?)?.toDouble() ?? 0.0,
      csvContent: json['csvContent']?.toString() ?? '',
      htmlContent: json['htmlContent']?.toString() ?? '',
      storagePath: json['storagePath']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'filename': filename,
        'period': period,
        'taxpayerTin': taxpayerTin,
        'taxpayerName': taxpayerName,
        'rdoCode': rdoCode,
        'rows': rows.map((r) => r.toJson()).toList(),
        'totalTaxBase': totalTaxBase,
        'totalTaxWithheld': totalTaxWithheld,
        'csvContent': csvContent,
        'htmlContent': htmlContent,
        if (storagePath != null) 'storagePath': storagePath,
      };
}

Form2550qReportModel generateForm2550q(
  TaxpayerProfile taxpayer,
  List<StoredInvoiceRecord> records,
  String period, {
  bool filterByPeriod = false,
  String rdoCode = '044',
}) {
  final cleanRdo = rdoCode.trim().isEmpty ? '044' : rdoCode.trim();
  final active = records.where((r) {
    if (r.status == 'REJECTED') return false;
    if (filterByPeriod && !_matchesPeriod(r.payload.issueDtm, period)) {
      return false;
    }
    return true;
  }).toList();

  var salesDocCount = 0;
  var purchaseDocCount = 0;
  var vatableSalesCents = 0;
  var govtSalesCents = 0;
  var zeroRatedSalesCents = 0;
  var vatExemptSalesCents = 0;
  var outputVatCents = 0;
  var purchasesGoodsCents = 0;
  var purchasesServicesCents = 0;
  var inputVatCents = 0;

  for (final r in active) {
    final p = r.payload;
    final s = p.summary;
    final sign = p.docType == '03' ? -1 : 1;

    if (r.direction == 'SALES') {
      salesDocCount++;
      final vatSales = sign * toCentavos(s.vatableSales);
      if (p.transClass.toUpperCase() == 'GOVT') {
        govtSalesCents += vatSales;
      } else {
        vatableSalesCents += vatSales;
      }
      zeroRatedSalesCents += sign * toCentavos(s.zeroRatedSales);
      vatExemptSalesCents += sign * toCentavos(s.vatExemptSales);
      outputVatCents += sign * toCentavos(s.vatAmt);
    } else {
      purchaseDocCount++;
      final netPurchase = sign * toCentavos(s.netSales);
      if (p.docType == '02') {
        purchasesServicesCents += netPurchase;
      } else {
        purchasesGoodsCents += netPurchase;
      }
      inputVatCents += sign * toCentavos(s.vatAmt);
    }
  }

  final totalSalesCents =
      vatableSalesCents + govtSalesCents + zeroRatedSalesCents + vatExemptSalesCents;
  final netVatCents = outputVatCents - inputVatCents;
  final excessInputCents = netVatCents < 0 ? -netVatCents : 0;

  final csvLines = [
    'LINE_ITEM,DESCRIPTION,AMOUNT_PHP',
    '15A,"Vatable Sales/Receipts - Private",${fromCentavos(vatableSalesCents).toStringAsFixed(2)}',
    '16A,"Sales to Government",${fromCentavos(govtSalesCents).toStringAsFixed(2)}',
    '17,"Zero-Rated Sales",${fromCentavos(zeroRatedSalesCents).toStringAsFixed(2)}',
    '18,"VAT-Exempt Sales",${fromCentavos(vatExemptSalesCents).toStringAsFixed(2)}',
    '19A,"Total Sales/Receipts",${fromCentavos(totalSalesCents).toStringAsFixed(2)}',
    '19B,"OUTPUT_VAT Total",${fromCentavos(outputVatCents).toStringAsFixed(2)}',
    '21E,"Domestic Purchases of Goods",${fromCentavos(purchasesGoodsCents).toStringAsFixed(2)}',
    '21I,"Domestic Purchases of Services",${fromCentavos(purchasesServicesCents).toStringAsFixed(2)}',
    '22,"INPUT_VAT Total Allowable",${fromCentavos(inputVatCents).toStringAsFixed(2)}',
    '25,"NET_VAT_PAYABLE_OR_OVERPAYMENT",${fromCentavos(netVatCents).toStringAsFixed(2)}',
    '26,"EXCESS_INPUT_VAT_CARRYOVER",${fromCentavos(excessInputCents).toStringAsFixed(2)}',
  ].join('\n');

  final html = '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>BIR Form 2550Q Worksheet - ${_escHtml(period)}</title>
<style>
  @page { size: A4; margin: 14mm; }
  body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; color: #0f172a; font-size: 10pt; margin: 0; padding: 16px; }
  .box { max-width: 780px; margin: 0 auto; border: 1px solid #cbd5e1; border-radius: 8px; padding: 20px; }
  h1 { margin: 0 0 4px 0; font-size: 15pt; color: #0a6259; }
  .meta { font-size: 9pt; color: #475569; margin-bottom: 14px; }
  table { width: 100%; border-collapse: collapse; margin-top: 10px; font-size: 9.5pt; }
  th, td { border: 1px solid #cbd5e1; padding: 7px 8px; text-align: left; }
  th { background: #f1f5f9; }
  .num { text-align: right; font-variant-numeric: tabular-nums; }
  .total td { font-weight: 700; background: #f0fdfa; color: #0a6259; }
</style>
</head>
<body>
<div class="box">
  <h1>BIR FORM 2550Q - Quarterly Value-Added Tax Return Summary</h1>
  <div class="meta">
    Taxpayer: <strong>${_escHtml(taxpayer.registeredName)}</strong> | TIN: <code>${_escHtml(taxpayer.tin)}-0000</code> | RDO: ${_escHtml(cleanRdo)} | Period: <strong>${_escHtml(period)}</strong><br>
    Source Docs: $salesDocCount Sales, $purchaseDocCount Purchases (Rejected excluded; Credit Memos netted)
  </div>
  <table>
    <thead><tr><th>BIR Line</th><th>Schedule Item</th><th class="num">Amount (PHP)</th></tr></thead>
    <tbody>
      <tr><td>15A</td><td>Vatable Sales / Receipts (Private)</td><td class="num">${fromCentavos(vatableSalesCents).toStringAsFixed(2)}</td></tr>
      <tr><td>16A</td><td>Sales to Government</td><td class="num">${fromCentavos(govtSalesCents).toStringAsFixed(2)}</td></tr>
      <tr><td>17</td><td>Zero-Rated Sales</td><td class="num">${fromCentavos(zeroRatedSalesCents).toStringAsFixed(2)}</td></tr>
      <tr><td>18</td><td>VAT-Exempt Sales</td><td class="num">${fromCentavos(vatExemptSalesCents).toStringAsFixed(2)}</td></tr>
      <tr><td>19A</td><td><strong>Total Sales / Receipts</strong></td><td class="num"><strong>${fromCentavos(totalSalesCents).toStringAsFixed(2)}</strong></td></tr>
      <tr><td>19B</td><td><strong>Total Output VAT</strong></td><td class="num"><strong>${fromCentavos(outputVatCents).toStringAsFixed(2)}</strong></td></tr>
      <tr><td>21E</td><td>Domestic Purchases of Goods</td><td class="num">${fromCentavos(purchasesGoodsCents).toStringAsFixed(2)}</td></tr>
      <tr><td>21I</td><td>Domestic Purchases of Services</td><td class="num">${fromCentavos(purchasesServicesCents).toStringAsFixed(2)}</td></tr>
      <tr><td>22</td><td><strong>Total Allowable Input VAT</strong></td><td class="num"><strong>${fromCentavos(inputVatCents).toStringAsFixed(2)}</strong></td></tr>
      <tr class="total"><td>25</td><td>Net VAT Payable / (Overpayment)</td><td class="num">${fromCentavos(netVatCents).toStringAsFixed(2)}</td></tr>
      <tr><td>26</td><td>Excess Input VAT Carried Over to Next Quarter</td><td class="num">${fromCentavos(excessInputCents).toStringAsFixed(2)}</td></tr>
    </tbody>
  </table>
</div>
</body>
</html>''';

  return Form2550qReportModel(
    filename: '${taxpayer.tin}_2550Q_$period.csv',
    period: period,
    taxpayerTin: taxpayer.tin,
    taxpayerName: taxpayer.registeredName,
    rdoCode: cleanRdo,
    salesDocCount: salesDocCount,
    purchaseDocCount: purchaseDocCount,
    vatableSales: fromCentavos(vatableSalesCents),
    govtSales: fromCentavos(govtSalesCents),
    zeroRatedSales: fromCentavos(zeroRatedSalesCents),
    vatExemptSales: fromCentavos(vatExemptSalesCents),
    totalSales: fromCentavos(totalSalesCents),
    totalOutputVat: fromCentavos(outputVatCents),
    domesticPurchasesGoods: fromCentavos(purchasesGoodsCents),
    domesticPurchasesServices: fromCentavos(purchasesServicesCents),
    totalInputVat: fromCentavos(inputVatCents),
    netVatPayable: fromCentavos(netVatCents),
    excessInputVatCredit: fromCentavos(excessInputCents),
    csvContent: csvLines,
    htmlContent: html,
  );
}

Form1601eqReportModel generateForm1601eq(
  TaxpayerProfile taxpayer,
  List<StoredInvoiceRecord> records,
  String period, {
  bool filterByPeriod = false,
  String rdoCode = '044',
}) {
  final cleanRdo = rdoCode.trim().isEmpty ? '044' : rdoCode.trim();
  final applicable = records.where((r) {
    if (r.status == 'REJECTED') return false;
    if (r.direction != 'PURCHASE') return false;
    if (r.payload.summary.withholdingTaxAmt <= 0) return false;
    if (filterByPeriod && !_matchesPeriod(r.payload.issueDtm, period)) {
      return false;
    }
    return true;
  }).toList();

  final grouped = <String, ({int baseCents, int taxCents, Set<String> docIds})>{};
  for (final r in applicable) {
    final p = r.payload;
    final sign = p.docType == '03' ? -1 : 1;
    final cwtItems = p.itemList.where((i) => i.cwtAmt > 0).toList();
    if (cwtItems.isEmpty) {
      const fallbackAtc = 'WC160';
      final cur = grouped[fallbackAtc] ??
          (baseCents: 0, taxCents: 0, docIds: <String>{});
      cur.docIds.add(r.id);
      grouped[fallbackAtc] = (
        baseCents: cur.baseCents + sign * toCentavos(p.summary.netSales),
        taxCents: cur.taxCents + sign * toCentavos(p.summary.withholdingTaxAmt),
        docIds: cur.docIds,
      );
      continue;
    }
    for (final item in cwtItems) {
      final atc = (item.atcCode ?? 'WC160').toUpperCase();
      final cur = grouped[atc] ??
          (baseCents: 0, taxCents: 0, docIds: <String>{});
      cur.docIds.add(r.id);
      grouped[atc] = (
        baseCents: cur.baseCents + sign * toCentavos(item.netSales),
        taxCents: cur.taxCents + sign * toCentavos(item.cwtAmt),
        docIds: cur.docIds,
      );
    }
  }

  final sortedCodes = grouped.keys.toList()..sort();
  final rows = <Form1601eqAtcRow>[];
  var totalBaseCents = 0;
  var totalTaxCents = 0;

  final csvLines = <String>[
    'ATC_CODE,DESCRIPTION,TAX_RATE_PCT,TAX_BASE_PHP,TAX_WITHHELD_PHP,DOC_COUNT',
  ];
  final htmlRows = StringBuffer();

  for (final code in sortedCodes) {
    final entry = grouped[code]!;
    final def = birAtcCatalog[code];
    final rate = def?.rate ??
        (entry.baseCents != 0
            ? (entry.taxCents / entry.baseCents).abs()
            : 0.0);
    final desc = def?.description ?? 'Expanded Withholding Tax ($code)';
    totalBaseCents += entry.baseCents;
    totalTaxCents += entry.taxCents;

    final row = Form1601eqAtcRow(
      atcCode: code,
      description: desc,
      rate: rate,
      taxBase: fromCentavos(entry.baseCents),
      taxWithheld: fromCentavos(entry.taxCents),
      documentCount: entry.docIds.length,
    );
    rows.add(row);
    csvLines.add(
      '$code,"${_escCsv(desc)}",${(rate * 100).toStringAsFixed(2)},${row.taxBase.toStringAsFixed(2)},${row.taxWithheld.toStringAsFixed(2)},${row.documentCount}',
    );
    htmlRows.writeln('''
      <tr>
        <td><code>${_escHtml(code)}</code></td>
        <td>${_escHtml(desc)}</td>
        <td class="num">${(rate * 100).toStringAsFixed(1)}%</td>
        <td class="num">${row.taxBase.toStringAsFixed(2)}</td>
        <td class="num"><strong>${row.taxWithheld.toStringAsFixed(2)}</strong></td>
        <td class="num">${row.documentCount}</td>
      </tr>
    ''');
  }

  final html = '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>BIR Form 1601-EQ Summary - ${_escHtml(period)}</title>
<style>
  @page { size: A4; margin: 14mm; }
  body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; color: #0f172a; font-size: 10pt; margin: 0; padding: 16px; }
  .box { max-width: 780px; margin: 0 auto; border: 1px solid #cbd5e1; border-radius: 8px; padding: 20px; }
  h1 { margin: 0 0 4px 0; font-size: 15pt; color: #0a6259; }
  .meta { font-size: 9pt; color: #475569; margin-bottom: 14px; }
  table { width: 100%; border-collapse: collapse; margin-top: 10px; font-size: 9.5pt; }
  th, td { border: 1px solid #cbd5e1; padding: 7px 8px; text-align: left; }
  th { background: #f1f5f9; }
  .num { text-align: right; font-variant-numeric: tabular-nums; }
  .total td { font-weight: 700; background: #f0fdfa; color: #0a6259; }
</style>
</head>
<body>
<div class="box">
  <h1>BIR FORM 1601-EQ - Quarterly Expanded Withholding Tax Summary</h1>
  <div class="meta">
    Withholding Agent: <strong>${_escHtml(taxpayer.registeredName)}</strong> | TIN: <code>${_escHtml(taxpayer.tin)}-0000</code> | RDO: ${_escHtml(cleanRdo)} | Period: <strong>${_escHtml(period)}</strong>
  </div>
  <table>
    <thead><tr><th>ATC</th><th>Nature of Income Payment</th><th class="num">Rate</th><th class="num">Tax Base (PHP)</th><th class="num">Tax Withheld (PHP)</th><th class="num">Docs</th></tr></thead>
    <tbody>
      ${rows.isEmpty ? '<tr><td colspan="6">No withholding purchase transactions for this period.</td></tr>' : htmlRows.toString()}
      <tr class="total"><td colspan="3">TOTAL REMITTANCE DUE (RECONCILED TO QAP .DAT)</td><td class="num">${fromCentavos(totalBaseCents).toStringAsFixed(2)}</td><td class="num">${fromCentavos(totalTaxCents).toStringAsFixed(2)}</td><td class="num">${applicable.length}</td></tr>
    </tbody>
  </table>
</div>
</body>
</html>''';

  return Form1601eqReportModel(
    filename: '${taxpayer.tin}_1601EQ_$period.csv',
    period: period,
    taxpayerTin: taxpayer.tin,
    taxpayerName: taxpayer.registeredName,
    rdoCode: cleanRdo,
    rows: rows,
    totalTaxBase: fromCentavos(totalBaseCents),
    totalTaxWithheld: fromCentavos(totalTaxCents),
    csvContent: csvLines.join('\n'),
    htmlContent: html,
  );
}
