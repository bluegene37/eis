// Gene - Dec, 30, 2026: native PDF 1.4 templates for BIR EOPT invoices, 80mm POS receipts, BIR tax forms, PFRS statements, aging, and CAS audit
import 'dart:math' as math;
import 'dart:typed_data';

import '../../models/middleware_models.dart';
import 'annual_returns_fx_service.dart';
import 'bir_eis_schema.dart';
import 'bir_forms_service.dart';
import 'cas_books_service.dart';
import 'eopt_document_renderer.dart';
import 'financial_statements_service.dart';
import 'pdf_document_writer.dart';
import 'settlement_aging_service.dart';
import 'statutory_reports_service.dart';

class BirPdfTemplates {
  const BirPdfTemplates._();

  static String _fmtAmount(double amount, {String currency = 'PHP'}) {
    final neg = amount < 0;
    final fixed = amount.abs().toStringAsFixed(2);
    final parts = fixed.split('.');
    final chars = parts[0].split('').reversed.toList();
    final buf = StringBuffer();
    for (var i = 0; i < chars.length; i++) {
      if (i > 0 && i % 3 == 0) buf.write(',');
      buf.write(chars[i]);
    }
    final intPart = buf.toString().split('').reversed.join();
    return '${neg ? '-' : ''}$currency $intPart.${parts[1]}';
  }

  static String _fmtAddr(BirAddress? addr) {
    if (addr == null) return 'Philippines';
    final parts = [
      addr.street,
      addr.barangay,
      addr.city,
      addr.province,
      addr.zipCode,
    ].map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? 'Philippines' : parts.join(', ');
  }

  static String _docTypeLabel(String docType) => switch (docType) {
        '01' => 'SALES INVOICE',
        '02' => 'SERVICE INVOICE',
        '03' => 'CREDIT MEMO',
        '04' => 'DEBIT MEMO',
        _ => 'ELECTRONIC INVOICE',
      };

  static void _drawProvisionalBanner(PdfDocumentWriter pdf) {
    pdf.ensureSpace(26.0);
    pdf.drawStrokedRect(
      x: pdf.margin,
      yTop: pdf.cursorY,
      width: pdf.contentWidth,
      height: 20.0,
      lineWidth: 0.8,
      strokeRgb: const [0.72, 0.35, 0.04],
      fillRgb: const [1.0, 0.96, 0.88],
    );
    pdf.drawCenteredText(
      'PROVISIONAL OFFLINE RECEIPT - PENDING EIS SYNC',
      centerX: pdf.margin + pdf.contentWidth / 2.0,
      yTop: pdf.cursorY + 5.5,
      fontSize: 8.8,
      font: 'F2',
      rgb: const [0.65, 0.25, 0.02],
    );
    pdf.advanceY(26.0);
  }

  static Uint8List renderEoptInvoicePdf({
    required StoredInvoiceRecord record,
    List<CompliancePermitModel> permits = const [],
    bool provisionalOffline = false,
  }) {
    final p = record.payload;
    final s = p.summary;
    final isOffline = provisionalOffline || record.status == 'OFFLINE_OUTBOX';
    final title = _docTypeLabel(p.docType);
    final digest = record.aesEnvelope.sha256Digest;

    final pdf = PdfDocumentWriter.a4Portrait(
      title: '$title - ${p.compInvoiceId}',
      footerDigest: digest.isNotEmpty ? 'SHA256:$digest' : null,
    );

    if (isOffline) {
      _drawProvisionalBanner(pdf);
    }

    final permitSummary = permits
        .where((perm) => perm.status.toUpperCase() == 'ACTIVE')
        .map((perm) => '${perm.permitType}: ${perm.permitNumber} (RDO ${perm.rdoCode})')
        .join(' | ');

    final sellerSub = [
      if (p.seller.businessNm.isNotEmpty) 'Trade Name: ${p.seller.businessNm}',
      'TIN: ${p.seller.tin}-${p.seller.branchCd} (${p.seller.type})',
      _fmtAddr(p.seller.address),
      if (permitSummary.isNotEmpty) 'Permits: $permitSummary',
    ].join(' | ');

    pdf.drawTitleBanner(
      title: p.seller.regNm,
      subtitle: sellerSub,
      badgeText: title,
    );

    final isMemo = p.docType == '03' || p.docType == '04';
    if (isMemo) {
      pdf.ensureSpace(24.0);
      pdf.drawStrokedRect(
        x: pdf.margin,
        yTop: pdf.cursorY,
        width: pdf.contentWidth,
        height: 19.0,
        lineWidth: 0.7,
        strokeRgb: const [0.85, 0.55, 0.12],
        fillRgb: const [1.0, 0.98, 0.92],
      );
      pdf.drawText(
        'Adjustment Ref EIS Unique ID: ${p.refEisUniqueId ?? '-'} | Correction Code: ${p.correctionCd ?? '-'}',
        x: pdf.margin + 8.0,
        yTop: pdf.cursorY + 5.0,
        fontSize: 8.3,
        font: 'F2',
        rgb: const [0.55, 0.30, 0.04],
      );
      pdf.advanceY(24.0);
    }

    final infoItems = <({String label, String value})>[
      (
        label: 'Invoice / Control No.',
        value: '${p.compInvoiceId} (${p.systemType} / ${p.transClass})',
      ),
      (label: 'EIS Unique ID', value: p.eisUniqueId),
      (label: 'Issue Date', value: p.issueDtm),
      (
        label: 'Due Date / Payment Status',
        value: '${record.dueDate.isEmpty ? '-' : record.dueDate} (${record.paymentStatus})',
      ),
      (label: 'Buyer Name', value: p.buyer.regNm),
      (
        label: 'Buyer TIN / Branch',
        value: '${p.buyer.tin ?? 'N/A'}-${p.buyer.branchCd ?? '0000'} (${p.buyer.buyerCategory})',
      ),
      if (p.buyer.osacaPwdId != null && p.buyer.osacaPwdId!.trim().isNotEmpty)
        (label: 'OSCA / PWD ID', value: p.buyer.osacaPwdId!.trim()),
      (label: 'Buyer Address', value: _fmtAddr(p.buyer.address)),
    ];

    if (p.curCd != 'PHP') {
      infoItems.add((
        label: 'Foreign Currency & BSP FX',
        value:
            '${p.curCd} @ FX ${p.fxRate.toStringAsFixed(4)} (Foreign Total: ${p.curCd} ${(p.foreignTotalAmountDue ?? 0.0).toStringAsFixed(2)})',
      ));
    }

    pdf.drawKeyValueGrid(infoItems, columns: 2);

    pdf.drawSectionHeader('Itemized Line Items');
    final tableRows = p.itemList.map((item) {
      final desc = StringBuffer(item.itemNm);
      if (item.itemCd.trim().isNotEmpty) {
        desc.write(' [${item.itemCd}]');
      }
      desc.write(' (${item.taxClassification}');
      if (item.atcCode != null && item.atcCode!.isNotEmpty) {
        desc.write(', ATC ${item.atcCode}');
      }
      desc.write(')');
      return <String>[
        '${item.lineNo}',
        desc.toString(),
        '${item.qty.toStringAsFixed(2)} ${item.unit}',
        _fmtAmount(item.unitCost),
        _fmtAmount(item.discountAmt),
        _fmtAmount(item.vatAmt),
        _fmtAmount(item.netSales + item.vatAmt),
      ];
    }).toList();

    pdf.drawTable(
      headers: const ['#', 'Description / Tax Class', 'Qty', 'Unit Cost', 'Discount', '12% VAT', 'Line Total'],
      columnWidths: const [24, 189.28, 56, 62, 56, 56, 80],
      rows: tableRows,
      rightAlignColumns: const {0, 2, 3, 4, 5, 6},
      fontSize: 7.8,
    );

    // Bottom block: Vector QR on left + Totals summary box on right.
    pdf.ensureSpace(148.0);
    final blockTop = pdf.cursorY;
    const qrSize = 96.0;
    final qrPayload = buildBirQrVerificationPayload(record);

    pdf.drawStrokedRect(
      x: pdf.margin,
      yTop: blockTop,
      width: 230.0,
      height: 132.0,
      lineWidth: 0.6,
      strokeRgb: const [0.80, 0.85, 0.90],
      fillRgb: const [0.98, 0.99, 1.0],
    );
    pdf.drawQrMatrix(
      qrPayload,
      x: pdf.margin + 8.0,
      yTop: blockTop + 10.0,
      size: qrSize,
    );
    pdf.drawText(
      'BIR EIS Verification QR',
      x: pdf.margin + 112.0,
      yTop: blockTop + 14.0,
      fontSize: 8.5,
      font: 'F2',
    );
    pdf.drawWrappedText(
      'BIR ACK: ${record.lastReceipt?.birAckId ?? 'PENDING'}\nStatus: ${record.status}\nCurrency: ${p.curCd}',
      x: pdf.margin + 112.0,
      yTop: blockTop + 28.0,
      maxWidth: 112.0,
      fontSize: 7.6,
      lineHeight: 11.0,
    );
    pdf.drawWrappedText(
      'JWS Digest: ${digest.length > 18 ? '${digest.substring(0, 18)}...' : digest}',
      x: pdf.margin + 112.0,
      yTop: blockTop + 76.0,
      maxWidth: 112.0,
      fontSize: 7.2,
      lineHeight: 10.0,
      font: 'F3',
    );

    final totalsX = pdf.margin + 242.0;
    final totalsW = pdf.contentWidth - 242.0;
    pdf.drawStrokedRect(
      x: totalsX,
      yTop: blockTop,
      width: totalsW,
      height: 132.0,
      lineWidth: 0.6,
      strokeRgb: const [0.80, 0.85, 0.90],
      fillRgb: const [1.0, 1.0, 1.0],
    );

    final summaryLines = <(String, String, bool)>[
      ('VATable Sales', _fmtAmount(s.vatableSales), false),
      ('VAT-Exempt Sales', _fmtAmount(s.vatExemptSales), false),
      ('Zero-Rated Sales', _fmtAmount(s.zeroRatedSales), false),
      ('Discounts (SC/PWD ${_fmtAmount(s.scPwdDiscountAmt)})', '-${_fmtAmount(s.totalDiscountAmt)}', false),
      ('12% Output VAT', _fmtAmount(s.vatAmt), false),
      if (s.otherChargesAmt > 0) ('Other Charges', _fmtAmount(s.otherChargesAmt), false),
      if (s.withholdingTaxAmt > 0) ('Less: CWT Withheld', '-${_fmtAmount(s.withholdingTaxAmt)}', false),
      ('TOTAL AMOUNT DUE (PHP)', _fmtAmount(s.totalAmountDue), true),
    ];

    var ty = blockTop + 9.0;
    for (final line in summaryLines) {
      if (line.$3) {
        pdf.drawHorizontalRule(
          x1: totalsX + 8.0,
          x2: totalsX + totalsW - 8.0,
          yTop: ty - 2.0,
          lineWidth: 0.9,
          rgb: const [0.04, 0.38, 0.35],
        );
        ty += 3.0;
      }
      pdf.drawText(
        line.$1,
        x: totalsX + 8.0,
        yTop: ty,
        fontSize: line.$3 ? 9.0 : 8.0,
        font: line.$3 ? 'F2' : 'F1',
        rgb: line.$3 ? const [0.04, 0.38, 0.35] : const [0.15, 0.20, 0.28],
      );
      pdf.drawRightAlignedText(
        line.$2,
        rightX: totalsX + totalsW - 8.0,
        yTop: ty,
        fontSize: line.$3 ? 9.2 : 8.0,
        font: line.$3 ? 'F2' : 'F1',
        rgb: line.$3 ? const [0.04, 0.38, 0.35] : const [0.06, 0.09, 0.16],
      );
      ty += 14.0;
    }

    pdf.advanceY(144.0);
    pdf.drawCenteredText(
      'Issued in compliance with RA 11976 (EOPT Act), RR No. 7-2024, and BIR EIS v2.01.',
      centerX: pdf.margin + pdf.contentWidth / 2.0,
      yTop: pdf.cursorY,
      fontSize: 7.8,
      rgb: const [0.40, 0.46, 0.54],
    );

    return pdf.buildBytes();
  }

  static Uint8List renderThermalPosPdf({
    required StoredInvoiceRecord record,
    List<CompliancePermitModel> permits = const [],
    bool provisionalOffline = false,
  }) {
    final p = record.payload;
    final s = p.summary;
    final isOffline = provisionalOffline || record.status == 'OFFLINE_OUTBOX';
    final estimatedHeight = math.max(540.0, 420.0 + p.itemList.length * 26.0);

    final pdf = PdfDocumentWriter.thermal80mm(
      pageHeight: estimatedHeight,
      title: 'POS Receipt ${p.compInvoiceId}',
    );
    final cx = pdf.pageWidth / 2.0;

    if (isOffline) {
      pdf.drawFilledRect(
        x: pdf.margin,
        yTop: pdf.cursorY,
        width: pdf.contentWidth,
        height: 15.0,
        fillRgb: const [1.0, 0.94, 0.80],
      );
      pdf.drawCenteredText(
        'PROVISIONAL OFFLINE - PENDING SYNC',
        centerX: cx,
        yTop: pdf.cursorY + 3.5,
        fontSize: 6.8,
        font: 'F2',
        rgb: const [0.60, 0.22, 0.02],
      );
      pdf.advanceY(18.0);
    }

    pdf.drawCenteredText(p.seller.regNm, centerX: cx, yTop: pdf.cursorY, fontSize: 8.6, font: 'F2');
    pdf.advanceY(11.0);
    if (p.seller.businessNm.isNotEmpty) {
      pdf.drawCenteredText(p.seller.businessNm, centerX: cx, yTop: pdf.cursorY, fontSize: 7.4);
      pdf.advanceY(10.0);
    }
    pdf.drawCenteredText(
      'TIN: ${p.seller.tin}-${p.seller.branchCd} (${p.seller.type})',
      centerX: cx,
      yTop: pdf.cursorY,
      fontSize: 7.2,
    );
    pdf.advanceY(10.0);
    pdf.cursorY = pdf.drawWrappedText(
      _fmtAddr(p.seller.address),
      x: pdf.margin,
      yTop: pdf.cursorY,
      maxWidth: pdf.contentWidth,
      fontSize: 7.0,
      lineHeight: 9.5,
    );

    final permitStr = permits
        .where((perm) => perm.status.toUpperCase() == 'ACTIVE')
        .map((perm) => '${perm.permitType} ${perm.permitNumber}')
        .join(' / ');
    if (permitStr.isNotEmpty) {
      pdf.cursorY = pdf.drawWrappedText(
        permitStr,
        x: pdf.margin,
        yTop: pdf.cursorY,
        maxWidth: pdf.contentWidth,
        fontSize: 6.8,
        lineHeight: 9.0,
      );
    }

    pdf.drawHorizontalRule(x1: pdf.margin, x2: pdf.pageWidth - pdf.margin, yTop: pdf.cursorY + 2.0);
    pdf.advanceY(6.0);
    pdf.drawCenteredText(_docTypeLabel(p.docType), centerX: cx, yTop: pdf.cursorY, fontSize: 8.4, font: 'F2');
    pdf.advanceY(12.0);

    void kvLine(String k, String v, {bool bold = false}) {
      final f = bold ? 'F4' : 'F3';
      pdf.drawText(k, x: pdf.margin, yTop: pdf.cursorY, fontSize: 7.2, font: f);
      pdf.drawRightAlignedText(v, rightX: pdf.pageWidth - pdf.margin, yTop: pdf.cursorY, fontSize: 7.2, font: f);
      pdf.advanceY(10.0);
    }

    kvLine('Inv No:', p.compInvoiceId);
    kvLine('Date:', p.issueDtm);
    kvLine('Buyer:', p.buyer.regNm);
    if (p.buyer.tin != null && p.buyer.tin!.isNotEmpty) {
      kvLine('Buyer TIN:', '${p.buyer.tin}-${p.buyer.branchCd ?? '0000'}');
    }

    pdf.drawHorizontalRule(x1: pdf.margin, x2: pdf.pageWidth - pdf.margin, yTop: pdf.cursorY + 1.0);
    pdf.advanceY(5.0);

    for (final item in p.itemList) {
      pdf.cursorY = pdf.drawWrappedText(
        item.itemNm,
        x: pdf.margin,
        yTop: pdf.cursorY,
        maxWidth: pdf.contentWidth,
        fontSize: 7.4,
        lineHeight: 9.5,
        font: 'F2',
      );
      kvLine(
        '${item.qty.toStringAsFixed(2)} x ${item.unitCost.toStringAsFixed(2)} (${item.taxClassification})',
        (item.netSales + item.vatAmt).toStringAsFixed(2),
      );
    }

    pdf.drawHorizontalRule(x1: pdf.margin, x2: pdf.pageWidth - pdf.margin, yTop: pdf.cursorY + 1.0);
    pdf.advanceY(5.0);

    kvLine('VATable Sales', s.vatableSales.toStringAsFixed(2));
    kvLine('VAT-Exempt Sales', s.vatExemptSales.toStringAsFixed(2));
    kvLine('Zero-Rated Sales', s.zeroRatedSales.toStringAsFixed(2));
    kvLine('12% VAT', s.vatAmt.toStringAsFixed(2));
    if (s.totalDiscountAmt > 0) kvLine('Discounts', '-${s.totalDiscountAmt.toStringAsFixed(2)}');
    if (s.withholdingTaxAmt > 0) kvLine('Less CWT', '-${s.withholdingTaxAmt.toStringAsFixed(2)}');

    pdf.drawHorizontalRule(x1: pdf.margin, x2: pdf.pageWidth - pdf.margin, yTop: pdf.cursorY + 1.0);
    pdf.advanceY(5.0);
    kvLine('TOTAL DUE (PHP)', s.totalAmountDue.toStringAsFixed(2), bold: true);
    if (p.curCd != 'PHP') {
      kvLine('FX (${p.curCd} @ ${p.fxRate.toStringAsFixed(2)})', (p.foreignTotalAmountDue ?? 0.0).toStringAsFixed(2));
    }
    pdf.drawHorizontalRule(x1: pdf.margin, x2: pdf.pageWidth - pdf.margin, yTop: pdf.cursorY + 1.0);
    pdf.advanceY(6.0);

    const qrSize = 86.0;
    pdf.drawQrMatrix(
      buildBirQrVerificationPayload(record),
      x: cx - qrSize / 2.0,
      yTop: pdf.cursorY,
      size: qrSize,
    );
    pdf.advanceY(qrSize + 6.0);

    pdf.drawCenteredText('EIS ID: ${p.eisUniqueId}', centerX: cx, yTop: pdf.cursorY, fontSize: 6.4, font: 'F3');
    pdf.advanceY(9.0);
    pdf.drawCenteredText('ACK: ${record.lastReceipt?.birAckId ?? record.status}', centerX: cx, yTop: pdf.cursorY, fontSize: 6.6, font: 'F3');
    pdf.advanceY(9.0);
    final digest = record.aesEnvelope.sha256Digest;
    if (digest.isNotEmpty) {
      pdf.drawCenteredText(
        'JWS/SHA: ${digest.length > 20 ? '${digest.substring(0, 20)}...' : digest}',
        centerX: cx,
        yTop: pdf.cursorY,
        fontSize: 6.2,
        font: 'F3',
      );
    }

    return pdf.buildBytes();
  }

  static Uint8List renderForm2307FromRecord(StoredInvoiceRecord record) =>
      renderForm2307FromMap(generateBirForm2307(record));

  static Uint8List renderForm2307FromMap(Map<String, dynamic> data) {
    final payor = (data['payor'] as Map?) ?? const {};
    final payee = (data['payee'] as Map?) ?? const {};
    final lines = ((data['lines'] as List?) ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final totalBase = lines.fold<double>(
      0.0,
      (sum, ln) => sum + ((ln['totalIncomePayment'] as num?)?.toDouble() ?? 0.0),
    );
    final totalWithheld = (data['totalTaxWithheld'] as num?)?.toDouble() ?? 0.0;
    final period = '${data['periodFrom'] ?? ''} to ${data['periodTo'] ?? ''}';

    return renderForm2307Pdf(
      payorName: payor['name']?.toString() ?? '',
      payorTin: '${payor['tin'] ?? ''}-${payor['branchCd'] ?? '0000'}',
      payeeName: payee['name']?.toString() ?? '',
      payeeTin: '${payee['tin'] ?? ''}-${payee['branchCd'] ?? '0000'}',
      period: period,
      items: lines,
      totalTaxBase: totalBase,
      totalTaxWithheld: totalWithheld,
      payorAddress: payor['address']?.toString(),
      payeeAddress: payee['address']?.toString(),
      referenceInvoice: data['referenceInvoice']?.toString(),
      eisUniqueId: data['eisUniqueId']?.toString(),
    );
  }

  static Uint8List renderForm2307Pdf({
    required String payorName,
    required String payorTin,
    required String payeeName,
    required String payeeTin,
    required String period,
    required List<Map<String, dynamic>> items,
    required double totalTaxBase,
    required double totalTaxWithheld,
    String? payorAddress,
    String? payeeAddress,
    String? referenceInvoice,
    String? eisUniqueId,
  }) {
    final pdf = PdfDocumentWriter.a4Portrait(
      title: 'BIR Form No. 2307 - $period',
    );
    pdf.drawTitleBanner(
      title: 'BIR FORM NO. 2307',
      subtitle: 'Certificate of Creditable Tax Withheld at Source | Period: $period',
      badgeText: 'EWT CERTIFICATE',
    );

    pdf.drawKeyValueGrid([
      (label: 'Payor (Withholding Agent)', value: payorName),
      (label: 'Payor TIN', value: payorTin),
      if (payorAddress != null && payorAddress.isNotEmpty)
        (label: 'Payor Address', value: payorAddress),
      (label: 'Payee', value: payeeName),
      (label: 'Payee TIN', value: payeeTin),
      if (payeeAddress != null && payeeAddress.isNotEmpty)
        (label: 'Payee Address', value: payeeAddress),
      if (referenceInvoice != null && referenceInvoice.isNotEmpty)
        (label: 'Reference Invoice', value: referenceInvoice),
      if (eisUniqueId != null && eisUniqueId.isNotEmpty)
        (label: 'EIS Unique ID', value: eisUniqueId),
    ]);

    pdf.drawSectionHeader('Details of Income Payments and Creditable Tax Withheld');
    final rows = items.map((ln) {
      final atc = ln['atcCode']?.toString() ?? 'WC160';
      final desc = ln['description']?.toString() ?? '';
      final m1 = (ln['month1Base'] as num?)?.toDouble() ?? 0.0;
      final m2 = (ln['month2Base'] as num?)?.toDouble() ?? 0.0;
      final m3 = (ln['month3Base'] as num?)?.toDouble() ?? 0.0;
      final base = (ln['totalIncomePayment'] as num?)?.toDouble() ??
          (ln['taxBase'] as num?)?.toDouble() ??
          (m1 + m2 + m3);
      final ratePct = (ln['taxRatePct'] as num?)?.toDouble() ??
          (((ln['rate'] as num?)?.toDouble() ?? 0.0) * 100);
      final withheld = (ln['taxWithheld'] as num?)?.toDouble() ?? 0.0;
      return <String>[
        atc,
        desc,
        m1.toStringAsFixed(2),
        m2.toStringAsFixed(2),
        m3.toStringAsFixed(2),
        base.toStringAsFixed(2),
        '${ratePct.toStringAsFixed(1)}%',
        withheld.toStringAsFixed(2),
      ];
    }).toList();

    rows.add([
      'TOTAL',
      'Total Creditable Withholding Tax',
      '',
      '',
      '',
      _fmtAmount(totalTaxBase),
      '',
      _fmtAmount(totalTaxWithheld),
    ]);

    pdf.drawTable(
      headers: const ['ATC', 'Income Payment', 'Month 1', 'Month 2', 'Month 3', 'Total Base', 'Rate', 'Tax Withheld'],
      columnWidths: const [46, 145.28, 52, 52, 52, 70, 36, 70],
      rows: rows,
      rightAlignColumns: const {2, 3, 4, 5, 6, 7},
      fontSize: 7.6,
    );

    return pdf.buildBytes();
  }

  static Uint8List renderForm2306Pdf(Form2306CertificateResult cert) {
    final pdf = PdfDocumentWriter.a4Portrait(
      title: 'BIR Form No. 2306 - ${cert.certificateNo}',
    );
    pdf.drawTitleBanner(
      title: 'BIR FORM NO. 2306',
      subtitle: 'Certificate of Final Tax Withheld at Source | Cert No: ${cert.certificateNo}',
      badgeText: 'FINAL TAX (FWT)',
    );

    pdf.drawKeyValueGrid([
      (label: 'Taxable Period', value: cert.period),
      (label: 'Certificate No.', value: cert.certificateNo),
      (label: 'Payor (Withholding Agent)', value: cert.payorName),
      (label: 'Payor TIN', value: cert.payorTin),
      (label: 'Payee', value: cert.payeeName),
      (label: 'Payee TIN', value: cert.payeeTin),
    ]);

    pdf.drawSectionHeader('Final Withholding Tax Schedule');
    final rows = cert.lines
        .map(
          (ln) => <String>[
            ln.atcCode,
            ln.description,
            _fmtAmount(ln.taxBase),
            '${(ln.taxRate * 100).toStringAsFixed(2)}%',
            _fmtAmount(ln.finalTaxWithheld),
          ],
        )
        .toList();

    rows.add([
      'TOTAL',
      'Total Final Tax Withheld at Source',
      _fmtAmount(cert.totalTaxBase),
      '',
      _fmtAmount(cert.totalFinalTaxWithheld),
    ]);

    pdf.drawTable(
      headers: const ['ATC', 'Nature of Income Payment', 'Tax Base (PHP)', 'Rate', 'Final Tax Withheld'],
      columnWidths: const [56, 237.28, 90, 50, 90],
      rows: rows,
      rightAlignColumns: const {2, 3, 4},
    );

    return pdf.buildBytes();
  }

  static Uint8List renderForm2550QPdf(
    Form2550qReportModel report, {
    String? taxpayerName,
  }) {
    final tpName = (taxpayerName != null && taxpayerName.isNotEmpty)
        ? taxpayerName
        : report.taxpayerName;
    final pdf = PdfDocumentWriter.a4Portrait(
      title: 'BIR Form 2550Q - ${report.period}',
    );
    pdf.drawTitleBanner(
      title: 'BIR FORM 2550Q - QUARTERLY VAT RETURN',
      subtitle: 'Taxpayer: $tpName | TIN: ${report.taxpayerTin} | RDO ${report.rdoCode}',
      badgeText: report.period,
    );

    pdf.drawKeyValueGrid([
      (label: 'Registered Taxpayer', value: tpName),
      (label: 'TIN / RDO Code', value: '${report.taxpayerTin}-0000 / RDO ${report.rdoCode}'),
      (label: 'Taxable Quarter', value: report.period),
      (label: 'Source Documents', value: '${report.salesDocCount} Sales, ${report.purchaseDocCount} Purchases'),
    ]);

    pdf.drawSectionHeader('Summary of VATable Sales, Purchases, and Net VAT Payable');
    pdf.drawTable(
      headers: const ['BIR Line', 'Schedule Description', 'Amount (PHP)'],
      columnWidths: const [70, 323.28, 130],
      rightAlignColumns: const {2},
      rows: [
        ['15A', 'Vatable Sales / Receipts - Private', _fmtAmount(report.vatableSales)],
        ['16A', 'Sales to Government', _fmtAmount(report.govtSales)],
        ['17', 'Zero-Rated Sales', _fmtAmount(report.zeroRatedSales)],
        ['18', 'VAT-Exempt Sales', _fmtAmount(report.vatExemptSales)],
        ['19A', 'Total Sales / Receipts', _fmtAmount(report.totalSales)],
        ['19B', 'Total Output VAT', _fmtAmount(report.totalOutputVat)],
        ['21E', 'Domestic Purchases of Goods', _fmtAmount(report.domesticPurchasesGoods)],
        ['21I', 'Domestic Purchases of Services', _fmtAmount(report.domesticPurchasesServices)],
        ['22', 'Total Allowable Input VAT', _fmtAmount(report.totalInputVat)],
        ['25', 'Net VAT Payable / (Overpayment)', _fmtAmount(report.netVatPayable)],
        ['26', 'Excess Input VAT Carried Over', _fmtAmount(report.excessInputVatCredit)],
      ],
    );

    return pdf.buildBytes();
  }

  static Uint8List renderForm1601EQPdf(
    Form1601eqReportModel report, {
    String? taxpayerName,
  }) {
    final tpName = (taxpayerName != null && taxpayerName.isNotEmpty)
        ? taxpayerName
        : report.taxpayerName;
    final pdf = PdfDocumentWriter.a4Portrait(
      title: 'BIR Form 1601-EQ - ${report.period}',
    );
    pdf.drawTitleBanner(
      title: 'BIR FORM 1601-EQ - QUARTERLY EWT RETURN',
      subtitle: 'Withholding Agent: $tpName | TIN: ${report.taxpayerTin} | RDO ${report.rdoCode}',
      badgeText: report.period,
    );

    pdf.drawKeyValueGrid([
      (label: 'Withholding Agent', value: tpName),
      (label: 'TIN / RDO', value: '${report.taxpayerTin}-0000 / RDO ${report.rdoCode}'),
      (label: 'Quarter / Period', value: report.period),
      (label: 'Total Remittance Due', value: _fmtAmount(report.totalTaxWithheld)),
    ]);

    pdf.drawSectionHeader('ATC Breakdown (Reconciled to QAP .DAT)');
    final rows = report.rows
        .map(
          (r) => <String>[
            r.atcCode,
            r.description,
            '${(r.rate * 100).toStringAsFixed(2)}%',
            _fmtAmount(r.taxBase),
            _fmtAmount(r.taxWithheld),
            '${r.documentCount}',
          ],
        )
        .toList();

    rows.add([
      'TOTAL',
      'Total Quarterly Expanded Withholding Tax',
      '',
      _fmtAmount(report.totalTaxBase),
      _fmtAmount(report.totalTaxWithheld),
      '${report.rows.fold<int>(0, (s, r) => s + r.documentCount)}',
    ]);

    pdf.drawTable(
      headers: const ['ATC', 'Nature of Income Payment', 'Rate', 'Tax Base (PHP)', 'Tax Withheld (PHP)', 'Docs'],
      columnWidths: const [52, 209.28, 46, 90, 90, 36],
      rows: rows,
      rightAlignColumns: const {2, 3, 4, 5},
    );

    return pdf.buildBytes();
  }

  static Uint8List renderAnnual1604Pdf(
    Annual1604ReturnResult report, {
    String? taxpayerName,
  }) {
    final tpName = (taxpayerName != null && taxpayerName.isNotEmpty)
        ? taxpayerName
        : report.taxpayerName;
    final pdf = PdfDocumentWriter.a4Portrait(
      title: 'BIR Form ${report.formCode} (${report.taxYear})',
    );
    pdf.drawTitleBanner(
      title: 'BIR FORM ${report.formCode} - ANNUAL ALPHALIST',
      subtitle: 'Withholding Agent: $tpName | TIN: ${report.taxpayerTin}-0000',
      badgeText: 'TAX YEAR ${report.taxYear}',
    );

    pdf.drawKeyValueGrid([
      (label: 'Withholding Agent', value: tpName),
      (label: 'TIN / Form Code', value: '${report.taxpayerTin}-0000 (${report.formCode})'),
      (label: 'Total Income Payments', value: _fmtAmount(report.totalIncomePayment)),
      (label: 'Total Tax Withheld', value: _fmtAmount(report.totalTaxWithheld)),
    ]);

    pdf.drawSectionHeader('Annual Alphalist of Payees');
    final rows = report.rows
        .map(
          (r) => <String>[
            '${r.seq}',
            '${r.supplierTin}-${r.supplierBranchCd}',
            r.supplierName,
            r.atcCode,
            _fmtAmount(r.incomePayment),
            '${(r.taxRate * 100).toStringAsFixed(2)}%',
            _fmtAmount(r.taxWithheld),
          ],
        )
        .toList();

    rows.add([
      '',
      'TOTAL',
      'Total Annual Alphalist Summary (${report.rows.length} row(s))',
      '',
      _fmtAmount(report.totalIncomePayment),
      '',
      _fmtAmount(report.totalTaxWithheld),
    ]);

    pdf.drawTable(
      headers: const ['Seq', 'Payee TIN', 'Payee Name', 'ATC', 'Income Payment', 'Rate', 'Tax Withheld'],
      columnWidths: const [28, 76, 151.28, 46, 86, 44, 92],
      rows: rows,
      rightAlignColumns: const {0, 4, 5, 6},
      fontSize: 7.7,
    );

    return pdf.buildBytes();
  }

  static Uint8List renderTrialBalancePdf({
    required List<TrialBalanceRow> rows,
    required String taxpayerName,
    required String taxpayerTin,
    String? periodLabel,
  }) {
    final pdf = PdfDocumentWriter.a4Portrait(
      title: 'CAS Trial Balance - $taxpayerName',
    );
    pdf.drawTitleBanner(
      title: 'CAS GENERAL LEDGER TRIAL BALANCE',
      subtitle: 'Taxpayer: $taxpayerName | TIN: $taxpayerTin | Period: ${periodLabel ?? 'All Posted Periods'}',
      badgeText: 'PFRS / CAS',
    );

    var totalDr = 0.0;
    var totalCr = 0.0;
    final tableRows = rows.map((r) {
      totalDr += r.debitTotal;
      totalCr += r.creditTotal;
      return <String>[
        r.accountCode,
        r.accountName,
        r.category,
        _fmtAmount(r.debitTotal),
        _fmtAmount(r.creditTotal),
        _fmtAmount(r.netBalance),
      ];
    }).toList();

    tableRows.add([
      '',
      'TOTAL TRIAL BALANCE',
      (totalDr - totalCr).abs() <= 0.01 ? 'BALANCED' : 'VARIANCE',
      _fmtAmount(totalDr),
      _fmtAmount(totalCr),
      _fmtAmount(totalDr - totalCr),
    ]);

    pdf.drawTable(
      headers: const ['Code', 'Account Title', 'Category', 'Debit (PHP)', 'Credit (PHP)', 'Net Balance'],
      columnWidths: const [44, 179.28, 60, 80, 80, 80],
      rows: tableRows,
      rightAlignColumns: const {3, 4, 5},
      fontSize: 7.8,
    );

    return pdf.buildBytes();
  }

  static Uint8List renderIncomeStatementPdf(
    PfrsIncomeStatementModel report, {
    String? taxpayerName,
    required String taxpayerTin,
  }) {
    final tpName = (taxpayerName != null && taxpayerName.isNotEmpty)
        ? taxpayerName
        : report.taxpayerName;
    final pdf = PdfDocumentWriter.a4Portrait(
      title: 'PFRS Income Statement - $tpName',
    );
    pdf.drawTitleBanner(
      title: 'PFRS STATEMENT OF COMPREHENSIVE INCOME',
      subtitle: 'Taxpayer: $tpName | TIN: $taxpayerTin | Period: ${report.periodLabel}',
      badgeText: 'INCOME STATEMENT',
    );

    final rows = <List<String>>[
      for (final l in report.revenueLines)
        ['REVENUE', l.accountCode, l.label, _fmtAmount(l.amount)],
      for (final l in report.contraRevenueLines)
        ['CONTRA-REV', l.accountCode, l.label, '-${_fmtAmount(l.amount)}'],
      ['SUBTOTAL', '', 'Net Revenue', _fmtAmount(report.netRevenue)],
      for (final l in report.expenseLines)
        ['EXPENSE', l.accountCode, l.label, _fmtAmount(l.amount)],
      ['SUBTOTAL', '', 'Total Operating & Cost Expenses', _fmtAmount(report.totalExpenses)],
      ['NET INCOME', '', 'Net Income / (Loss) for the Period', _fmtAmount(report.netIncome)],
    ];

    pdf.drawTable(
      headers: const ['Section', 'Code', 'Account Title', 'Amount (PHP)'],
      columnWidths: const [74, 52, 267.28, 130],
      rows: rows,
      rightAlignColumns: const {3},
    );

    return pdf.buildBytes();
  }

  static Uint8List renderBalanceSheetPdf(
    PfrsBalanceSheetModel report, {
    String? taxpayerName,
    required String taxpayerTin,
  }) {
    final tpName = (taxpayerName != null && taxpayerName.isNotEmpty)
        ? taxpayerName
        : report.taxpayerName;
    final pdf = PdfDocumentWriter.a4Portrait(
      title: 'PFRS Balance Sheet - $tpName',
    );
    pdf.drawTitleBanner(
      title: 'PFRS STATEMENT OF FINANCIAL POSITION (BALANCE SHEET)',
      subtitle: 'Taxpayer: $tpName | TIN: $taxpayerTin | ${report.asOfLabel}',
      badgeText: report.isBalanced ? 'BALANCED' : 'UNBALANCED',
    );

    final rows = <List<String>>[
      for (final l in report.assetLines)
        ['ASSET', l.accountCode, l.label, _fmtAmount(l.amount)],
      ['TOTAL', '', 'Total Assets', _fmtAmount(report.totalAssets)],
      for (final l in report.liabilityLines)
        ['LIABILITY', l.accountCode, l.label, _fmtAmount(l.amount)],
      ['SUBTOTAL', '', 'Total Liabilities', _fmtAmount(report.totalLiabilities)],
      for (final l in report.equityLines)
        ['EQUITY', l.accountCode, l.label, _fmtAmount(l.amount)],
      ['SUBTOTAL', '', 'Total Equity', _fmtAmount(report.totalEquity)],
      ['CHECK', '', 'Total Liabilities + Equity', _fmtAmount(report.totalLiabilities + report.totalEquity)],
    ];

    pdf.drawTable(
      headers: const ['Section', 'Code', 'Account Title', 'Amount (PHP)'],
      columnWidths: const [74, 52, 267.28, 130],
      rows: rows,
      rightAlignColumns: const {3},
    );

    return pdf.buildBytes();
  }

  static Uint8List renderAgingSchedulePdf(
    AgingReportResult report, {
    required String taxpayerName,
    required String taxpayerTin,
  }) {
    final kindLabel =
        report.direction == 'SALES' ? 'ACCOUNTS RECEIVABLE (AR)' : 'ACCOUNTS PAYABLE (AP)';
    final pdf = PdfDocumentWriter.a4Landscape(
      title: '$kindLabel Aging Schedule - $taxpayerName',
    );
    pdf.drawTitleBanner(
      title: '$kindLabel AGING SCHEDULE',
      subtitle: 'Taxpayer: $taxpayerName | TIN: $taxpayerTin | As Of: ${report.asOfDate}',
      badgeText: report.direction,
    );

    pdf.drawKeyValueGrid([
      (label: 'Current', value: _fmtAmount(report.currentAmt)),
      (label: '1-30 Days Past Due', value: _fmtAmount(report.days1To30Amt)),
      (label: '31-60 Days Past Due', value: _fmtAmount(report.days31To60Amt)),
      (label: '61-90 Days Past Due', value: _fmtAmount(report.days61To90Amt)),
      (label: '90+ Days Past Due', value: _fmtAmount(report.days90PlusAmt)),
      (label: 'Total Open Balance', value: _fmtAmount(report.totalOpenAmt)),
    ], columns: 3);

    pdf.drawSectionHeader('Counterparty Aging Summary');
    final cpRows = report.counterpartyRows
        .map(
          (r) => <String>[
            r.counterpartyName,
            r.counterpartyTin ?? 'N/A',
            _fmtAmount(r.currentAmt),
            _fmtAmount(r.days1To30Amt),
            _fmtAmount(r.days31To60Amt),
            _fmtAmount(r.days61To90Amt),
            _fmtAmount(r.days90PlusAmt),
            _fmtAmount(r.totalOpenAmt),
          ],
        )
        .toList();
    if (cpRows.isNotEmpty) {
      pdf.drawTable(
        headers: const ['Counterparty', 'TIN', 'Current', '1-30d', '31-60d', '61-90d', '90+d', 'Total Open'],
        columnWidths: const [185.89, 72, 84, 84, 84, 84, 84, 92],
        rows: cpRows,
        rightAlignColumns: const {2, 3, 4, 5, 6, 7},
        fontSize: 7.8,
      );
    }

    pdf.drawSectionHeader('Open Invoice Detail');
    final itemRows = report.items
        .map(
          (i) => <String>[
            i.compInvoiceId,
            i.counterpartyName,
            i.issueDate,
            i.dueDate,
            '${i.daysPastDue}',
            i.bucket,
            _fmtAmount(i.originalDuePhp),
            _fmtAmount(i.settledPhp),
            _fmtAmount(i.openBalancePhp),
          ],
        )
        .toList();
    pdf.drawTable(
      headers: const ['Invoice No.', 'Counterparty', 'Issue Date', 'Due Date', 'DPD', 'Bucket', 'Original Due', 'Settled', 'Open Balance'],
      columnWidths: const [90, 165.89, 66, 66, 36, 76, 90, 86, 94],
      rows: itemRows,
      rightAlignColumns: const {4, 6, 7, 8},
      fontSize: 7.6,
    );

    return pdf.buildBytes();
  }

  static Uint8List renderCasAnnexAuditPdf(
    CasAnnexReadinessReport report, {
    String? taxpayerName,
    String? taxpayerTin,
  }) {
    final tpName = (taxpayerName != null && taxpayerName.isNotEmpty)
        ? taxpayerName
        : report.taxpayerName;
    final tpTin = (taxpayerTin != null && taxpayerTin.isNotEmpty)
        ? taxpayerTin
        : report.taxpayerTin;
    final pdf = PdfDocumentWriter.a4Portrait(
      title: 'CAS Annex A-F Audit - $tpTin',
    );
    pdf.drawTitleBanner(
      title: 'CAS ANNEX A-F & EAFS READINESS AUDIT',
      subtitle: 'Taxpayer: $tpName | TIN: $tpTin | Score: ${report.overallScore}/${report.maxScore}',
      badgeText: report.isEafsReady ? 'EAFS READY' : 'ACTION REQUIRED',
    );

    pdf.drawKeyValueGrid([
      (label: 'Taxpayer Name', value: tpName),
      (label: 'Taxpayer TIN', value: tpTin),
      (label: 'Readiness Score', value: '${report.overallScore} / ${report.maxScore}'),
      (label: 'eAFS Filing Status', value: report.isEafsReady ? 'READY' : 'INCOMPLETE'),
    ]);

    pdf.drawSectionHeader('BIR CAS Annex Verification Checks');
    final rows = report.checks
        .map(
          (c) => <String>[
            c.code,
            c.title,
            c.passed ? 'PASS' : 'FAIL',
            c.details,
          ],
        )
        .toList();

    pdf.drawTable(
      headers: const ['Code', 'Annex Requirement', 'Result', 'Audit Evidence'],
      columnWidths: const [115, 145, 48, 215.28],
      rows: rows,
      fontSize: 7.8,
    );

    return pdf.buildBytes();
  }

  // Gene - Dec, 30, 2026: render 3-way reconciliation summary and itemized exceptions as PDF 1.4
  static Uint8List renderReconciliationPdf(
    ReconciliationRunModel run, {
    required String taxpayerName,
    required String taxpayerTin,
  }) {
    final pdf = PdfDocumentWriter.a4Landscape(
      title: '3-Way Reconciliation - ${run.periodLabel}',
    );
    pdf.drawTitleBanner(
      title: '3-WAY FINANCIAL & BIR EIS RECONCILIATION REPORT',
      subtitle:
          'Taxpayer: $taxpayerName | TIN: $taxpayerTin | Period: ${run.periodLabel} | Run ID: ${run.id}',
      badgeText: run.status,
    );

    pdf.drawKeyValueGrid([
      (label: 'ERP Control Rows', value: '${run.erpControlCount}'),
      (label: 'ERP Control Total Due', value: _fmtAmount(run.erpControlTotalDue)),
      (label: 'Middleware Invoices', value: '${run.middlewareCount}'),
      (
        label: 'BIR Status (TX / Queue / Rej)',
        value:
            '${run.birTransmittedCount} / ${run.queuedCount} / ${run.rejectedCount}',
      ),
      (label: 'ERP Net Sales', value: _fmtAmount(run.erpNetSales)),
      (label: 'BIR Transmitted Net Sales', value: _fmtAmount(run.birNetSales)),
      (label: 'CAS Sales Journal Total', value: _fmtAmount(run.casSalesTotal)),
      (label: 'Discrepancy Count', value: '${run.discrepancyCount}'),
      (label: 'Net Variance', value: _fmtAmount(run.varianceAmt)),
    ], columns: 3);

    pdf.drawSectionHeader(
      'Itemized 3-Way Exceptions (${run.exceptions.length})',
    );

    if (run.exceptions.isEmpty) {
      pdf.ensureSpace(28.0);
      pdf.drawStrokedRect(
        x: pdf.margin,
        yTop: pdf.cursorY,
        width: pdf.contentWidth,
        height: 22.0,
        lineWidth: 0.7,
        strokeRgb: const [0.12, 0.55, 0.34],
        fillRgb: const [0.94, 0.99, 0.96],
      );
      pdf.drawText(
        'No 3-way reconciliation discrepancies found for this period.',
        x: pdf.margin + 10.0,
        yTop: pdf.cursorY + 6.0,
        fontSize: 8.6,
        font: 'F2',
        rgb: const [0.08, 0.42, 0.25],
      );
      pdf.advanceY(26.0);
    } else {
      final rows = run.exceptions
          .map(
            (e) => <String>[
              e.category,
              e.invoiceNo,
              e.eisUniqueId ?? '-',
              _fmtAmount(e.erpNetSales),
              _fmtAmount(e.eisNetSales),
              _fmtAmount(e.erpTotalDue),
              _fmtAmount(e.eisTotalDue),
              _fmtAmount(e.variancePhp),
              e.detail,
            ],
          )
          .toList();

      pdf.drawTable(
        headers: const [
          'Category',
          'Invoice No.',
          'EIS Unique ID',
          'ERP Net',
          'EIS Net',
          'ERP Total',
          'EIS Total',
          'Variance',
          'Detail',
        ],
        columnWidths: const [92, 68, 76, 60, 60, 62, 62, 60, 229.89],
        rows: rows,
        rightAlignColumns: const {3, 4, 5, 6, 7},
        fontSize: 7.1,
      );
    }

    return pdf.buildBytes();
  }
}
