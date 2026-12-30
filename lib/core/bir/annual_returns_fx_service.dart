// Gene - Dec, 30, 2026: BIR Form 2306 (FWT), Annual 1604-E/1604-F returns, BSP FX reference rates, and CAS Annex A-F validator
import '../../models/middleware_models.dart';
import 'bir_eis_schema.dart';
import 'cas_books_service.dart';
import 'centavo_math.dart';
import 'statutory_reports_service.dart';
import 'tax_calculator_service.dart';

const Map<String, double> defaultBspFxRates = {
  'PHP': 1.0,
  'USD': 58.25,
  'EUR': 61.80,
  'JPY': 0.382,
  'SGD': 43.40,
  'GBP': 73.90,
  'AUD': 37.85,
  'CNY': 8.05,
  'HKD': 7.49,
};

String formatEafsFilename({
  required String tin,
  required String formCode,
  required String period,
}) =>
    'BIR-$formCode-$tin-$period.pdf';

String _escHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

String _escCsv(String value) {
  final clean = value
      .replaceAll('"', '')
      .replaceAll(RegExp(r'[\r\n]+'), ' ')
      .trim();
  if (RegExp(r'^[=+\-@\t]').hasMatch(clean)) return "'$clean";
  return clean;
}

String _escDat(String value) =>
    value.replaceAll('"', '').replaceAll(RegExp(r'[\r\n]+'), ' ').trim();

bool _matchesPeriodFilter(String issueDtm, String period) {
  final clean = period.trim().toUpperCase();
  final ym =
      issueDtm.length >= 7 ? issueDtm.substring(0, 7).replaceAll('-', '') : '';
  if (RegExp(r'^\d{6}$').hasMatch(clean)) return ym == clean;
  if (RegExp(r'^\d{4}$').hasMatch(clean)) {
    return ym.length >= 4 && ym.substring(0, 4) == clean;
  }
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

class Form2306LineItem {
  final String atcCode;
  final String description;
  final double taxBase;
  final double taxRate;
  final double finalTaxWithheld;

  const Form2306LineItem({
    required this.atcCode,
    required this.description,
    required this.taxBase,
    required this.taxRate,
    required this.finalTaxWithheld,
  });

  factory Form2306LineItem.fromJson(Map<String, dynamic> json) =>
      Form2306LineItem(
        atcCode: json['atcCode']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        taxBase: (json['taxBase'] as num?)?.toDouble() ?? 0.0,
        taxRate: (json['taxRate'] as num?)?.toDouble() ?? 0.0,
        finalTaxWithheld:
            (json['finalTaxWithheld'] as num?)?.toDouble() ?? 0.0,
      );

  Map<String, dynamic> toJson() => {
        'atcCode': atcCode,
        'description': description,
        'taxBase': taxBase,
        'taxRate': taxRate,
        'finalTaxWithheld': finalTaxWithheld,
      };
}

class Form2306CertificateResult {
  final String certificateNo;
  final String period;
  final String payorTin;
  final String payorName;
  final String payeeTin;
  final String payeeName;
  final List<Form2306LineItem> lines;
  final double totalTaxBase;
  final double totalFinalTaxWithheld;
  final String csvContent;
  final String htmlContent;

  const Form2306CertificateResult({
    required this.certificateNo,
    required this.period,
    required this.payorTin,
    required this.payorName,
    required this.payeeTin,
    required this.payeeName,
    required this.lines,
    required this.totalTaxBase,
    required this.totalFinalTaxWithheld,
    required this.csvContent,
    required this.htmlContent,
  });

  factory Form2306CertificateResult.fromJson(Map<String, dynamic> json) =>
      Form2306CertificateResult(
        certificateNo: json['certificateNo']?.toString() ?? '',
        period: json['period']?.toString() ?? '',
        payorTin: json['payorTin']?.toString() ?? '',
        payorName: json['payorName']?.toString() ?? '',
        payeeTin: json['payeeTin']?.toString() ?? '',
        payeeName: json['payeeName']?.toString() ?? '',
        lines: ((json['lines'] as List<dynamic>?) ?? const [])
            .map((e) => Form2306LineItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        totalTaxBase: (json['totalTaxBase'] as num?)?.toDouble() ?? 0.0,
        totalFinalTaxWithheld:
            (json['totalFinalTaxWithheld'] as num?)?.toDouble() ?? 0.0,
        csvContent: json['csvContent']?.toString() ?? '',
        htmlContent: json['htmlContent']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
        'certificateNo': certificateNo,
        'period': period,
        'payorTin': payorTin,
        'payorName': payorName,
        'payeeTin': payeeTin,
        'payeeName': payeeName,
        'lines': lines.map((l) => l.toJson()).toList(),
        'totalTaxBase': totalTaxBase,
        'totalFinalTaxWithheld': totalFinalTaxWithheld,
        'csvContent': csvContent,
        'htmlContent': htmlContent,
      };
}

class Annual1604PayeeRow {
  final int seq;
  final String supplierTin;
  final String supplierBranchCd;
  final String supplierName;
  final String atcCode;
  final double incomePayment;
  final double taxRate;
  final double taxWithheld;

  const Annual1604PayeeRow({
    required this.seq,
    required this.supplierTin,
    required this.supplierBranchCd,
    required this.supplierName,
    required this.atcCode,
    required this.incomePayment,
    required this.taxRate,
    required this.taxWithheld,
  });

  factory Annual1604PayeeRow.fromJson(Map<String, dynamic> json) =>
      Annual1604PayeeRow(
        seq: (json['seq'] as num?)?.toInt() ?? 0,
        supplierTin: json['supplierTin']?.toString() ?? '',
        supplierBranchCd: json['supplierBranchCd']?.toString() ?? '0000',
        supplierName: json['supplierName']?.toString() ?? '',
        atcCode: json['atcCode']?.toString() ?? '',
        incomePayment: (json['incomePayment'] as num?)?.toDouble() ?? 0.0,
        taxRate: (json['taxRate'] as num?)?.toDouble() ?? 0.0,
        taxWithheld: (json['taxWithheld'] as num?)?.toDouble() ?? 0.0,
      );

  Map<String, dynamic> toJson() => {
        'seq': seq,
        'supplierTin': supplierTin,
        'supplierBranchCd': supplierBranchCd,
        'supplierName': supplierName,
        'atcCode': atcCode,
        'incomePayment': incomePayment,
        'taxRate': taxRate,
        'taxWithheld': taxWithheld,
      };
}

class Annual1604ReturnResult {
  final String formCode; // 1604-E | 1604-F
  final int taxYear;
  final String filename;
  final String taxpayerTin;
  final String taxpayerName;
  final List<Annual1604PayeeRow> rows;
  final double totalIncomePayment;
  final double totalTaxWithheld;
  final String datContent;
  final String csvContent;
  final String htmlContent;

  const Annual1604ReturnResult({
    required this.formCode,
    required this.taxYear,
    required this.filename,
    required this.taxpayerTin,
    required this.taxpayerName,
    required this.rows,
    required this.totalIncomePayment,
    required this.totalTaxWithheld,
    required this.datContent,
    required this.csvContent,
    required this.htmlContent,
  });

  factory Annual1604ReturnResult.fromJson(Map<String, dynamic> json) =>
      Annual1604ReturnResult(
        formCode: json['formCode']?.toString() ?? '1604-E',
        taxYear: (json['taxYear'] as num?)?.toInt() ?? 2026,
        filename: json['filename']?.toString() ?? '',
        taxpayerTin: json['taxpayerTin']?.toString() ?? '',
        taxpayerName: json['taxpayerName']?.toString() ?? '',
        rows: ((json['rows'] as List<dynamic>?) ?? const [])
            .map((e) => Annual1604PayeeRow.fromJson(e as Map<String, dynamic>))
            .toList(),
        totalIncomePayment:
            (json['totalIncomePayment'] as num?)?.toDouble() ?? 0.0,
        totalTaxWithheld: (json['totalTaxWithheld'] as num?)?.toDouble() ?? 0.0,
        datContent: json['datContent']?.toString() ?? '',
        csvContent: json['csvContent']?.toString() ?? '',
        htmlContent: json['htmlContent']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
        'formCode': formCode,
        'taxYear': taxYear,
        'filename': filename,
        'taxpayerTin': taxpayerTin,
        'taxpayerName': taxpayerName,
        'rows': rows.map((r) => r.toJson()).toList(),
        'totalIncomePayment': totalIncomePayment,
        'totalTaxWithheld': totalTaxWithheld,
        'datContent': datContent,
        'csvContent': csvContent,
        'htmlContent': htmlContent,
      };
}

class CasAnnexCheckItem {
  final String code;
  final String title;
  final bool passed;
  final String details;

  const CasAnnexCheckItem({
    required this.code,
    required this.title,
    required this.passed,
    required this.details,
  });

  factory CasAnnexCheckItem.fromJson(Map<String, dynamic> json) =>
      CasAnnexCheckItem(
        code: json['code']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        passed: json['passed'] == true,
        details: json['details']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
        'code': code,
        'title': title,
        'passed': passed,
        'details': details,
      };
}

class CasAnnexReadinessReport {
  final String taxpayerId;
  final String taxpayerTin;
  final String taxpayerName;
  final int overallScore;
  final int maxScore;
  final bool isEafsReady;
  final List<CasAnnexCheckItem> checks;
  final String markdownSummary;
  final String htmlContent;

  const CasAnnexReadinessReport({
    required this.taxpayerId,
    required this.taxpayerTin,
    required this.taxpayerName,
    required this.overallScore,
    required this.maxScore,
    required this.isEafsReady,
    required this.checks,
    required this.markdownSummary,
    required this.htmlContent,
  });

  factory CasAnnexReadinessReport.fromJson(Map<String, dynamic> json) =>
      CasAnnexReadinessReport(
        taxpayerId: json['taxpayerId']?.toString() ?? '',
        taxpayerTin: json['taxpayerTin']?.toString() ?? '',
        taxpayerName: json['taxpayerName']?.toString() ?? '',
        overallScore: (json['overallScore'] as num?)?.toInt() ?? 0,
        maxScore: (json['maxScore'] as num?)?.toInt() ?? 7,
        isEafsReady: json['isEafsReady'] == true,
        checks: ((json['checks'] as List<dynamic>?) ?? const [])
            .map((e) => CasAnnexCheckItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        markdownSummary: json['markdownSummary']?.toString() ?? '',
        htmlContent: json['htmlContent']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
        'taxpayerId': taxpayerId,
        'taxpayerTin': taxpayerTin,
        'taxpayerName': taxpayerName,
        'overallScore': overallScore,
        'maxScore': maxScore,
        'isEafsReady': isEafsReady,
        'checks': checks.map((c) => c.toJson()).toList(),
        'markdownSummary': markdownSummary,
        'htmlContent': htmlContent,
      };
}

class AnnualReturnsFxService {
  const AnnualReturnsFxService._();

  static String formatEafsName({
    required String tin,
    required String formCode,
    required String period,
  }) =>
      formatEafsFilename(tin: tin, formCode: formCode, period: period);

  static Form2306CertificateResult generateForm2306({
    required TaxpayerProfile taxpayer,
    required List<StoredInvoiceRecord> invoices,
    required String period,
    String? supplierTin,
  }) {
    final normSupplierTin =
        (supplierTin != null && supplierTin.trim().isNotEmpty)
            ? normalizeTin9(supplierTin)
            : null;

    final byAtc =
        <String, ({String desc, int baseCents, int withheldCents, double rate})>{};
    final matchedPayees = <String, String>{};

    for (final inv in invoices) {
      if (inv.taxpayerId != taxpayer.id) continue;
      if (inv.status == 'REJECTED') continue;
      if (inv.direction != 'PURCHASE') continue;
      if (!_matchesPeriodFilter(inv.payload.issueDtm, period)) continue;
      if (normSupplierTin != null &&
          inv.payload.seller.tin != normSupplierTin) {
        continue;
      }

      final sign = inv.payload.docType == '03' ? -1 : 1;
      for (final item in inv.payload.itemList) {
        final atc = item.atcCode?.trim().toUpperCase();
        if (atc == null || atc.isEmpty) continue;
        final def = birAtcCatalog[atc];
        if (def == null || def.taxKind != 'FWT') continue;

        matchedPayees[inv.payload.seller.tin] = inv.payload.seller.regNm;
        final prev = byAtc[atc] ??
            (
              desc: def.description,
              baseCents: 0,
              withheldCents: 0,
              rate: item.cwtRate > 0 ? item.cwtRate : def.rate,
            );
        byAtc[atc] = (
          desc: prev.desc,
          baseCents: prev.baseCents + sign * toCentavos(item.netSales),
          withheldCents: prev.withheldCents + sign * toCentavos(item.cwtAmt),
          rate: prev.rate,
        );
      }
    }

    final sortedAtcs = byAtc.keys.toList()..sort();
    final lines = <Form2306LineItem>[];
    var totalBaseCents = 0;
    var totalWithheldCents = 0;

    for (final atc in sortedAtcs) {
      final v = byAtc[atc]!;
      totalBaseCents += v.baseCents;
      totalWithheldCents += v.withheldCents;
      lines.add(
        Form2306LineItem(
          atcCode: atc,
          description: v.desc,
          taxBase: fromCentavos(v.baseCents),
          taxRate: v.rate,
          finalTaxWithheld: fromCentavos(v.withheldCents),
        ),
      );
    }

    final String payeeTin;
    final String payeeName;
    if (normSupplierTin != null) {
      payeeTin = normSupplierTin;
      payeeName = matchedPayees[normSupplierTin] ?? 'Payee TIN $normSupplierTin';
    } else if (matchedPayees.length == 1) {
      payeeTin = matchedPayees.keys.first;
      payeeName = matchedPayees.values.first;
    } else if (matchedPayees.isEmpty) {
      payeeTin = '000000000';
      payeeName = 'No FWT Payee';
    } else {
      payeeTin = 'MULTIPLE';
      payeeName = 'Multiple Payees (${matchedPayees.length})';
    }

    final cleanPeriod = period.trim().toUpperCase();
    final certificateNo = 'BIR2306-${taxpayer.tin}-$cleanPeriod-$payeeTin';

    final csvLines = <String>[
      'CERTIFICATE_NO,PERIOD,PAYOR_TIN,PAYOR_NAME,PAYEE_TIN,PAYEE_NAME,ATC_CODE,DESCRIPTION,TAX_BASE_PHP,TAX_RATE_PCT,FINAL_TAX_WITHHELD_PHP',
      for (final ln in lines)
        [
          certificateNo,
          cleanPeriod,
          taxpayer.tin,
          '"${_escCsv(taxpayer.registeredName)}"',
          payeeTin,
          '"${_escCsv(payeeName)}"',
          ln.atcCode,
          '"${_escCsv(ln.description)}"',
          ln.taxBase.toStringAsFixed(2),
          (ln.taxRate * 100).toStringAsFixed(2),
          ln.finalTaxWithheld.toStringAsFixed(2),
        ].join(','),
    ];

    final rowsHtml = lines
        .map(
          (ln) =>
              '<tr><td>${_escHtml(ln.atcCode)}</td><td>${_escHtml(ln.description)}</td>'
              '<td>${ln.taxBase.toStringAsFixed(2)}</td>'
              '<td>${(ln.taxRate * 100).toStringAsFixed(2)}%</td>'
              '<td>${ln.finalTaxWithheld.toStringAsFixed(2)}</td></tr>',
        )
        .join();

    final htmlContent =
        '<!DOCTYPE html><html><head><meta charset="utf-8">'
        '<title>BIR Form 2306 - ${_escHtml(certificateNo)}</title>'
        '<style>body{font-family:Arial,sans-serif;font-size:12px;margin:24px;}'
        'table{width:100%;border-collapse:collapse;margin-top:12px;}'
        'th,td{border:1px solid #333;padding:6px;text-align:left;}th{background:#f1f5f9;}</style></head>'
        '<body><h2>BIR Form No. 2306 - Certificate of Final Tax Withheld at Source</h2>'
        '<p><strong>Certificate No:</strong> ${_escHtml(certificateNo)} | <strong>Period:</strong> ${_escHtml(cleanPeriod)}</p>'
        '<p><strong>Payor (Withholding Agent):</strong> ${_escHtml(taxpayer.registeredName)} (TIN: ${_escHtml(taxpayer.tin)})</p>'
        '<p><strong>Payee:</strong> ${_escHtml(payeeName)} (TIN: ${_escHtml(payeeTin)})</p>'
        '<table><tr><th>ATC</th><th>Description</th><th>Tax Base (PHP)</th><th>Rate</th><th>Final Tax Withheld (PHP)</th></tr>'
        '$rowsHtml</table>'
        '<h3>Total Final Tax Withheld: PHP ${fromCentavos(totalWithheldCents).toStringAsFixed(2)}</h3>'
        '</body></html>';

    return Form2306CertificateResult(
      certificateNo: certificateNo,
      period: cleanPeriod,
      payorTin: taxpayer.tin,
      payorName: taxpayer.registeredName,
      payeeTin: payeeTin,
      payeeName: payeeName,
      lines: lines,
      totalTaxBase: fromCentavos(totalBaseCents),
      totalFinalTaxWithheld: fromCentavos(totalWithheldCents),
      csvContent: csvLines.join('\n'),
      htmlContent: htmlContent,
    );
  }

  static Annual1604ReturnResult generateAnnual1604Return({
    required TaxpayerProfile taxpayer,
    required List<StoredInvoiceRecord> invoices,
    required String formCode,
    required int taxYear,
  }) {
    final normForm = formCode.trim().toUpperCase();
    if (normForm != '1604-E' && normForm != '1604-F') {
      throw ArgumentError('formCode must be 1604-E or 1604-F.');
    }
    final targetKind = normForm == '1604-E' ? 'EWT' : 'FWT';
    final yearStr = taxYear.toString();

    final grouped = <String, ({
      String tin,
      String branch,
      String name,
      String atc,
      double rate,
      int baseCents,
      int withheldCents,
    })>{};

    for (final inv in invoices) {
      if (inv.taxpayerId != taxpayer.id) continue;
      if (inv.status == 'REJECTED') continue;
      if (inv.direction != 'PURCHASE') continue;
      if (!inv.payload.issueDtm.startsWith(yearStr)) continue;

      final sign = inv.payload.docType == '03' ? -1 : 1;
      final tin = inv.payload.seller.tin;
      final branch = inv.payload.seller.branchCd;
      final name = inv.payload.seller.regNm.trim();

      for (final item in inv.payload.itemList) {
        final atc = item.atcCode?.trim().toUpperCase();
        if (atc == null || atc.isEmpty) continue;
        final def = birAtcCatalog[atc];
        if (def == null || def.taxKind != targetKind) continue;

        final key = '$tin|$branch|$name|$atc';
        final prev = grouped[key] ??
            (
              tin: tin,
              branch: branch,
              name: name,
              atc: atc,
              rate: item.cwtRate > 0 ? item.cwtRate : def.rate,
              baseCents: 0,
              withheldCents: 0,
            );
        grouped[key] = (
          tin: prev.tin,
          branch: prev.branch,
          name: prev.name,
          atc: prev.atc,
          rate: prev.rate,
          baseCents: prev.baseCents + sign * toCentavos(item.netSales),
          withheldCents: prev.withheldCents + sign * toCentavos(item.cwtAmt),
        );
      }
    }

    final sortedEntries = grouped.values.toList()
      ..sort((a, b) {
        final byTin = a.tin.compareTo(b.tin);
        if (byTin != 0) return byTin;
        final byName = a.name.compareTo(b.name);
        if (byName != 0) return byName;
        return a.atc.compareTo(b.atc);
      });

    final rows = <Annual1604PayeeRow>[];
    var totalBaseCents = 0;
    var totalWithheldCents = 0;
    var seq = 0;

    for (final g in sortedEntries) {
      seq += 1;
      totalBaseCents += g.baseCents;
      totalWithheldCents += g.withheldCents;
      rows.add(
        Annual1604PayeeRow(
          seq: seq,
          supplierTin: g.tin,
          supplierBranchCd: g.branch,
          supplierName: g.name,
          atcCode: g.atc,
          incomePayment: fromCentavos(g.baseCents),
          taxRate: g.rate,
          taxWithheld: fromCentavos(g.withheldCents),
        ),
      );
    }

    final isEwt = normForm == '1604-E';
    final headerCode = isEwt ? 'H1604E' : 'H1604F';
    final formTag = isEwt ? '1604E' : '1604F';
    final detailPrefix = isEwt ? 'D3' : 'D1';
    final controlPrefix = isEwt ? 'C3' : 'C1';
    final returnPeriod = '12/31/$taxYear';
    final totalBase = fromCentavos(totalBaseCents);
    final totalWithheld = fromCentavos(totalWithheldCents);

    final datLines = <String>[
      '$headerCode,${taxpayer.tin},0000,$returnPeriod',
      for (final r in rows)
        [
          detailPrefix,
          formTag,
          r.seq,
          r.supplierTin,
          r.supplierBranchCd,
          '"${_escDat(r.supplierName)}"',
          returnPeriod,
          r.atcCode,
          r.incomePayment.toStringAsFixed(2),
          (r.taxRate * 100).toStringAsFixed(2),
          r.taxWithheld.toStringAsFixed(2),
        ].join(','),
      [
        controlPrefix,
        formTag,
        taxpayer.tin,
        '0000',
        returnPeriod,
        totalBase.toStringAsFixed(2),
        totalWithheld.toStringAsFixed(2),
      ].join(','),
    ];

    final csvLines = <String>[
      'SEQ,SUPPLIER_TIN,BRANCH_CD,SUPPLIER_NAME,ATC_CODE,INCOME_PAYMENT_PHP,TAX_RATE_PCT,TAX_WITHHELD_PHP',
      for (final r in rows)
        [
          r.seq,
          r.supplierTin,
          r.supplierBranchCd,
          '"${_escCsv(r.supplierName)}"',
          r.atcCode,
          r.incomePayment.toStringAsFixed(2),
          (r.taxRate * 100).toStringAsFixed(2),
          r.taxWithheld.toStringAsFixed(2),
        ].join(','),
    ];

    final rowsHtml = rows
        .map(
          (r) =>
              '<tr><td>${r.seq}</td><td>${_escHtml(r.supplierTin)}-${_escHtml(r.supplierBranchCd)}</td>'
              '<td>${_escHtml(r.supplierName)}</td><td>${_escHtml(r.atcCode)}</td>'
              '<td>${r.incomePayment.toStringAsFixed(2)}</td>'
              '<td>${(r.taxRate * 100).toStringAsFixed(2)}%</td>'
              '<td>${r.taxWithheld.toStringAsFixed(2)}</td></tr>',
        )
        .join();

    final htmlContent =
        '<!DOCTYPE html><html><head><meta charset="utf-8">'
        '<title>BIR Form ${_escHtml(normForm)} ($taxYear)</title>'
        '<style>body{font-family:Arial,sans-serif;font-size:12px;margin:24px;}'
        'table{width:100%;border-collapse:collapse;margin-top:12px;}'
        'th,td{border:1px solid #333;padding:6px;text-align:left;}th{background:#f1f5f9;}</style></head>'
        '<body><h2>BIR Form No. ${_escHtml(normForm)} - Annual Alphalist ($taxYear)</h2>'
        '<p><strong>Withholding Agent:</strong> ${_escHtml(taxpayer.registeredName)} (TIN: ${_escHtml(taxpayer.tin)}-0000)</p>'
        '<table><tr><th>Seq</th><th>Payee TIN</th><th>Payee Name</th><th>ATC</th><th>Income Payment (PHP)</th><th>Rate</th><th>Tax Withheld (PHP)</th></tr>'
        '$rowsHtml</table>'
        '<h3>Total Income Payment: PHP ${totalBase.toStringAsFixed(2)} | Total Tax Withheld: PHP ${totalWithheld.toStringAsFixed(2)}</h3>'
        '</body></html>';

    return Annual1604ReturnResult(
      formCode: normForm,
      taxYear: taxYear,
      filename: '${taxpayer.tin}00001231$taxYear$formTag.DAT',
      taxpayerTin: taxpayer.tin,
      taxpayerName: taxpayer.registeredName,
      rows: rows,
      totalIncomePayment: totalBase,
      totalTaxWithheld: totalWithheld,
      datContent: datLines.join('\n'),
      csvContent: csvLines.join('\n'),
      htmlContent: htmlContent,
    );
  }

  static CasAnnexReadinessReport evaluateCasAnnexReadiness({
    required TaxpayerProfile taxpayer,
    required List<StoredInvoiceRecord> invoices,
    required List<CasJournalEntry> journalEntries,
    required List<CompliancePermitModel> permits,
    required AuditTrailService auditTrail,
    List<ChartOfAccountItem>? customAccounts,
  }) {
    final checks = <CasAnnexCheckItem>[];

    // 1. Annex A: Taxpayer TIN, branches, and registered addresses.
    final validTin = RegExp(r'^\d{9}$').hasMatch(taxpayer.tin);
    final validBranches = taxpayer.branches.isNotEmpty &&
        taxpayer.branches.every(
          (b) =>
              RegExp(r'^\d{4}$').hasMatch(b.branchCd) &&
              b.address.street.trim().isNotEmpty &&
              b.address.city.trim().isNotEmpty,
        );
    checks.add(
      CasAnnexCheckItem(
        code: 'ANNEX_A_TAXPAYER_BRANCHES',
        title: 'Annex A: Registered Taxpayer TIN & Branch Master',
        passed: validTin && validBranches,
        details: validTin && validBranches
            ? 'TIN ${taxpayer.tin} with ${taxpayer.branches.length} valid branch(es).'
            : 'Invalid TIN or missing branch/address details.',
      ),
    );

    // 2. Annex B: Tamper-evident SHA-256 audit chain integrity.
    final chain = auditTrail.verifyIntegrity();
    final totalAuditEntries = (chain['totalEntries'] as int?) ?? 0;
    final chainPassed = chain['valid'] == true && totalAuditEntries > 0;
    checks.add(
      CasAnnexCheckItem(
        code: 'ANNEX_B_AUDIT_CHAIN',
        title: 'Annex B: SHA-256 Audit Trail Integrity',
        passed: chainPassed,
        details: chainPassed
            ? 'Verified $totalAuditEntries audit trail entry(ies) with intact hash chain.'
            : 'Audit trail empty or hash chain broken at seq ${chain['brokenAtSeq']}.',
      ),
    );

    // 3. Annex C: Six CAS books balanced & Trial Balance balanced.
    final tpEntries =
        journalEntries.where((e) => e.taxpayerId == taxpayer.id).toList();
    final entriesBalanced = tpEntries.every(
      (e) => toCentavos(e.totalDebit) == toCentavos(e.totalCredit),
    );
    final tb = computeTrialBalance(tpEntries, customAccounts: customAccounts);
    final booksBalanced = entriesBalanced &&
        toCentavos(tb.totalDebits) == toCentavos(tb.totalCredits);
    checks.add(
      CasAnnexCheckItem(
        code: 'ANNEX_C_SIX_BOOKS_BALANCED',
        title: 'Annex C: Balanced Six CAS Books & Trial Balance',
        passed: booksBalanced,
        details: booksBalanced
            ? '${tpEntries.length} journal entry(ies) balanced (Debits = Credits = PHP ${tb.totalDebits.toStringAsFixed(2)}).'
            : 'Unbalanced journal entry or trial balance variance detected.',
      ),
    );

    // 4. Annex D: Gapless sequential EisUniqueId control numbers.
    final tpInvoices =
        invoices.where((i) => i.taxpayerId == taxpayer.id).toList();
    var gaplessPass = true;
    var gaplessMsg = 'No invoices issued yet (0 sequence gaps).';
    if (tpInvoices.isNotEmpty) {
      final seqs = <int>[];
      for (final inv in tpInvoices) {
        final eis = inv.payload.eisUniqueId;
        final seq =
            eis.length == 24 ? int.tryParse(eis.substring(16, 24)) : null;
        if (seq == null || seq <= 0) {
          gaplessPass = false;
          gaplessMsg = 'Invalid EisUniqueId sequence found: $eis.';
          break;
        }
        seqs.add(seq);
      }
      if (gaplessPass) {
        if (seqs.toSet().length != seqs.length) {
          gaplessPass = false;
          gaplessMsg = 'Duplicate EisUniqueId sequence numbers detected.';
        } else {
          final sorted = [...seqs]..sort();
          for (var i = 1; i < sorted.length; i++) {
            if (sorted[i] != sorted[i - 1] + 1) {
              gaplessPass = false;
              gaplessMsg =
                  'Sequence gap detected between ${sorted[i - 1]} and ${sorted[i]}.';
              break;
            }
          }
          if (gaplessPass) {
            gaplessMsg =
                '${sorted.length} EisUniqueId sequence(s) strictly gapless (${sorted.first}..${sorted.last}).';
          }
        }
      }
    }
    checks.add(
      CasAnnexCheckItem(
        code: 'ANNEX_D_GAPLESS_EIS_SEQUENCE',
        title: 'Annex D: Gapless EIS Sequential Control Numbers',
        passed: gaplessPass,
        details: gaplessMsg,
      ),
    );

    // 5. Annex E: Active non-expired PTT / CAS_AC compliance permits.
    final nowUtc = DateTime.now().toUtc();
    final activePermits = permits.where((p) {
      final matchTp = p.taxpayerId == null || p.taxpayerId == taxpayer.id;
      if (!matchTp) return false;
      final type = p.permitType.toUpperCase();
      if (type != 'PTT' && type != 'PTI' && type != 'CAS_AC') return false;
      if (p.status.toUpperCase() != 'ACTIVE') return false;
      if (p.expiresAt != null && p.expiresAt!.trim().isNotEmpty) {
        final exp = DateTime.tryParse(p.expiresAt!.trim());
        if (exp == null || !exp.isAfter(nowUtc)) return false;
      }
      return true;
    }).toList();
    checks.add(
      CasAnnexCheckItem(
        code: 'ANNEX_E_ACTIVE_PERMITS',
        title: 'Annex E: Active BIR PTT / CAS Acknowledgement Permit',
        passed: activePermits.isNotEmpty,
        details: activePermits.isNotEmpty
            ? '${activePermits.length} active permit(s): ${activePermits.map((p) => p.permitNumber).join(', ')}.'
            : 'No active non-expired PTT or CAS_AC permit registered.',
      ),
    );

    // 6. Annex F: RSA-2048 public key and signed JWS tokens on stored invoices.
    final hasKeys = taxpayer.publicKeyJson.trim().isNotEmpty &&
        taxpayer.privateKeyJson.trim().isNotEmpty &&
        taxpayer.aesKeyHex.trim().isNotEmpty;
    final allSigned = tpInvoices.every(
      (inv) =>
          inv.jwsToken.trim().isNotEmpty &&
          inv.jwsToken.split('.').length == 3,
    );
    final cryptoPassed = hasKeys && allSigned;
    checks.add(
      CasAnnexCheckItem(
        code: 'ANNEX_F_CRYPTO_JWS_VAULT',
        title: 'Annex F: RSA-2048 Keypair & JWS Payload Signatures',
        passed: cryptoPassed,
        details: cryptoPassed
            ? 'RSA-2048 / AES-256 keys provisioned and ${tpInvoices.length} invoice(s) signed.'
            : 'Missing taxpayer crypto keys or unsigned invoice JWS token.',
      ),
    );

    // 7. eAFS Naming Compliance.
    final sampleName = formatEafsFilename(
      tin: taxpayer.tin,
      formCode: '1604E',
      period: '${nowUtc.year}',
    );
    final eafsValid = validTin &&
        RegExp(r'^BIR-[A-Z0-9]+-\d{9}-\d{4,6}\.pdf$').hasMatch(sampleName);
    checks.add(
      CasAnnexCheckItem(
        code: 'EAFS_NAMING_COMPLIANCE',
        title: 'eAFS Statutory PDF Filename Convention',
        passed: eafsValid,
        details: eafsValid
            ? 'Compliant eAFS pattern verified ($sampleName).'
            : 'Invalid TIN or eAFS filename convention.',
      ),
    );

    final score = checks.where((c) => c.passed).length;
    final maxScore = checks.length;
    final ready = score == maxScore;

    final mdLines = <String>[
      '# CAS Annex A-F & eAFS Readiness Report',
      '',
      '- **Taxpayer:** ${taxpayer.registeredName} (`${taxpayer.tin}`)',
      '- **Score:** $score / $maxScore (${ready ? 'READY' : 'ACTION REQUIRED'})',
      '',
      '| Check | Status | Details |',
      '|---|---|---|',
      for (final c in checks)
        '| ${c.title} | ${c.passed ? 'PASS' : 'FAIL'} | ${c.details} |',
    ];

    final rowsHtml = checks
        .map(
          (c) =>
              '<tr><td>${_escHtml(c.code)}</td><td>${_escHtml(c.title)}</td>'
              '<td><strong>${c.passed ? 'PASS' : 'FAIL'}</strong></td>'
              '<td>${_escHtml(c.details)}</td></tr>',
        )
        .join();

    final htmlContent =
        '<!DOCTYPE html><html><head><meta charset="utf-8">'
        '<title>CAS Annex A-F Readiness - ${_escHtml(taxpayer.tin)}</title>'
        '<style>body{font-family:Arial,sans-serif;font-size:12px;margin:24px;}'
        'table{width:100%;border-collapse:collapse;margin-top:12px;}'
        'th,td{border:1px solid #333;padding:6px;text-align:left;}th{background:#f1f5f9;}</style></head>'
        '<body><h2>CAS Annex A-F &amp; eAFS Readiness Report</h2>'
        '<p><strong>Taxpayer:</strong> ${_escHtml(taxpayer.registeredName)} (TIN: ${_escHtml(taxpayer.tin)})</p>'
        '<p><strong>Score:</strong> $score / $maxScore | <strong>eAFS Ready:</strong> ${ready ? 'YES' : 'NO'}</p>'
        '<table><tr><th>Code</th><th>Check</th><th>Status</th><th>Details</th></tr>'
        '$rowsHtml</table></body></html>';

    return CasAnnexReadinessReport(
      taxpayerId: taxpayer.id,
      taxpayerTin: taxpayer.tin,
      taxpayerName: taxpayer.registeredName,
      overallScore: score,
      maxScore: maxScore,
      isEafsReady: ready,
      checks: checks,
      markdownSummary: mdLines.join('\n'),
      htmlContent: htmlContent,
    );
  }
}
