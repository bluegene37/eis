// Gene - Dec, 25, 2026: TDD tests for integer-centavo engine, ISO QR encoder, and EOPT invoice/receipt HTML renderers.
import 'package:eis/core/bir/bir_eis_schema.dart';
import 'package:eis/core/bir/bir_forms_service.dart';
import 'package:eis/core/bir/cas_books_service.dart';
import 'package:eis/core/bir/centavo_math.dart';
import 'package:eis/core/bir/csv_preflight_service.dart';
import 'package:eis/core/bir/eis_engine_service.dart';
import 'package:eis/core/bir/eopt_document_renderer.dart';
import 'package:eis/core/bir/erp_connectors_service.dart';
import 'package:eis/core/bir/financial_statements_service.dart';
import 'package:eis/core/bir/qr_matrix_encoder.dart';
import 'package:eis/core/bir/tax_calculator_service.dart';
import 'package:eis/models/ies_models.dart';
import 'package:eis/models/middleware_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Integer-centavo math & RA 10754/9994 tax engine', () {
    test('toCentavos/fromCentavos and half-away-from-zero avoid IEEE-754 drift', () {
      expect(toCentavos(10.005), 1001);
      expect(toCentavos(10.015), 1002);
      expect(toCentavos(-10.005), -1001);
      expect(fromCentavos(1001), 10.01);
      // 0.1 + 0.2 in binary float is 0.30000000000000004; integer cents stays exact.
      expect(fromCentavos(toCentavos(0.1) + toCentavos(0.2)), 0.30);
    });

    test('sums 100 fractional VATable lines without centavo drift and keeps CAS balanced', () {
      final items = List.generate(
        100,
        (i) => RawLineItemInput(
          itemCd: 'ITEM-${i + 1}',
          itemNm: 'SKU ${i + 1}',
          qty: 3,
          unitPrice: 19.99,
          taxClassification: 'VATABLE',
          atcCode: 'WC158',
        ),
      );
      final res = computeBirTaxBreakdown(items, 'VAT');
      expect(res.summary.grossSalesAmt, 5997.00);
      expect(res.summary.netSales, 5997.00);
      // Per-line VAT: round(59.97 * 0.12) = 7.20 -> 100 * 7.20 = 720.00
      expect(res.summary.vatAmt, 720.00);
      // Per-line CWT 1%: round(59.97 * 0.01) = 0.60 -> 100 * 0.60 = 60.00
      expect(res.summary.withholdingTaxAmt, 60.00);
      expect(res.summary.totalAmountDue, 6657.00);

      final record = StoredInvoiceRecord(
        id: 'INV-CENT-1',
        taxpayerId: 'TP-1',
        branchCd: '0000',
        sourceSystem: 'IES_UI',
        direction: 'SALES',
        isPaid: false,
        status: 'TRANSMITTED',
        retryCount: 0,
        threeDayDeadlineAt: '2026-12-28T00:00:00Z',
        payload: BirEisPayloadV201(
          systemType: 'CAS',
          eisUniqueId: '20261225EC12345600000001',
          compInvoiceId: 'SI-0000-000001',
          issueDtm: '2026-12-25T10:00:00',
          docType: '01',
          transClass: 'B2B',
          corrYN: 'N',
          seller: const SellerInfo(
            tin: '123456789',
            branchCd: '0000',
            type: 'VAT',
            regNm: 'Mabuhay Tech Corp.',
            businessNm: 'Mabuhay Tech',
            address: BirAddress(
              street: '123 Ayala Ave',
              barangay: 'Bel-Air',
              city: 'Makati',
              province: 'Metro Manila',
              zipCode: '1209',
            ),
            email: 'billing@example.com',
          ),
          buyer: const BuyerInfo(
            tin: '987654321',
            branchCd: '0000',
            regNm: 'Pacific Corp.',
            address: null,
            buyerCategory: 'REGULAR',
          ),
          itemList: res.itemList,
          summary: res.summary,
        ),
        jwsToken: 'header.body.sig',
        aesEnvelope: const AesGcmEnvelope(
          ivHex: '00',
          authTagHex: '00',
          ciphertextBase64: 'AA==',
          sha256Digest: 'abcdef1234567890',
        ),
        createdAt: '2026-12-25T10:00:00Z',
      );
      final entries = createJournalEntriesForInvoice(record);
      expect(entries, isNotEmpty);
      for (final e in entries) {
        expect(toCentavos(e.totalDebit), toCentavos(e.totalCredit));
      }
      final tb = computeTrialBalance(entries);
      expect(tb.isBalanced, isTrue);
      expect(toCentavos(tb.totalDebits), toCentavos(tb.totalCredits));
    });

    test('enforces SC/PWD VAT-exemption before 20% discount on VAT-inclusive price', () {
      // Meal listed at PHP 112.00 VAT-inclusive -> strip 12% VAT = 100.00 -> 20% SC discount = 20.00 -> net due = 80.00
      final res = computeBirTaxBreakdown(
        const [
          RawLineItemInput(
            itemNm: 'Set Meal',
            qty: 1,
            unitPrice: 112.00,
            priceIncludesVat: true,
            taxClassification: 'VATABLE',
          ),
        ],
        'VAT',
        buyerCategory: 'SENIOR_CITIZEN',
      );
      expect(res.summary.grossSalesAmt, 100.00);
      expect(res.summary.scPwdDiscountAmt, 20.00);
      expect(res.summary.vatExemptSales, 80.00);
      expect(res.summary.vatAmt, 0.00);
      expect(res.summary.totalAmountDue, 80.00);
    });
  });

  group('Pure-Dart ISO/IEC 18004 QR encoder & EOPT document renderer', () {
    test('encodes valid square QR matrix with finder patterns and SVG output', () {
      const payload = 'BIR-EIS|v2.01|20261225EC12345600000001|123456789-0000|01|1120.00|ABCD1234';
      final qr = encodeQrCode(payload);
      expect(qr.version, inInclusiveRange(1, 10));
      expect(qr.size, 17 + 4 * qr.version);
      expect(qr.modules.length, qr.size);
      for (final row in qr.modules) {
        expect(row.length, qr.size);
      }
      // Top-left 7x7 finder outer border check
      expect(qr.modules[0][0], isTrue);
      expect(qr.modules[0][6], isTrue);
      expect(qr.modules[6][0], isTrue);
      expect(qr.modules[1][1], isFalse);
      expect(qr.modules[3][3], isTrue);
      // Top-right and bottom-left finder centers
      expect(qr.modules[3][qr.size - 4], isTrue);
      expect(qr.modules[qr.size - 4][3], isTrue);

      final svg = qrMatrixToSvg(qr);
      expect(svg, contains('<svg'));
      expect(svg, contains('viewBox='));
      expect(svg, contains('<path '));
    });

    test('renders A4 EOPT invoice and 80mm thermal receipt HTML with escaped user input and inline SVG QR', () {
      final res = computeBirTaxBreakdown(
        const [
          RawLineItemInput(
            itemCd: 'SRV-1',
            itemNm: 'Consulting <Audit> & "Tax"',
            qty: 2,
            unitPrice: 5000.00,
            taxClassification: 'VATABLE',
            atcCode: 'WC010',
          ),
        ],
        'VAT',
      );
      final record = StoredInvoiceRecord(
        id: 'INV-DOC-1',
        taxpayerId: 'TP-1',
        branchCd: '0000',
        sourceSystem: 'IES_UI',
        direction: 'SALES',
        isPaid: true,
        status: 'TRANSMITTED',
        retryCount: 0,
        threeDayDeadlineAt: '2026-12-28T00:00:00Z',
        lastReceipt: const BirGatewayReceipt(
          ackCode: 'ACK-200',
          accepted: true,
          birAckId: 'BIR-ACK-20261225-99AA',
          message: 'Accepted',
          errors: [],
          gatewayTier: 'MOCK_BIR_SIMULATOR',
          processedAt: '2026-12-25T11:30:01Z',
          jwsThumbprint: 'deadbeef1234',
        ),
        payload: BirEisPayloadV201(
          systemType: 'CAS',
          eisUniqueId: '20261225EC12345600000002',
          compInvoiceId: 'SI-0000-000002',
          issueDtm: '2026-12-25T11:30:00',
          docType: '02',
          transClass: 'B2B',
          corrYN: 'N',
          seller: const SellerInfo(
            tin: '123456789',
            branchCd: '0000',
            type: 'VAT',
            regNm: 'Mabuhay Tech Corp.',
            businessNm: 'Mabuhay Tech',
            address: BirAddress(
              street: '123 Ayala Ave',
              barangay: 'Bel-Air',
              city: 'Makati',
              province: 'Metro Manila',
              zipCode: '1209',
            ),
            email: 'billing@example.com',
          ),
          buyer: const BuyerInfo(
            tin: '987654321',
            branchCd: '0000',
            regNm: 'Pacific <Holdings> Inc.',
            address: null,
            buyerCategory: 'REGULAR',
          ),
          itemList: res.itemList,
          summary: res.summary,
        ),
        jwsToken: 'eyJhbGciOiJSUzI1NiJ9.eyJ0ZXN0IjoxfQ.sig',
        aesEnvelope: const AesGcmEnvelope(
          ivHex: '00',
          authTagHex: '00',
          ciphertextBase64: 'AA==',
          sha256Digest: 'deadbeefcafebabe1234',
        ),
        createdAt: '2026-12-25T11:30:00Z',
      );
      final permits = [
        const CompliancePermitModel(
          id: 'P1',
          taxpayerId: 'TP-1',
          permitType: 'EIS_PTT',
          permitNumber: 'PTT-2026-0001',
          rdoCode: '044',
          status: 'ACTIVE',
          notes: '',
        ),
      ];

      final qrPayload = buildBirQrVerificationPayload(record);
      expect(qrPayload, contains('20261225EC12345600000002'));
      expect(qrPayload, contains('123456789-0000'));

      final a4Html = renderEoptInvoiceHtml(record, permits: permits);
      expect(a4Html, contains('SERVICE INVOICE'));
      expect(a4Html, contains('PTT-2026-0001'));
      expect(a4Html, contains('BIR-ACK-20261225-99AA'));
      expect(a4Html, contains('<svg'));
      // XSS-safe escaping
      expect(a4Html, contains('Pacific &lt;Holdings&gt; Inc.'));
      expect(a4Html, isNot(contains('<Audit>')));

      final thermalHtml = renderThermalReceiptHtml(record, permits: permits);
      expect(thermalHtml, contains('80mm'));
      expect(thermalHtml, contains('<svg'));
      expect(thermalHtml, contains('SI-0000-000002'));
    });
  });

  group('Phase 3: Partial Memos, BIR Form 2550Q/1601-EQ, PFRS Statements & CSV Pre-Flight', () {
    test('issues partial line-level Credit Memo and blocks over-crediting beyond remaining balance', () async {
      final engine = EisEngineService(persistPath: null);
      await engine.seedDefaultDemoDataIfEmpty();
      final tp = engine.getTaxpayers().first;

      final orig = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          branchCd: '0000',
          sourceSystem: 'IES_UI',
          systemType: 'CAS',
          docType: '01',
          transClass: 'B2B',
          direction: 'SALES',
          isPaid: false,
          buyerName: 'Buyer Alpha Inc.',
          buyerTin: '987654321',
          buyerBranchCd: '0000',
          items: const [
            RawLineItemInput(
              itemCd: 'SKU-A',
              itemNm: 'Server Rack',
              qty: 2,
              unitPrice: 10000.00,
              taxClassification: 'VATABLE',
            ),
            RawLineItemInput(
              itemCd: 'SKU-B',
              itemNm: 'Install Kit',
              qty: 1,
              unitPrice: 5000.00,
              taxClassification: 'VATABLE',
            ),
          ],
        ),
      );
      expect(orig.payload.summary.netSales, 25000.00);

      // Partial Credit Memo for 1x Server Rack (PHP 10,000 net + 1,200 VAT)
      final cm1 = await engine.issueCreditMemo(
        orig.id,
        reason: '1 damaged unit returned',
        correctionCd: '01',
        items: const [
          RawLineItemInput(
            itemCd: 'SKU-A',
            itemNm: 'Server Rack (Return)',
            qty: 1,
            unitPrice: 10000.00,
            taxClassification: 'VATABLE',
          ),
        ],
      );
      expect(cm1.payload.docType, '03');
      expect(cm1.payload.correctionCd, '01');
      expect(cm1.payload.refEisUniqueId, orig.payload.eisUniqueId);
      expect(cm1.payload.summary.netSales, 10000.00);
      expect(cm1.payload.summary.vatAmt, 1200.00);

      // Remaining uncredited balance is 15,000 -> attempting 16,000 must throw!
      await expectLater(
        () => engine.issueCreditMemo(
          orig.id,
          reason: 'Over-credit attempt',
          items: const [
            RawLineItemInput(
              itemCd: 'SKU-A',
              itemNm: 'Excess Credit',
              qty: 1,
              unitPrice: 16000.00,
              taxClassification: 'VATABLE',
            ),
          ],
        ),
        throwsA(isA<ArgumentError>()),
      );

      // Query status works cleanly in embedded simulator
      final statusInfo = engine.queryInvoiceStatus(orig.id);
      expect(statusInfo['eisUniqueId'], orig.payload.eisUniqueId);
      expect(statusInfo['status'], 'TRANSMITTED');
    });

    test('computes BIR Form 2550Q VAT Return and Form 1601-EQ EWT Return reconciling with CAS & QAP', () async {
      final engine = EisEngineService(persistPath: null);
      await engine.seedDefaultDemoDataIfEmpty();
      final tp = engine.getTaxpayers().first;

      // Add a VATable purchase with CWT WC160 (2%)
      await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          branchCd: '0000',
          sourceSystem: 'IES_UI',
          systemType: 'CAS',
          docType: '02',
          transClass: 'B2B',
          direction: 'PURCHASE',
          isPaid: false,
          issueDtm: '2026-12-15T10:00:00',
          buyerName: 'Cloud Infra Vendor Corp.',
          buyerTin: '444555666',
          buyerBranchCd: '0000',
          items: const [
            RawLineItemInput(
              itemNm: 'Managed Hosting',
              qty: 1,
              unitPrice: 50000.00,
              taxClassification: 'VATABLE',
              atcCode: 'WC160',
            ),
          ],
        ),
      );

      final invoices = engine.getInvoices(tp.id);
      final vat2550q = generateForm2550q(
        tp,
        invoices,
        '2026Q4',
        filterByPeriod: false,
      );
      expect(vat2550q.period, '2026Q4');
      expect(vat2550q.totalOutputVat, greaterThan(0));
      expect(vat2550q.totalInputVat, greaterThanOrEqualTo(6000.0));
      expect(
        toCentavos(vat2550q.netVatPayable),
        toCentavos(vat2550q.totalOutputVat - vat2550q.totalInputVat),
      );
      expect(vat2550q.htmlContent, contains('BIR FORM 2550Q'));
      expect(vat2550q.csvContent, contains('OUTPUT_VAT'));

      final ewt1601 = generateForm1601eq(
        tp,
        invoices,
        '2026Q4',
        filterByPeriod: false,
      );
      expect(ewt1601.rows.any((r) => r.atcCode == 'WC160'), isTrue);
      expect(ewt1601.totalTaxWithheld, greaterThanOrEqualTo(1000.0));
      expect(ewt1601.htmlContent, contains('BIR FORM 1601-EQ'));
      expect(ewt1601.csvContent, contains('WC160'));
    });

    test('computes PFRS Income Statement and balanced Balance Sheet from CAS 6 Books', () async {
      final engine = EisEngineService(persistPath: null);
      await engine.seedDefaultDemoDataIfEmpty();
      final tp = engine.getTaxpayers().first;
      final cas = CasBooksDataModel.fromJson(
        engine.getCasBooks(taxpayerId: tp.id),
      );

      final isStmt = computeIncomeStatementFromModels(
        cas.entries,
        taxpayerName: tp.registeredName,
      );
      final bsStmt = computeBalanceSheetFromModels(
        cas.entries,
        taxpayerName: tp.registeredName,
      );

      expect(isStmt.netRevenue, greaterThan(0));
      expect(bsStmt.isBalanced, isTrue);
      expect(
        toCentavos(bsStmt.totalAssets),
        toCentavos(bsStmt.totalLiabilities + bsStmt.totalEquity),
      );
      expect(
        exportTrialBalanceModelsCsv(cas.trialBalanceRows),
        contains('ACCOUNT_CODE'),
      );
      expect(
        exportJournalEntryModelsCsv(cas.entries),
        contains('BOOK_TYPE'),
      );
    });

    test('CSV pre-flight analyzer flags bad B2B TIN, invalid ATC, non-positive qty, and duplicate refs', () {
      const csv = '''InvoiceNo,BuyerName,BuyerTIN,DocType,TransClass,ItemName,Qty,UnitPrice,TaxClass,AtcCode,BranchCd,Direction
INV-OK-1,Good Corp,123456789,01,B2B,Laptop,2,25000,VATABLE,WC158,0000,SALES
INV-BAD-TIN,Missing TIN Corp,,01,B2B,Desk,1,5000,VATABLE,,0000,SALES
INV-BAD-ATC,Bad ATC Corp,987654321,02,B2B,Audit,1,10000,VATABLE,ZZ999,0000,SALES
INV-BAD-QTY,Zero Qty Corp,987654321,01,B2C,Cable,0,500,VATABLE,,0000,SALES
INV-DUP-1,Dup Corp,987654321,01,B2B,Monitor,1,8000,VATABLE,,0000,SALES''';

      final preflight = analyzeCsvBatch(csv, existingRefs: {'INV-DUP-1'});
      expect(preflight.rows.length, 5);
      expect(preflight.validCount, 1);
      expect(preflight.errorCount, 4);
      expect(preflight.rows[0].isValid, isTrue);
      expect(preflight.rows[1].errors.join(' '), contains('TIN'));
      expect(preflight.rows[2].errors.join(' '), contains('ATC'));
      expect(preflight.rows[3].errors.join(' '), contains('Qty'));
      expect(preflight.rows[4].errors.join(' '), contains('Duplicate'));

      final cleanCsv = buildCleanCsvFromRows(
        preflight.rows.where((r) => r.isValid).toList(),
      );
      expect(cleanCsv, contains('INV-OK-1'));
      expect(cleanCsv, isNot(contains('INV-BAD-TIN')));
    });
  });
}
