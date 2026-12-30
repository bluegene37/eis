import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:eis/core/bir/annual_returns_fx_service.dart';
import 'package:eis/core/bir/bir_eis_schema.dart';
import 'package:eis/core/bir/bir_forms_service.dart';
import 'package:eis/core/bir/bir_pdf_templates.dart';
import 'package:eis/core/bir/cas_books_service.dart';
import 'package:eis/core/bir/financial_statements_service.dart';
import 'package:eis/core/bir/pdf_document_writer.dart';
import 'package:eis/core/bir/persistence/eis_store_persistence.dart';
import 'package:eis/core/bir/settlement_aging_service.dart';
import 'package:eis/core/bir/statutory_reports_service.dart';
import 'package:eis/core/bir/tax_calculator_service.dart';
import 'package:eis/models/middleware_models.dart';
import 'package:eis/services/ies_api_client.dart';
import 'package:eis/services/offline_pos_outbox_service.dart';
import 'package:eis/state/eis_app_controller.dart';
import 'package:eis/utils/file_downloader.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void verifyValidPdf14(Uint8List bytes, {int? minPages, int? exactPages}) {
  expect(bytes.length, greaterThan(200));
  final text = latin1.decode(bytes);

  expect(text.startsWith('%PDF-1.4\n'), isTrue);
  expect(bytes[9], equals(0x25));
  expect(bytes[10], equals(0xE2));
  expect(bytes[11], equals(0xE3));
  expect(bytes[12], equals(0xCF));
  expect(bytes[13], equals(0xD3));
  expect(bytes[14], equals(0x0A));

  expect(text.trimRight().endsWith('%%EOF'), isTrue);

  final startXrefMatch = RegExp(r'startxref\n(\d+)\n%%EOF').firstMatch(text);
  expect(startXrefMatch, isNotNull, reason: 'Missing startxref/%%EOF trailer');
  final xrefOffset = int.parse(startXrefMatch!.group(1)!);
  expect(
    text.substring(xrefOffset, xrefOffset + 5),
    equals('xref\n'),
    reason: 'startxref offset must point directly to xref\\n',
  );

  final xrefSectionEnd = text.indexOf('\ntrailer\n', xrefOffset);
  expect(xrefSectionEnd, greaterThan(xrefOffset));
  final xrefBlock = text.substring(xrefOffset, xrefSectionEnd);
  final xrefLines = xrefBlock.split('\n');
  expect(xrefLines[0], equals('xref'));

  final headerParts = xrefLines[1].split(' ');
  expect(headerParts.length, equals(2));
  expect(headerParts[0], equals('0'));
  final totalObjects = int.parse(headerParts[1]);

  final sizeMatch = RegExp(r'/Size (\d+)').firstMatch(text.substring(xrefSectionEnd));
  expect(sizeMatch, isNotNull);
  expect(int.parse(sizeMatch!.group(1)!), equals(totalObjects));

  final entries = xrefLines.sublist(2);
  expect(entries.length, equals(totalObjects));
  expect(entries[0], equals('0000000000 65535 f '));

  for (var id = 1; id < totalObjects; id++) {
    final row = entries[id];
    expect(row.length, equals(19), reason: '19 chars + \\n = 20-byte xref row');
    expect(row.endsWith(' 00000 n '), isTrue);
    final objOffset = int.parse(row.substring(0, 10));
    final expectedPrefix = '$id 0 obj\n';
    expect(
      text.substring(objOffset, objOffset + expectedPrefix.length),
      equals(expectedPrefix),
      reason: 'xref object $id at byte $objOffset must match "$expectedPrefix"',
    );
  }

  // Verify every stream /Length matches exact byte length.
  final streamRegex = RegExp(r'<< /Length (\d+) >>\nstream\n');
  for (final match in streamRegex.allMatches(text)) {
    final declaredLen = int.parse(match.group(1)!);
    final streamStart = match.end;
    final streamEnd = text.indexOf('\nendstream', streamStart);
    expect(streamEnd, greaterThan(streamStart));
    expect(streamEnd - streamStart, equals(declaredLen));
  }

  // Check page count if requested.
  final pagesMatch = RegExp(r'/Type /Pages\s+/Kids \[[^\]]+\]\s+/Count (\d+)').firstMatch(text);
  expect(pagesMatch, isNotNull);
  final pageCount = int.parse(pagesMatch!.group(1)!);
  if (minPages != null) {
    expect(pageCount, greaterThanOrEqualTo(minPages));
  }
  if (exactPages != null) {
    expect(pageCount, equals(exactPages));
  }
}

TaxpayerProfile _sampleTaxpayer() {
  return TaxpayerProfile(
    id: 'TP-1',
    workspaceId: 'WS-1',
    tin: '123456789',
    taxType: 'VAT',
    registeredName: 'Manila Enterprise Solutions Inc.',
    businessName: 'Manila Enterprise',
    email: 'billing@example.com',
    eisCertId: 'MES20260',
    pttNumber: 'PTT-2026-0001',
    publicKeyJson: '{"kty":"RSA","n":"abc","e":"AQAB"}',
    privateKeyJson: '{"kty":"RSA","d":"xyz"}',
    aesKeyHex: '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff',
    keyId: 'MES-KEY-1',
    lastEisSequence: 2,
    branches: [
      TaxpayerBranch(
        branchCd: '0000',
        branchName: 'Makati Head Office',
        address: const BirAddress(
          street: '100 Ayala Ave',
          barangay: 'Bel-Air',
          city: 'Makati',
          province: 'Metro Manila',
          zipCode: '1226',
        ),
        lastSequence: 2,
        invoicePrefix: 'SI-0000',
      ),
    ],
    createdAt: '2026-01-01T00:00:00Z',
  );
}

StoredInvoiceRecord _sampleSalesRecord({
  String id = 'INV-1',
  String docType = '01',
  String curCd = 'PHP',
  double fxRate = 1.0,
  double? foreignTotalAmountDue,
  String? refEisUniqueId,
  String? correctionCd,
  String status = 'TRANSMITTED',
  String seq = '00000001',
}) {
  final calc = computeBirTaxBreakdown(
    const [
      RawLineItemInput(
        itemCd: 'SRV-100',
        itemNm: 'Enterprise Cloud Subscription (Annual)',
        unit: 'LOT',
        qty: 1,
        unitPrice: 10000.00,
        taxClassification: 'VATABLE',
        atcCode: 'WC160',
      ),
      RawLineItemInput(
        itemCd: 'SUP-200',
        itemNm: 'Implementation Support',
        unit: 'HRS',
        qty: 5,
        unitPrice: 500.00,
        taxClassification: 'VATABLE',
      ),
    ],
    'VAT',
  );

  return StoredInvoiceRecord(
    id: id,
    taxpayerId: 'TP-1',
    branchCd: '0000',
    sourceSystem: 'IES_UI',
    direction: 'SALES',
    isPaid: false,
    dueDate: '2026-11-15',
    status: status,
    retryCount: 0,
    threeDayDeadlineAt: '2026-10-18T10:00:00Z',
    lastReceipt: status == 'TRANSMITTED'
        ? const BirGatewayReceipt(
            ackCode: 'ACK-200',
            accepted: true,
            birAckId: 'BIR-ACK-2026-88991',
            message: 'Accepted by BIR EIS Gateway',
            errors: [],
            gatewayTier: 'MOCK_BIR_SIMULATOR',
            processedAt: '2026-10-15T10:00:05Z',
            jwsThumbprint: 'thumb-1234',
          )
        : null,
    payload: BirEisPayloadV201(
      systemType: 'CAS',
      eisUniqueId: '20261015MES20260$seq',
      compInvoiceId: 'SI-0000-$seq',
      issueDtm: '2026-10-15T10:00:00',
      docType: docType,
      transClass: 'B2B',
      corrYN: (docType == '03' || docType == '04') ? 'Y' : 'N',
      correctionCd: correctionCd,
      refEisUniqueId: refEisUniqueId,
      currency: 'PHP',
      curCd: curCd,
      fxRate: fxRate,
      foreignTotalAmountDue: foreignTotalAmountDue,
      seller: const SellerInfo(
        tin: '123456789',
        branchCd: '0000',
        type: 'VAT',
        regNm: 'Manila Enterprise Solutions Inc.',
        businessNm: 'Manila Enterprise',
        address: BirAddress(
          street: '100 Ayala Ave',
          barangay: 'Bel-Air',
          city: 'Makati',
          province: 'Metro Manila',
          zipCode: '1226',
        ),
        email: 'billing@example.com',
      ),
      buyer: const BuyerInfo(
        tin: '987654321',
        branchCd: '0001',
        regNm: 'Pasig Retail Holdings Corp.',
        address: BirAddress(
          street: '25 Ortigas Ave',
          barangay: 'San Antonio',
          city: 'Pasig',
          province: 'Metro Manila',
          zipCode: '1605',
        ),
        buyerCategory: 'REGULAR',
      ),
      itemList: calc.itemList,
      summary: calc.summary,
    ),
    jwsToken: 'eyJhbGciOiJSUzI1NiJ9.eyJpc3MiOiJlaXMifQ.c2lnbmF0dXJl',
    aesEnvelope: const AesGcmEnvelope(
      ivHex: '00112233445566778899aabb',
      authTagHex: '00112233445566778899aabbccddeeff',
      ciphertextBase64: 'AA==',
      sha256Digest: 'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789',
    ),
    createdAt: '2026-10-15T10:00:00Z',
  );
}

StoredInvoiceRecord _samplePurchaseRecord({
  String id = 'PUR-1',
  String atcCode = 'WC160',
  String seq = '00000002',
}) {
  final calc = computeBirTaxBreakdown(
    [
      RawLineItemInput(
        itemCd: 'LIC-01',
        itemNm: 'Vendor Royalty & Cloud Services',
        unit: 'LOT',
        qty: 1,
        unitPrice: 20000.00,
        taxClassification: 'VATABLE',
        atcCode: atcCode,
      ),
    ],
    'VAT',
  );

  return StoredInvoiceRecord(
    id: id,
    taxpayerId: 'TP-1',
    branchCd: '0000',
    sourceSystem: 'IES_UI',
    direction: 'PURCHASE',
    isPaid: false,
    dueDate: '2026-10-01',
    status: 'TRANSMITTED',
    retryCount: 0,
    threeDayDeadlineAt: '2026-10-18T10:00:00Z',
    payload: BirEisPayloadV201(
      systemType: 'CAS',
      eisUniqueId: '20261015MES20260$seq',
      compInvoiceId: 'AP-2026-$seq',
      issueDtm: '2026-10-15T10:00:00',
      docType: '02',
      transClass: 'B2B',
      corrYN: 'N',
      seller: const SellerInfo(
        tin: '555666777',
        branchCd: '0000',
        type: 'VAT',
        regNm: 'Global Tech Partner Inc.',
        businessNm: 'Global Tech Partner',
        address: BirAddress(
          street: '88 BGC High St',
          barangay: 'Fort Bonifacio',
          city: 'Taguig',
          province: 'Metro Manila',
          zipCode: '1634',
        ),
        email: 'ar@example.com',
      ),
      buyer: const BuyerInfo(
        tin: '123456789',
        branchCd: '0000',
        regNm: 'Manila Enterprise Solutions Inc.',
        address: null,
        buyerCategory: 'REGULAR',
      ),
      itemList: calc.itemList,
      summary: calc.summary,
    ),
    jwsToken: 'eyJhbGciOiJSUzI1NiJ9.eyJpc3MiOiJlaXMifQ.c2lnbmF0dXJl',
    aesEnvelope: const AesGcmEnvelope(
      ivHex: '00112233445566778899aabb',
      authTagHex: '00112233445566778899aabbccddeeff',
      ciphertextBase64: 'AA==',
      sha256Digest: '11223344556677889900aabbccddeeff11223344556677889900aabbccddeeff',
    ),
    createdAt: '2026-10-15T10:00:00Z',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PdfDocumentWriter (PDF 1.4 Vector Engine)', () {
    test('sanitizes WinAnsi text, peso sign, dashes, smart quotes, bullets, and escapes parens/backslashes', () {
      const raw = '₱1,250.00 — (Net) \\ OK • “Quoted” ‘Single’\r\nLine2 日本';
      final sanitized = PdfDocumentWriter.sanitizePdfText(raw);
      expect(sanitized.contains('₱'), isFalse);
      expect(sanitized.contains('PHP 1,250.00'), isTrue);
      expect(sanitized.contains('—'), isFalse);
      expect(sanitized.contains(r'\(Net\)'), isTrue);
      expect(sanitized.contains(r'\\ OK'), isTrue);
      expect(sanitized.contains('*'), isTrue);
      expect(sanitized.contains('"Quoted"'), isTrue);
      expect(sanitized.contains("'Single'"), isTrue);
      expect(sanitized.contains('\n'), isFalse);
      expect(sanitized.contains('\r'), isFalse);
      // Characters > 255 safely transliterated
      for (final code in sanitized.codeUnits) {
        expect(code, lessThanOrEqualTo(255));
      }
    });

    test('estimates text width accurately for proportional and monospace fonts', () {
      final narrow = PdfDocumentWriter.estimateTextWidth('iiiii', fontSize: 10);
      final wide = PdfDocumentWriter.estimateTextWidth('WWWWW', fontSize: 10);
      expect(wide, greaterThan(narrow * 2));

      final mono = PdfDocumentWriter.estimateTextWidth(
        '1234567890',
        fontSize: 10,
        monospace: true,
      );
      expect(mono, closeTo(60.0, 0.01));
    });

    test('builds valid PDF 1.4 binary with exact xref offsets, landscape MediaBox, and vector QR matrix', () {
      final writer = PdfDocumentWriter.a4Landscape(
        title: 'Vector QR & Escaping Test',
        footerDigest: 'sha256:testdigest',
      );
      writer.drawTitleBanner(
        title: 'BIR Compliance Vector Test',
        subtitle: 'Peso ₱5,000.00 (Escaped) \\ Test',
        badgeText: 'A4 LANDSCAPE',
      );
      writer.drawQrMatrix(
        'BIR-EIS|v2.01|20261015MES2026000000001|123456789-0000|01|2026-10-15T10:00:00|14000.00|ABCDEF',
        x: 36,
        yTop: writer.cursorY,
        size: 96,
      );

      final bytes = writer.buildBytes();
      verifyValidPdf14(bytes, exactPages: 1);

      final raw = latin1.decode(bytes);
      expect(raw, contains('/MediaBox [0 0 841.89 595.28]'));
      expect(raw, contains('PHP 5,000.00 \\(Escaped\\) \\\\ Test'));
      expect(raw, contains('1 1 1 rg'));
      expect(raw, contains('0 0 0 rg'));
      expect(raw, contains(' re\n'));
      expect(raw, contains('Page 1 of 1 | Generated by EIS BIR v2.01 Compliance Engine'));
    });

    test('paginates multi-page tables across 80 rows with repeated headers and Page X of Y footers', () {
      final writer = PdfDocumentWriter.a4Portrait(title: 'Multi-Page Ledger');
      writer.drawTitleBanner(
        title: 'Large Ledger Schedule',
        subtitle: '80 rows verifying automatic page breaks',
      );

      final rows = List.generate(
        80,
        (i) => [
          '${i + 1}',
          'ACCT-${1000 + i}',
          'Journal Entry Line Item #${i + 1} (Taxable)',
          '₱${((i + 1) * 125.50).toStringAsFixed(2)}',
        ],
      );

      writer.drawTable(
        headers: const ['#', 'Code', 'Description', 'Amount'],
        columnWidths: const [36, 80, 290, 117.28],
        rows: rows,
        rightAlignColumns: const {0, 3},
      );

      final bytes = writer.buildBytes();
      verifyValidPdf14(bytes, minPages: 2);

      final raw = latin1.decode(bytes);
      expect(raw, contains('Page 1 of '));
      expect(raw, contains('Page 2 of '));
      // Header row label appears on multiple pages
      expect(RegExp(r'\(Description\) Tj').allMatches(raw).length, greaterThanOrEqualTo(2));
    });
  });

  group('BirPdfTemplates (All 12 Statutory & Accounting PDF Generators)', () {
    test('renders A4 EOPT Sales Invoice, USD Foreign Currency, Credit Memo, and Provisional Offline banner', () {
      final permits = [
        const CompliancePermitModel(
          id: 'P-1',
          taxpayerId: 'TP-1',
          permitType: 'PTT',
          permitNumber: 'PTT-2026-0001',
          rdoCode: '044',
          status: 'ACTIVE',
          notes: '',
        ),
      ];

      final usdInvoice = _sampleSalesRecord(
        curCd: 'USD',
        fxRate: 58.25,
        foreignTotalAmountDue: 240.34,
        status: 'OFFLINE_OUTBOX',
      );
      final usdPdf = BirPdfTemplates.renderEoptInvoicePdf(
        record: usdInvoice,
        permits: permits,
        provisionalOffline: true,
      );
      verifyValidPdf14(usdPdf, exactPages: 1);
      final usdRaw = latin1.decode(usdPdf);
      expect(usdRaw, contains('PROVISIONAL OFFLINE RECEIPT - PENDING EIS SYNC'));
      expect(usdRaw, contains('USD'));
      expect(usdRaw, contains('58.2500'));
      expect(usdRaw, contains('PTT-2026-0001'));

      final creditMemo = _sampleSalesRecord(
        id: 'CM-1',
        docType: '03',
        refEisUniqueId: '20261015MES2026000000001',
        correctionCd: '01',
        seq: '00000002',
      );
      final cmPdf = BirPdfTemplates.renderEoptInvoicePdf(
        record: creditMemo,
        permits: permits,
      );
      verifyValidPdf14(cmPdf, exactPages: 1);
      final cmRaw = latin1.decode(cmPdf);
      expect(cmRaw, contains('CREDIT MEMO'));
      expect(cmRaw, contains('20261015MES2026000000001'));
    });

    test('renders 80mm Thermal POS Receipt PDF with vector QR and narrow MediaBox', () {
      final rec = _sampleSalesRecord(status: 'OFFLINE_OUTBOX');
      final pdf = BirPdfTemplates.renderThermalPosPdf(
        record: rec,
        provisionalOffline: true,
      );
      verifyValidPdf14(pdf, exactPages: 1);
      final raw = latin1.decode(pdf);
      expect(raw, contains('/MediaBox [0 0 226.77 '));
      expect(raw, contains(' re\n'));
      expect(raw, contains('PROVISIONAL OFFLINE'));
    });

    test('renders BIR Form 2307 PDF directly and from generateBirForm2307 map', () {
      final purchase = _samplePurchaseRecord();
      final form2307Map = generateBirForm2307(purchase);
      final pdfDirect = BirPdfTemplates.renderForm2307Pdf(
        payorName: 'Manila Enterprise Solutions Inc.',
        payorTin: '123456789',
        payeeName: 'Global Tech Partner Inc.',
        payeeTin: '555666777',
        period: '2026-10-01 to 2026-12-31',
        items: List<Map<String, dynamic>>.from(form2307Map['lines'] as List),
        totalTaxBase: 20000.00,
        totalTaxWithheld: 400.00,
      );
      verifyValidPdf14(pdfDirect, exactPages: 1);
      expect(latin1.decode(pdfDirect), contains('BIR FORM NO. 2307'));

      final pdfFromRec = BirPdfTemplates.renderForm2307FromRecord(purchase);
      verifyValidPdf14(pdfFromRec, exactPages: 1);
    });

    test('renders BIR Form 2306 Final Tax Certificate PDF', () {
      final tp = _sampleTaxpayer();
      final fwtPurchase = _samplePurchaseRecord(atcCode: 'WF380');
      final cert = AnnualReturnsFxService.generateForm2306(
        taxpayer: tp,
        invoices: [fwtPurchase],
        period: '2026Q4',
      );
      final pdf = BirPdfTemplates.renderForm2306Pdf(cert);
      verifyValidPdf14(pdf, exactPages: 1);
      expect(latin1.decode(pdf), contains('BIR FORM NO. 2306'));
    });

    test('renders BIR Form 2550Q and Form 1601-EQ PDFs', () {
      final tp = _sampleTaxpayer();
      final sales = _sampleSalesRecord();
      final purchase = _samplePurchaseRecord();

      final r2550 = generateForm2550q(tp, [sales, purchase], '2026Q4');
      final pdf2550 = BirPdfTemplates.renderForm2550QPdf(r2550);
      verifyValidPdf14(pdf2550, exactPages: 1);
      expect(latin1.decode(pdf2550), contains('BIR FORM 2550Q'));

      final r1601 = generateForm1601eq(tp, [purchase], '2026Q4');
      final pdf1601 = BirPdfTemplates.renderForm1601EQPdf(r1601);
      verifyValidPdf14(pdf1601, exactPages: 1);
      expect(latin1.decode(pdf1601), contains('BIR FORM 1601-EQ'));
    });

    test('renders Annual 1604-E and 1604-F Alphalist PDFs', () {
      final tp = _sampleTaxpayer();
      final ewtPurchase = _samplePurchaseRecord(atcCode: 'WC160');
      final fwtPurchase = _samplePurchaseRecord(id: 'PUR-2', atcCode: 'WF380', seq: '00000003');

      final r1604e = AnnualReturnsFxService.generateAnnual1604Return(
        taxpayer: tp,
        invoices: [ewtPurchase],
        formCode: '1604-E',
        taxYear: 2026,
      );
      final pdf1604e = BirPdfTemplates.renderAnnual1604Pdf(r1604e);
      verifyValidPdf14(pdf1604e, exactPages: 1);
      expect(latin1.decode(pdf1604e), contains('1604-E'));

      final r1604f = AnnualReturnsFxService.generateAnnual1604Return(
        taxpayer: tp,
        invoices: [fwtPurchase],
        formCode: '1604-F',
        taxYear: 2026,
      );
      final pdf1604f = BirPdfTemplates.renderAnnual1604Pdf(r1604f);
      verifyValidPdf14(pdf1604f, exactPages: 1);
      expect(latin1.decode(pdf1604f), contains('1604-F'));
    });

    test('renders Trial Balance, PFRS Income Statement, and Balance Sheet PDFs', () {
      final sales = _sampleSalesRecord();
      final purchase = _samplePurchaseRecord();
      final entries = [
        ...createJournalEntriesForInvoice(sales),
        ...createJournalEntriesForInvoice(purchase),
      ];

      final tb = computeTrialBalance(entries);
      final tbPdf = BirPdfTemplates.renderTrialBalancePdf(
        rows: tb.rows,
        taxpayerName: 'Manila Enterprise Solutions Inc.',
        taxpayerTin: '123456789',
        periodLabel: 'FY 2026',
      );
      verifyValidPdf14(tbPdf, exactPages: 1);
      expect(latin1.decode(tbPdf), contains('TRIAL BALANCE'));

      final isModel = FinancialStatementsService.buildIncomeStatement(
        entries,
        taxpayerName: 'Manila Enterprise Solutions Inc.',
        periodLabel: 'FY 2026',
      );
      final isPdf = BirPdfTemplates.renderIncomeStatementPdf(
        isModel,
        taxpayerName: 'Manila Enterprise Solutions Inc.',
        taxpayerTin: '123456789',
      );
      verifyValidPdf14(isPdf, exactPages: 1);
      expect(latin1.decode(isPdf), contains('INCOME STATEMENT'));

      final bsModel = FinancialStatementsService.buildBalanceSheet(
        entries,
        taxpayerName: 'Manila Enterprise Solutions Inc.',
        asOfLabel: 'As of 2026-10-31',
      );
      final bsPdf = BirPdfTemplates.renderBalanceSheetPdf(
        bsModel,
        taxpayerName: 'Manila Enterprise Solutions Inc.',
        taxpayerTin: '123456789',
      );
      verifyValidPdf14(bsPdf, exactPages: 1);
      expect(latin1.decode(bsPdf), contains('BALANCE SHEET'));
    });

    test('renders AR/AP Aging Schedule and CAS Annex A-F Audit PDFs', () {
      final tp = _sampleTaxpayer();
      final sales = _sampleSalesRecord();
      final purchase = _samplePurchaseRecord();

      final aging = SettlementAgingService.buildAgingReport(
        taxpayerId: tp.id,
        invoices: [sales, purchase],
        direction: 'SALES',
        asOfDate: '2026-12-01',
      );
      final agingPdf = BirPdfTemplates.renderAgingSchedulePdf(
        aging,
        taxpayerName: tp.registeredName,
        taxpayerTin: tp.tin,
      );
      verifyValidPdf14(agingPdf, exactPages: 1);
      expect(latin1.decode(agingPdf), contains('AGING SCHEDULE'));

      final auditTrail = AuditTrailService();
      auditTrail.append(
        actor: 'admin',
        action: 'ISSUE_INVOICE',
        taxpayerTin: tp.tin,
        entityType: 'INVOICE',
        entityId: sales.id,
        details: 'Issued SI-0000-00000001',
      );
      final entries = [
        ...createJournalEntriesForInvoice(sales),
        ...createJournalEntriesForInvoice(purchase),
      ];
      final readiness = AnnualReturnsFxService.evaluateCasAnnexReadiness(
        taxpayer: tp,
        invoices: [sales, purchase],
        journalEntries: entries,
        permits: const [
          CompliancePermitModel(
            id: 'P-1',
            taxpayerId: 'TP-1',
            permitType: 'PTT',
            permitNumber: 'PTT-2026-0001',
            rdoCode: '044',
            status: 'ACTIVE',
            notes: '',
          ),
        ],
        auditTrail: auditTrail,
      );
      final casPdf = BirPdfTemplates.renderCasAnnexAuditPdf(
        readiness,
        taxpayerName: tp.registeredName,
        taxpayerTin: tp.tin,
      );
      verifyValidPdf14(casPdf, exactPages: 1);
      expect(latin1.decode(casPdf), contains('CAS ANNEX A-F'));
    });
  });

  group('downloadBinaryFile cross-platform exporter', () {
    test('saves sanitized binary PDF bytes to Documents/eis_exports on dart:io', () async {
      final tempRoot = await Directory.systemTemp.createTemp('eis_pdf_dl_test_');
      addTearDown(() async {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });

      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getApplicationDocumentsDirectory') {
          return tempRoot.path;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final writer = PdfDocumentWriter.a4Portrait();
      writer.drawTitleBanner(title: 'Download Binary Test', subtitle: 'IO');
      final pdfBytes = writer.buildBytes();

      final result = await downloadBinaryFile(
        filename: '../BIR:2550Q*test.pdf',
        bytes: pdfBytes,
      );
      expect(result, isNotNull);
      expect(result, contains('eis_exports'));

      final exported = File(
        '${tempRoot.path}${Platform.pathSeparator}eis_exports${Platform.pathSeparator}__BIR_2550Q_test.pdf',
      );
      expect(await exported.exists(), isTrue);
      final readBack = await exported.readAsBytes();
      expect(readBack, equals(pdfBytes));
    });
  });

  // Gene - Dec, 30, 2026: Task 5 TDD tests for TwoSlotChunkedKvPersistence and Offline POS Outbox
  group('TwoSlotChunkedKvPersistence (Wasm-safe localStorage protocol)', () {
    test('round-trips multi-chunk payload across A -> B -> A slot rotation and cleans stale chunks', () {
      final kv = <String, String>{};
      final store = TwoSlotChunkedKvPersistence(
        namespace: 'eis_test_v2',
        chunkSize: 32,
        getItem: (k) => kv[k],
        setItem: (k, v) => kv[k] = v,
        removeItem: (k) => kv.remove(k),
      );

      expect(store.readSync(), isNull);

      final payload1 = 'A' * 130; // 5 chunks of 32 chars
      store.writeSync(payload1);
      expect(kv['eis_test_v2:active_slot'], equals('A'));
      expect(kv['eis_test_v2:A:count'], equals('5'));
      expect(store.readSync(), equals(payload1));

      final payload2 = 'B' * 70; // 3 chunks -> flips to slot B
      store.writeSync(payload2);
      expect(kv['eis_test_v2:active_slot'], equals('B'));
      expect(kv['eis_test_v2:B:count'], equals('3'));
      expect(store.readSync(), equals(payload2));
      expect(kv.containsKey('eis_test_v2:A:chunk_4'), isFalse);

      final payload3 = 'C' * 20; // 1 chunk -> flips back to slot A
      store.writeSync(payload3);
      expect(kv['eis_test_v2:active_slot'], equals('A'));
      expect(kv['eis_test_v2:A:count'], equals('1'));
      expect(store.readSync(), equals(payload3));
      expect(kv.containsKey('eis_test_v2:A:chunk_1'), isFalse);
      expect(kv.containsKey('eis_test_v2:B:chunk_0'), isFalse);
    });

    test('preserves previous valid slot intact when QuotaExceeded occurs mid-write', () {
      final kv = <String, String>{};
      var failOnKey = '';
      final store = TwoSlotChunkedKvPersistence(
        namespace: 'eis_quota_v2',
        chunkSize: 16,
        getItem: (k) => kv[k],
        setItem: (k, v) {
          if (failOnKey.isNotEmpty && k == failOnKey) {
            throw StateError('QuotaExceededError: Storage quota exceeded');
          }
          kv[k] = v;
        },
        removeItem: (k) => kv.remove(k),
      );

      const validSnap = '{"taxpayers":[{"id":"TP-1"}],"invoices":[1,2,3]}';
      store.writeSync(validSnap);
      expect(kv['eis_quota_v2:active_slot'], equals('A'));
      expect(store.readSync(), equals(validSnap));

      // Inject QuotaExceededError while writing chunk_1 of slot B
      failOnKey = 'eis_quota_v2:B:chunk_1';
      expect(
        () => store.writeSync('{"taxpayers":[],"invoices":[9,9,9,9,9,9,9,9,9,9]}'),
        throwsStateError,
      );

      // Active pointer still points to slot A and reads exact previous snapshot
      expect(kv['eis_quota_v2:active_slot'], equals('A'));
      expect(store.readSync(), equals(validSnap));
    });
  });

  group('OfflinePosOutboxService (Store-and-Forward Outbox)', () {
    test('strips secret keys recursively and deduplicates by deterministic SHA-256 key', () {
      final kv = <String, String>{};
      final persistence = TwoSlotChunkedKvPersistence(
        namespace: 'eis_outbox_test',
        chunkSize: 64,
        getItem: (k) => kv[k],
        setItem: (k, v) => kv[k] = v,
        removeItem: (k) => kv.remove(k),
      );

      final outbox = OfflinePosOutboxService(persistence: persistence);
      final first = outbox.enqueue(
        workspaceId: 'WS-1',
        taxpayerId: 'TP-1',
        actionType: 'SUBMIT_INVOICE',
        primaryRef: 'POS-SHIFT-1-001',
        payload: {
          'buyerName': 'Juan Dela Cruz',
          'accessToken': 'jwt-should-be-stripped',
          'api_key': 'secret-key-should-be-stripped',
          'Authorization': 'Bearer abc',
          'nested': {
            'clientSecret': 'nope',
            'password': 'nope',
            'branchCd': '0000',
          },
          'items': [
            {'itemNm': 'Coffee', 'qty': 1, 'unitPrice': 150, 'token': 'strip-me'},
          ],
        },
      );

      expect(first.id, startsWith('OBX-'));
      expect(first.idempotencyKey.length, equals(64));
      expect(first.payload.containsKey('accessToken'), isFalse);
      expect(first.payload.containsKey('api_key'), isFalse);
      expect(first.payload.containsKey('Authorization'), isFalse);
      final nested = first.payload['nested'] as Map<String, dynamic>;
      expect(nested.containsKey('clientSecret'), isFalse);
      expect(nested.containsKey('password'), isFalse);
      expect(nested['branchCd'], equals('0000'));
      final items = first.payload['items'] as List<dynamic>;
      expect((items.first as Map).containsKey('token'), isFalse);

      // Duplicate enqueue returns existing item without adding a second row
      final dup = outbox.enqueue(
        workspaceId: 'WS-1',
        taxpayerId: 'TP-1',
        actionType: 'SUBMIT_INVOICE',
        primaryRef: 'POS-SHIFT-1-001',
        payload: {'buyerName': 'Duplicate'},
      );
      expect(dup.id, equals(first.id));
      expect(outbox.pendingCount(), equals(1));

      // Reload from TwoSlotChunkedKvPersistence confirms durability and zero secrets persisted
      final reloaded = OfflinePosOutboxService(persistence: persistence);
      expect(reloaded.pendingCount(), equals(1));
      expect(reloaded.listItems().single.id, equals(first.id));
      final persistedRaw = persistence.readSync()!;
      expect(persistedRaw.contains('jwt-should-be-stripped'), isFalse);
      expect(persistedRaw.contains('secret-key-should-be-stripped'), isFalse);
    });

    test('retains transient 503/network failures while quarantining deterministic 422 PERIOD_LOCKED and continuing queue', () async {
      final outbox = OfflinePosOutboxService();

      expect(
        OfflinePosOutboxService.isTransientTransportError(
          const SocketException('Failed host lookup'),
        ),
        isTrue,
      );
      expect(
        OfflinePosOutboxService.isTransientTransportError(
          TimeoutException('Request timed out'),
        ),
        isTrue,
      );
      expect(
        OfflinePosOutboxService.isTransientTransportError(
          Exception('HTTP 503 Service Unavailable'),
        ),
        isTrue,
      );
      expect(
        OfflinePosOutboxService.isTransientTransportError(
          Exception('HTTP 422 PERIOD_LOCKED: Fiscal period 2026-10 is closed'),
        ),
        isFalse,
      );
      expect(
        OfflinePosOutboxService.isTransientTransportError(
          Exception('VAL001: Arithmetic mismatch'),
        ),
        isFalse,
      );

      final item1 = outbox.enqueue(
        workspaceId: 'WS-1',
        taxpayerId: 'TP-1',
        actionType: 'SUBMIT_INVOICE',
        primaryRef: 'INV-LOCKED',
        payload: {'compInvoiceId': 'SI-001'},
      );
      final item2 = outbox.enqueue(
        workspaceId: 'WS-1',
        taxpayerId: 'TP-1',
        actionType: 'SUBMIT_INVOICE',
        primaryRef: 'INV-TRANSIENT',
        payload: {'compInvoiceId': 'SI-002'},
      );
      final item3 = outbox.enqueue(
        workspaceId: 'WS-1',
        taxpayerId: 'TP-1',
        actionType: 'SUBMIT_INVOICE',
        primaryRef: 'INV-HEALTHY',
        payload: {'compInvoiceId': 'SI-003'},
      );

      final summary = await outbox.drain(
        executor: (item) async {
          if (item.id == item1.id) {
            throw Exception('HTTP 422 PERIOD_LOCKED');
          }
          if (item.id == item2.id) {
            throw Exception('HTTP 503 Service Unavailable');
          }
        },
      );

      expect(summary.attempted, equals(3));
      expect(summary.quarantined, equals(1));
      expect(summary.transientFailed, equals(1));
      expect(summary.synced, equals(1));
      expect(outbox.quarantinedCount(), equals(1));
      expect(outbox.pendingCount(), equals(1));
      expect(outbox.listItems(status: 'QUARANTINED').single.id, equals(item1.id));
      expect(outbox.listItems(status: 'PENDING').single.id, equals(item2.id));
      expect(outbox.listItems().any((i) => i.id == item3.id), isFalse);

      // Retrying quarantined item moves it back to PENDING
      outbox.retryQuarantinedItem(item1.id);
      expect(outbox.quarantinedCount(), equals(0));
      expect(outbox.pendingCount(), equals(2));
    });
  });

  group('IesApiClient & EisAppController Offline Outbox Integration', () {
    test('returns provisional OFFLINE_OUTBOX receipt on transient outage and replays cleanly on reconnect', () async {
      var online = false;
      final replayedBodies = <Map<String, dynamic>>[];

      final mockHttp = MockClient((request) async {
        if (request.url.path.endsWith('/invoices') && request.method == 'POST') {
          if (!online) {
            return http.Response('Service Unavailable', 503);
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          replayedBodies.add(body);
          return http.Response(
            jsonEncode({
              'id': 'INV-SYNCED-1',
              'taxpayerId': body['taxpayerId'] ?? 'TP-1',
              'branchCd': body['branchCd'] ?? '0000',
              'sourceSystem': body['sourceSystem'] ?? 'IES_UI',
              'direction': 'SALES',
              'status': 'TRANSMITTED',
              'retryCount': 0,
              'threeDayDeadlineAt': '2026-12-31T00:00:00Z',
              'jwsToken': 'jws',
              'aesEnvelope': {},
              'lastReceipt': {'ackCode': 'ACK-200', 'accepted': true},
              'payload': {
                'EisUniqueId': '20261230EISC202600000099',
                'CompInvoiceId': body['compInvoiceId'] ?? 'POS-001',
                'IssueDtm': '2026-12-30T10:00:00',
                'DocType': '01',
                'TransClass': 'B2C',
                'Summary': {
                  'GrossSalesAmt': 1000.0,
                  'TotalDiscountAmt': 0.0,
                  'ScPwdDiscountAmt': 0.0,
                  'NetSales': 1000.0,
                  'VATableSales': 1000.0,
                  'VATExemptSales': 0.0,
                  'ZeroRatedSales': 0.0,
                  'VATAmt': 120.0,
                  'WithholdingTaxAmt': 0.0,
                  'TotalAmountDue': 1120.0,
                },
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/taxpayers')) {
          return http.Response('[]', 200);
        }
        if (request.url.path.endsWith('/dashboard/summary')) {
          return http.Response('{}', 200);
        }
        if (request.url.path.endsWith('/invoices')) {
          return http.Response('[]', 200);
        }
        return http.Response('{}', 200);
      });

      final outbox = OfflinePosOutboxService();
      final api = IesApiClient(
        baseUrl: 'http://localhost:4000',
        useRemoteRest: true,
        client: mockHttp,
        outboxService: outbox,
        enableOfflineOutbox: true,
      );

      final provisional = await api.submitInvoice(
        {
          'taxpayerId': 'TP-1',
          'branchCd': '0000',
          'sourceSystem': 'IES_UI',
          'systemType': 'POS',
          'docType': '01',
          'transClass': 'B2C',
          'compInvoiceId': 'POS-OFF-001',
          'buyerName': 'Walk-in Customer',
          'items': [
            {
              'itemNm': 'Retail Item',
              'qty': 2,
              'unitPrice': 500.0,
              'taxClassification': 'VATABLE',
            },
          ],
        },
        idempotencyKey: 'ui-pos-off-001',
      );

      expect(provisional.status, equals('OFFLINE_OUTBOX'));
      expect(provisional.eisUniqueId, equals('OFFLINE-POS-OFF-001'));
      expect(provisional.summary.netSales, closeTo(1000.0, 0.01));
      expect(provisional.summary.vatAmt, closeTo(120.0, 0.01));
      expect(provisional.summary.totalAmountDue, closeTo(1120.0, 0.01));
      expect(provisional.threeDayDeadlineAt, isNotEmpty);
      expect(api.pendingOutboxCount, equals(1));
      expect(api.listOutboxItems().single.payload['externalRefId'], isNotEmpty);

      // Reconnect and sync through EisAppController
      online = true;
      final ctrl = EisAppController(api: api);
      expect(ctrl.pendingOutboxCount, equals(1));
      final drainSummary = await ctrl.syncOfflineOutbox();
      expect(drainSummary.synced, equals(1));
      expect(ctrl.pendingOutboxCount, equals(0));
      expect(api.pendingOutboxCount, equals(0));
      expect(replayedBodies, hasLength(1));
      expect(replayedBodies.single['compInvoiceId'], equals('POS-OFF-001'));
      ctrl.dispose();
    });

    testWidgets('arms 30s periodic outbox timer when pending > 0 and cancels cleanly on dispose', (WidgetTester tester) async {
      final mockHttp = MockClient((request) async {
        if (request.url.path.endsWith('/invoices') && request.method == 'POST') {
          return http.Response('Service Unavailable', 503);
        }
        if (request.url.path.endsWith('/taxpayers') ||
            request.url.path.endsWith('/invoices')) {
          return http.Response('[]', 200);
        }
        return http.Response('{}', 200);
      });

      final api = IesApiClient(
        baseUrl: 'http://localhost:4000',
        useRemoteRest: true,
        client: mockHttp,
        enableOfflineOutbox: true,
      );

      await api.createInvoice({
        'taxpayerId': 'TP-1',
        'compInvoiceId': 'POS-TMR-1',
        'buyerName': 'Timer Check Customer',
        'items': [
          {'itemNm': 'POS Item', 'qty': 1, 'unitPrice': 100.0},
        ],
      });
      expect(api.pendingOutboxCount, equals(1));

      final ctrl = EisAppController(api: api);
      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: ctrl,
            builder: (context, _) => Text('Pending: ${ctrl.pendingOutboxCount}'),
          ),
        ),
      );
      await ctrl.refreshAll();
      await tester.pump();
      expect(find.text('Pending: 1'), findsOneWidget);

      // Disposing controller cancels the active 30s timer so WidgetTester ends with zero leaked timers.
      ctrl.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
