// Gene - Dec, 25, 2026: printable A4 BIR EOPT invoice and 80mm thermal POS receipt renderer with embedded SVG QR
import '../../models/ies_models.dart';
import '../../models/middleware_models.dart';
import 'bir_eis_schema.dart';
import 'qr_matrix_encoder.dart';

String _esc(String raw) => raw
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

String _fmtPhp(double amount) {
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
  return '${neg ? '-' : ''}PHP $intPart.${parts[1]}';
}

String _docTypeTitle(String docType) => switch (docType) {
      '01' => 'SALES INVOICE',
      '02' => 'SERVICE INVOICE',
      '03' => 'CREDIT MEMO',
      '04' => 'DEBIT MEMO',
      _ => 'ELECTRONIC INVOICE',
    };

String _correctionLabel(String? cd) => switch (cd) {
      '01' => '01 - Sales Return / Cancellation',
      '02' => '02 - Discount / Price Adjustment',
      '03' => '03 - Quantity / Clerical Error',
      '04' => '04 - Other BIR Adjustment',
      _ => cd ?? '',
    };

String _formatAddress(BirAddress? addr) {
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

/// Builds a compact BIR EIS v2.01 verification string for QR encoding.
String buildBirQrVerificationPayloadFromPayload(
  BirEisPayloadV201 payload, {
  String? digestHex,
}) {
  final digest = (digestHex ?? '').trim();
  final shortDigest = digest.length > 12 ? digest.substring(0, 12) : digest;
  return [
    'BIR-EIS',
    payload.schemaVer,
    payload.eisUniqueId,
    '${payload.seller.tin}-${payload.seller.branchCd}',
    payload.docType,
    payload.issueDtm,
    payload.summary.totalAmountDue.toStringAsFixed(2),
    shortDigest.toUpperCase(),
  ].join('|');
}

String buildBirQrVerificationPayload(StoredInvoiceRecord record) =>
    buildBirQrVerificationPayloadFromPayload(
      record.payload,
      digestHex: record.aesEnvelope.sha256Digest,
    );

String buildBirQrVerificationPayloadForModel(StoredInvoiceModel model) =>
    buildBirQrVerificationPayloadFromPayload(
      BirEisPayloadV201.fromJson(model.payload),
      digestHex: model.aesEnvelope['sha256Digest']?.toString(),
    );

String _renderEoptInvoiceCore({
  required BirEisPayloadV201 payload,
  required String status,
  required String sourceSystem,
  String? birAckId,
  String? ackCode,
  String? sha256Digest,
  List<CompliancePermitModel> permits = const [],
}) {
  final qrString = buildBirQrVerificationPayloadFromPayload(
    payload,
    digestHex: sha256Digest,
  );
  final qrSvg = qrMatrixToSvg(encodeQrCode(qrString), quietZone: 3, modulePx: 3);
  final s = payload.summary;
  final title = _docTypeTitle(payload.docType);
  final isMemo = payload.docType == '03' || payload.docType == '04';

  final activePermits = permits
      .where((p) => p.status.toUpperCase() == 'ACTIVE')
      .map((p) => '${_esc(p.permitType)}: ${_esc(p.permitNumber)} (RDO ${_esc(p.rdoCode)})')
      .join(' | ');

  final rowsHtml = StringBuffer();
  for (final item in payload.itemList) {
    rowsHtml.writeln('''
      <tr>
        <td class="num">${item.lineNo}</td>
        <td>
          <strong>${_esc(item.itemNm)}</strong>
          <div class="sub">${_esc(item.itemCd)} &middot; ${_esc(item.taxClassification)}${item.atcCode != null ? ' &middot; ATC ${_esc(item.atcCode!)}' : ''}</div>
        </td>
        <td class="num">${item.qty.toStringAsFixed(2)} ${_esc(item.unit)}</td>
        <td class="num">${_fmtPhp(item.unitCost)}</td>
        <td class="num">${_fmtPhp(item.discountAmt)}</td>
        <td class="num">${_fmtPhp(item.vatAmt)}</td>
        <td class="num"><strong>${_fmtPhp(item.netSales + item.vatAmt)}</strong></td>
      </tr>
    ''');
  }

  return '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>${_esc(title)} - ${_esc(payload.compInvoiceId)}</title>
<style>
  @page { size: A4; margin: 14mm; }
  * { box-sizing: border-box; print-color-adjust: exact; -webkit-print-color-adjust: exact; }
  body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; color: #0f172a; font-size: 10pt; margin: 0; padding: 16px; background: #fff; }
  .sheet { max-width: 794px; margin: 0 auto; border: 1px solid #cbd5e1; border-radius: 10px; padding: 24px; }
  .header { display: flex; justify-content: space-between; gap: 16px; border-bottom: 2px solid #0a6259; padding-bottom: 14px; }
  .seller h1 { margin: 0 0 4px 0; font-size: 16pt; color: #0a6259; }
  .seller .meta { font-size: 9pt; color: #475569; line-height: 1.45; }
  .doc-box { text-align: right; }
  .doc-badge { display: inline-block; background: #0a6259; color: #fff; font-weight: 700; padding: 5px 12px; border-radius: 6px; font-size: 11pt; letter-spacing: 0.4px; }
  .doc-meta { margin-top: 8px; font-size: 9pt; color: #334155; line-height: 1.5; }
  .grid-2 { display: grid; grid-template-columns: 1.3fr 1fr; gap: 14px; margin-top: 14px; }
  .panel { border: 1px solid #e2e8f0; border-radius: 8px; padding: 10px 12px; background: #f8fafc; }
  .panel h2 { margin: 0 0 6px 0; font-size: 8.5pt; text-transform: uppercase; letter-spacing: 0.6px; color: #475569; }
  .memo-banner { margin-top: 12px; padding: 8px 12px; border-radius: 6px; border: 1px solid #f59e0b; background: #fffbeb; font-size: 9pt; color: #92400e; }
  table { width: 100%; border-collapse: collapse; margin-top: 14px; font-size: 9pt; }
  th, td { border-bottom: 1px solid #e2e8f0; padding: 7px 6px; text-align: left; vertical-align: top; }
  th { background: #f1f5f9; color: #0f172a; font-weight: 600; font-size: 8.5pt; }
  .num { text-align: right; white-space: nowrap; }
  .sub { font-size: 8pt; color: #64748b; margin-top: 2px; }
  .footer-grid { display: grid; grid-template-columns: 1fr 1.15fr; gap: 16px; margin-top: 16px; align-items: start; }
  .totals table { margin-top: 0; }
  .totals td { padding: 4px 6px; border-bottom: 1px solid #f1f5f9; }
  .totals tr.grand td { border-top: 2px solid #0a6259; border-bottom: none; font-size: 11pt; font-weight: 700; color: #0a6259; padding-top: 8px; }
  .qr-box { display: flex; gap: 12px; align-items: center; border: 1px solid #e2e8f0; border-radius: 8px; padding: 10px; background: #f8fafc; }
  .qr-svg svg { width: 108px; height: 108px; display: block; }
  .qr-text { font-size: 8pt; color: #475569; line-height: 1.45; word-break: break-all; }
  .compliance-footer { margin-top: 16px; padding-top: 10px; border-top: 1px dashed #cbd5e1; font-size: 8pt; color: #64748b; text-align: center; }
  @media print { body { padding: 0; } .sheet { border: none; padding: 0; } }
</style>
</head>
<body>
<div class="sheet">
  <div class="header">
    <div class="seller">
      <h1>${_esc(payload.seller.regNm)}</h1>
      <div class="meta">
        ${payload.seller.businessNm.isNotEmpty ? '<strong>Trade Name:</strong> ${_esc(payload.seller.businessNm)}<br>' : ''}
        <strong>TIN:</strong> ${_esc(payload.seller.tin)}-${_esc(payload.seller.branchCd)} (${_esc(payload.seller.type)} Reg.)<br>
        ${_esc(_formatAddress(payload.seller.address))}<br>
        ${payload.seller.email.isNotEmpty ? _esc(payload.seller.email) : ''}
      </div>
    </div>
    <div class="doc-box">
      <div class="doc-badge">${_esc(title)}</div>
      <div class="doc-meta">
        <strong>Invoice No.:</strong> ${_esc(payload.compInvoiceId)}<br>
        <strong>Issue Date:</strong> ${_esc(payload.issueDtm)}<br>
        <strong>EisUniqueId:</strong> <code>${_esc(payload.eisUniqueId)}</code><br>
        <strong>Status:</strong> ${_esc(status)} (${_esc(payload.transClass)} / ${_esc(payload.systemType)})
      </div>
    </div>
  </div>

  ${isMemo ? '<div class="memo-banner"><strong>BIR Adjustment Reference:</strong> Ref EisUniqueId <code>${_esc(payload.refEisUniqueId ?? '-')}</code> &middot; Correction Code: ${_esc(_correctionLabel(payload.correctionCd))}</div>' : ''}

  <div class="grid-2">
    <div class="panel">
      <h2>Sold To / Counterparty</h2>
      <strong>${_esc(payload.buyer.regNm)}</strong><br>
      TIN: ${_esc(payload.buyer.tin ?? 'N/A')}-${_esc(payload.buyer.branchCd ?? '0000')}<br>
      Category: ${_esc(payload.buyer.buyerCategory)}${payload.buyer.osacaPwdId != null && payload.buyer.osacaPwdId!.isNotEmpty ? ' &middot; OSCA/PWD ID: ${_esc(payload.buyer.osacaPwdId!)}' : ''}<br>
      Address: ${_esc(_formatAddress(payload.buyer.address))}
    </div>
    <div class="panel">
      <h2>BIR EIS v2.01 Transmission Proof</h2>
      ACK Code: <strong>${_esc(ackCode ?? status)}</strong><br>
      BIR ACK ID: <code>${_esc(birAckId ?? 'PENDING')}</code><br>
      Source System: ${_esc(sourceSystem)}<br>
      SHA-256 Digest: <code>${_esc((sha256Digest ?? '-').length > 20 ? '${sha256Digest!.substring(0, 20)}...' : (sha256Digest ?? '-'))}</code>
    </div>
  </div>

  <table>
    <thead>
      <tr>
        <th class="num">#</th>
        <th>Description / Tax Class</th>
        <th class="num">Qty</th>
        <th class="num">Unit Cost</th>
        <th class="num">Discount</th>
        <th class="num">12% VAT</th>
        <th class="num">Line Total</th>
      </tr>
    </thead>
    <tbody>
      $rowsHtml
    </tbody>
  </table>

  <div class="footer-grid">
    <div class="qr-box">
      <div class="qr-svg">$qrSvg</div>
      <div class="qr-text">
        <strong>BIR EIS Verification QR</strong><br>
        Scan to verify document integrity.<br>
        ID: ${_esc(payload.eisUniqueId)}<br>
        Currency: ${_esc(payload.currency)}
      </div>
    </div>
    <div class="totals">
      <table>
        <tr><td>VATable Sales</td><td class="num">${_fmtPhp(s.vatableSales)}</td></tr>
        <tr><td>VAT-Exempt Sales</td><td class="num">${_fmtPhp(s.vatExemptSales)}</td></tr>
        <tr><td>Zero-Rated Sales</td><td class="num">${_fmtPhp(s.zeroRatedSales)}</td></tr>
        <tr><td>Total Discounts (incl. SC/PWD ${_fmtPhp(s.scPwdDiscountAmt)})</td><td class="num">-${_fmtPhp(s.totalDiscountAmt)}</td></tr>
        <tr><td>12% Output VAT</td><td class="num">${_fmtPhp(s.vatAmt)}</td></tr>
        ${s.otherChargesAmt > 0 ? '<tr><td>Other Charges</td><td class="num">${_fmtPhp(s.otherChargesAmt)}</td></tr>' : ''}
        ${s.withholdingTaxAmt > 0 ? '<tr><td>Less: Creditable Withholding Tax (CWT)</td><td class="num">-${_fmtPhp(s.withholdingTaxAmt)}</td></tr>' : ''}
        <tr class="grand"><td>TOTAL AMOUNT DUE</td><td class="num">${_fmtPhp(s.totalAmountDue)}</td></tr>
      </table>
    </div>
  </div>

  <div class="compliance-footer">
    Issued in compliance with RA 11976 (EOPT Act), RR No. 7-2024, and BIR EIS JSON Specification v2.01 (RR 11-2025 / RR 26-2025).<br>
    ${activePermits.isNotEmpty ? 'Active Permits: $activePermits<br>' : ''}
    "THIS DOCUMENT IS ISSUED ELECTRONICALLY UNDER BIR EIS."
  </div>
</div>
</body>
</html>''';
}

String _renderThermalReceiptCore({
  required BirEisPayloadV201 payload,
  required String status,
  String? birAckId,
  String? sha256Digest,
  List<CompliancePermitModel> permits = const [],
}) {
  final qrString = buildBirQrVerificationPayloadFromPayload(
    payload,
    digestHex: sha256Digest,
  );
  final qrSvg = qrMatrixToSvg(encodeQrCode(qrString), quietZone: 2, modulePx: 3);
  final s = payload.summary;
  final title = _docTypeTitle(payload.docType);
  final permitLine = permits
      .where((p) => p.status.toUpperCase() == 'ACTIVE')
      .map((p) => '${_esc(p.permitType)} ${_esc(p.permitNumber)}')
      .join(' / ');

  final itemsBuf = StringBuffer();
  for (final item in payload.itemList) {
    itemsBuf.writeln('''
      <div class="item">
        <div>${_esc(item.itemNm)}</div>
        <div class="row"><span>${item.qty.toStringAsFixed(2)} x ${item.unitCost.toStringAsFixed(2)} (${_esc(item.taxClassification)})</span><span>${(item.netSales + item.vatAmt).toStringAsFixed(2)}</span></div>
      </div>
    ''');
  }

  return '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>80mm POS Receipt - ${_esc(payload.compInvoiceId)}</title>
<style>
  @page { size: 80mm auto; margin: 4mm; }
  * { box-sizing: border-box; print-color-adjust: exact; -webkit-print-color-adjust: exact; }
  body { font-family: "SFMono-Regular", Menlo, Consolas, monospace; font-size: 9pt; color: #0f172a; margin: 0; padding: 8px; background: #fff; }
  .slip { width: 72mm; margin: 0 auto; }
  .center { text-align: center; }
  .bold { font-weight: 700; }
  .hr { border-top: 1px dashed #334155; margin: 6px 0; }
  .row { display: flex; justify-content: space-between; gap: 6px; }
  .item { margin: 4px 0; }
  .qr { display: flex; justify-content: center; margin: 8px 0; }
  .qr svg { width: 116px; height: 116px; }
  .small { font-size: 7.5pt; color: #475569; word-break: break-all; }
</style>
</head>
<body>
<div class="slip">
  <div class="center bold">${_esc(payload.seller.regNm)}</div>
  <div class="center small">${_esc(payload.seller.businessNm)}</div>
  <div class="center small">TIN: ${_esc(payload.seller.tin)}-${_esc(payload.seller.branchCd)} (${_esc(payload.seller.type)})</div>
  <div class="center small">${_esc(_formatAddress(payload.seller.address))}</div>
  ${permitLine.isNotEmpty ? '<div class="center small">$permitLine</div>' : ''}
  <div class="hr"></div>
  <div class="center bold">${_esc(title)}</div>
  <div class="row small"><span>Inv No:</span><span>${_esc(payload.compInvoiceId)}</span></div>
  <div class="row small"><span>Date:</span><span>${_esc(payload.issueDtm)}</span></div>
  <div class="row small"><span>Buyer:</span><span>${_esc(payload.buyer.regNm)}</span></div>
  ${payload.buyer.tin != null && payload.buyer.tin!.isNotEmpty ? '<div class="row small"><span>Buyer TIN:</span><span>${_esc(payload.buyer.tin!)}-${_esc(payload.buyer.branchCd ?? '0000')}</span></div>' : ''}
  ${payload.buyer.osacaPwdId != null && payload.buyer.osacaPwdId!.isNotEmpty ? '<div class="row small"><span>OSCA/PWD ID:</span><span>${_esc(payload.buyer.osacaPwdId!)}</span></div>' : ''}
  <div class="hr"></div>
  $itemsBuf
  <div class="hr"></div>
  <div class="row"><span>VATable Sales</span><span>${s.vatableSales.toStringAsFixed(2)}</span></div>
  <div class="row"><span>VAT-Exempt Sales</span><span>${s.vatExemptSales.toStringAsFixed(2)}</span></div>
  <div class="row"><span>Zero-Rated Sales</span><span>${s.zeroRatedSales.toStringAsFixed(2)}</span></div>
  <div class="row"><span>12% VAT</span><span>${s.vatAmt.toStringAsFixed(2)}</span></div>
  ${s.totalDiscountAmt > 0 ? '<div class="row"><span>Discounts</span><span>-${s.totalDiscountAmt.toStringAsFixed(2)}</span></div>' : ''}
  ${s.withholdingTaxAmt > 0 ? '<div class="row"><span>Less CWT</span><span>-${s.withholdingTaxAmt.toStringAsFixed(2)}</span></div>' : ''}
  <div class="hr"></div>
  <div class="row bold"><span>TOTAL DUE (PHP)</span><span>${s.totalAmountDue.toStringAsFixed(2)}</span></div>
  <div class="hr"></div>
  <div class="qr">$qrSvg</div>
  <div class="center small">EIS ID: ${_esc(payload.eisUniqueId)}</div>
  <div class="center small">ACK: ${_esc(birAckId ?? status)}</div>
  <div class="center small">EOPT Act (RA 11976) / BIR EIS v2.01</div>
</div>
</body>
</html>''';
}

String renderEoptInvoiceHtml(
  StoredInvoiceRecord record, {
  List<CompliancePermitModel> permits = const [],
}) =>
    _renderEoptInvoiceCore(
      payload: record.payload,
      status: record.status,
      sourceSystem: record.sourceSystem,
      birAckId: record.lastReceipt?.birAckId,
      ackCode: record.lastReceipt?.ackCode,
      sha256Digest: record.aesEnvelope.sha256Digest,
      permits: permits,
    );

String renderThermalReceiptHtml(
  StoredInvoiceRecord record, {
  List<CompliancePermitModel> permits = const [],
}) =>
    _renderThermalReceiptCore(
      payload: record.payload,
      status: record.status,
      birAckId: record.lastReceipt?.birAckId,
      sha256Digest: record.aesEnvelope.sha256Digest,
      permits: permits,
    );

String renderEoptInvoiceHtmlForModel(
  StoredInvoiceModel model, {
  List<CompliancePermitModel> permits = const [],
}) =>
    _renderEoptInvoiceCore(
      payload: BirEisPayloadV201.fromJson(model.payload),
      status: model.status,
      sourceSystem: model.sourceSystem,
      birAckId: model.birAckId,
      ackCode: model.ackCode,
      sha256Digest: model.aesEnvelope['sha256Digest']?.toString(),
      permits: permits,
    );

String renderThermalReceiptHtmlForModel(
  StoredInvoiceModel model, {
  List<CompliancePermitModel> permits = const [],
}) =>
    _renderThermalReceiptCore(
      payload: BirEisPayloadV201.fromJson(model.payload),
      status: model.status,
      birAckId: model.birAckId,
      sha256Digest: model.aesEnvelope['sha256Digest']?.toString(),
      permits: permits,
    );
