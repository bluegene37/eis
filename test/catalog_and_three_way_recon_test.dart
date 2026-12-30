import 'dart:convert';
import 'dart:typed_data';

import 'package:eis/core/bir/bir_eis_schema.dart';
import 'package:eis/core/bir/bir_pdf_templates.dart';
import 'package:eis/core/bir/cas_books_service.dart';
import 'package:eis/core/bir/eis_engine_service.dart';
import 'package:eis/core/bir/erp_connectors_service.dart';
import 'package:eis/core/bir/persistence/eis_store_persistence.dart';
import 'package:eis/core/bir/reconciliation_catalog_service.dart';
import 'package:eis/core/bir/tax_calculator_service.dart';
import 'package:eis/models/middleware_models.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryPersistence implements EisStorePersistence {
  String? _data;

  @override
  String? readSync() => _data;

  @override
  void writeSync(String jsonContent) {
    _data = jsonContent;
  }
}

void _verifyPdf14(Uint8List bytes) {
  expect(bytes.length, greaterThan(200));
  final text = latin1.decode(bytes);
  expect(text.startsWith('%PDF-1.4\n'), isTrue);
  expect(text.trimRight().endsWith('%%EOF'), isTrue);
  final match = RegExp(r'startxref\n(\d+)\n%%EOF').firstMatch(text);
  expect(match, isNotNull);
  final xrefOffset = int.parse(match!.group(1)!);
  expect(text.substring(xrefOffset, xrefOffset + 5), equals('xref\n'));
}

void main() {
  group('Workspace SKU Catalog & Persistence', () {
    test('seeds 5 PH SKUs, upserts case-insensitively, deletes, and persists',
        () async {
      final persistence = _InMemoryPersistence();
      final engine = EisEngineService(persistence: persistence);

      await engine.seedDefaultDemoDataIfEmpty();

      final seeded = engine.listProductCatalog();
      expect(seeded.length, 5);
      expect(
        seeded.map((e) => e.itemCode).toSet(),
        equals({
          'SKU-RETAIL-01',
          'SKU-SAAS-01',
          'SKU-PROF-01',
          'SKU-MEAL-SC',
          'SKU-EXP-USD',
        }),
      );

      final meal = seeded.firstWhere((e) => e.itemCode == 'SKU-MEAL-SC');
      expect(meal.priceIncludesVat, isTrue);
      expect(meal.unitPrice, 560.00);

      final usd = seeded.firstWhere((e) => e.itemCode == 'SKU-EXP-USD');
      expect(usd.currencyCode, 'USD');
      expect(usd.taxClassification, 'ZERO_RATED');

      // Case-insensitive upsert updates existing item by itemCode
      final updatedSaas = engine.upsertProductCatalogItem(
        itemCode: '  sku-saas-01  ',
        itemName: 'Cloud ERP Annual Subscription (Pro)',
        unit: 'SEAT',
        unitPrice: 18500.0,
        category: 'SERVICES',
        defaultAtcCode: 'WC160',
      );
      expect(updatedSaas.itemCode, 'SKU-SAAS-01');
      expect(updatedSaas.unitPrice, 18500.0);
      expect(engine.listProductCatalog().length, 5);

      // Insert new inactive SKU and verify activeOnly filter
      final inactiveItem = engine.upsertProductCatalogItem(
        itemCode: 'sku-arch-09',
        itemName: 'Legacy Hardware Maintenance',
        unitPrice: 4200.0,
        isActive: false,
      );
      expect(inactiveItem.id.startsWith('SKU-'), isTrue);
      expect(engine.listProductCatalog().length, 6);
      expect(engine.listProductCatalog(activeOnly: true).length, 5);

      // Reload from persistence and verify round-trip
      final reloaded = EisEngineService(persistence: persistence);
      expect(reloaded.listProductCatalog().length, 6);
      final reloadedSaas = reloaded
          .listProductCatalog()
          .firstWhere((e) => e.itemCode == 'SKU-SAAS-01');
      expect(reloadedSaas.unitPrice, 18500.0);
      expect(reloadedSaas.itemName, 'Cloud ERP Annual Subscription (Pro)');

      // Delete SKU and verify persistence
      expect(reloaded.deleteProductCatalogItem(inactiveItem.id), isTrue);
      expect(reloaded.deleteProductCatalogItem('SKU-DOES-NOT-EXIST'), isFalse);
      expect(reloaded.listProductCatalog().length, 5);

      final reloadedAfterDelete = EisEngineService(persistence: persistence);
      expect(reloadedAfterDelete.listProductCatalog().length, 5);
    });
  });

  group('ERP Control Register Parsing', () {
    test('parses CSV with quoted commas and varied column aliases', () {
      const csv = '''
comp_invoice_id,issuedtm,net,vat,total,curcd
"SI-0000-0001",2026-12-30,"1,000.00","120.00","1,120.00",PHP
"SI-0000-0002",2026-12-30,"25,000.50","3,000.06","28,000.56",USD
''';
      final rows = ReconciliationCatalogService.parseErpControlRegister(csv);
      expect(rows.length, 2);
      expect(rows[0].invoiceNo, 'SI-0000-0001');
      expect(rows[0].issueDate, '2026-12-30');
      expect(rows[0].netSales, 1000.0);
      expect(rows[0].vatAmt, 120.0);
      expect(rows[0].totalAmountDue, 1120.0);
      expect(rows[0].currencyCode, 'PHP');

      expect(rows[1].invoiceNo, 'SI-0000-0002');
      expect(rows[1].netSales, 25000.50);
      expect(rows[1].vatAmt, 3000.06);
      expect(rows[1].totalAmountDue, 28000.56);
      expect(rows[1].currencyCode, 'USD');
    });

    test('parses JSON array and object payloads', () {
      const jsonArray = '''
[
  {
    "invoice_no": "INV-101",
    "issue_date": "2026-12-15",
    "net_sales": 5000.00,
    "vat_amt": 600.00,
    "total_amount_due": 5600.00
  }
]
''';
      const jsonObj = '''
{
  "rows": [
    {
      "docnum": "INV-102",
      "date": "2026-12-16",
      "netSales": 2000.00,
      "vatAmt": 240.00,
      "gross": 2240.00,
      "currency": "PHP"
    }
  ]
}
''';
      final r1 = ReconciliationCatalogService.parseErpControlRegister(jsonArray);
      expect(r1.single.invoiceNo, 'INV-101');
      expect(r1.single.totalAmountDue, 5600.00);

      final r2 = ReconciliationCatalogService.parseErpControlRegister(jsonObj);
      expect(r2.single.invoiceNo, 'INV-102');
      expect(r2.single.vatAmt, 240.00);
      expect(r2.single.totalAmountDue, 2240.00);
    });

    test('throws FormatException for non-empty unrecognized payload', () {
      expect(
        () => ReconciliationCatalogService.parseErpControlRegister(
          'foo,bar\n1,2',
        ),
        throwsFormatException,
      );
      expect(
        () => ReconciliationCatalogService.parseErpControlRegister(
          'not valid json or csv',
        ),
        throwsFormatException,
      );
    });
  });

  group('3-Way Centavo Financial Reconciliation, CSV & PDF', () {
    test(
        'detects all 5 exception categories, exports audit CSV, and renders PDF',
        () async {
      final engine = EisEngineService(persistence: _InMemoryPersistence());
      final tp = engine.registerTaxpayer(
        tin: '009123456',
        taxType: 'VAT',
        registeredName: 'Mabuhay Tech & Solutions Inc.',
        businessName: 'Mabuhay Tech PH',
        email: 'compliance@mabuhaytech.ph',
        eisCertId: 'EISC2026',
        pttNumber: 'PTT-2026-01',
        headOfficeAddress: const BirAddress(
          street: 'Ayala Ave',
          barangay: 'Bel-Air',
          city: 'Makati',
          province: 'Metro Manila',
          zipCode: '1226',
        ),
      );

      // 1. Clean matched invoice (transmitted + balanced SJ entry)
      final invMatched = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          branchCd: '0000',
          sourceSystem: 'SAP_B1',
          externalRefId: 'EXT-MATCH-01',
          compInvoiceId: 'SI-0000-0001',
          systemType: 'CAS',
          docType: '01',
          transClass: 'B2B',
          buyerName: 'Buyer One Corp',
          buyerTin: '001112223',
          items: const [
            RawLineItemInput(
              itemCd: 'SKU-01',
              itemNm: 'Matched Item',
              unit: 'UNIT',
              qty: 1,
              unitPrice: 1000.00,
              taxClassification: 'VATABLE',
            ),
          ],
        ),
      );
      expect(invMatched.status, 'TRANSMITTED');

      // 2. Invoice that will have a 0.01 PHP centavo variance vs ERP control
      final invVariance = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          branchCd: '0000',
          sourceSystem: 'SAP_B1',
          compInvoiceId: 'SI-0000-0002',
          systemType: 'CAS',
          docType: '01',
          transClass: 'B2B',
          buyerName: 'Buyer Two Corp',
          buyerTin: '002223334',
          items: const [
            RawLineItemInput(
              itemCd: 'SKU-02',
              itemNm: 'Centavo Drift Item',
              unit: 'UNIT',
              qty: 1,
              unitPrice: 2000.00,
              taxClassification: 'VATABLE',
            ),
          ],
        ),
      );
      expect(invVariance.status, 'TRANSMITTED');

      // 3. Invoice queued for retry (BIR_ACK_PENDING_OR_REJECTED)
      engine.gateway.config.simulateOutage = true;
      final invQueued = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          branchCd: '0000',
          sourceSystem: 'SAP_B1',
          compInvoiceId: 'SI-0000-0003',
          systemType: 'CAS',
          docType: '01',
          transClass: 'B2B',
          buyerName: 'Buyer Three Corp',
          buyerTin: '003334445',
          items: const [
            RawLineItemInput(
              itemCd: 'SKU-03',
              itemNm: 'Queued Item',
              unit: 'UNIT',
              qty: 1,
              unitPrice: 3000.00,
              taxClassification: 'VATABLE',
            ),
          ],
        ),
      );
      expect(invQueued.status, 'QUEUED_RETRY');
      engine.gateway.config.simulateOutage = false;

      // 4. Transmitted invoice whose CAS journal entry is missing/removed
      final invNoCas = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          branchCd: '0000',
          sourceSystem: 'SAP_B1',
          compInvoiceId: 'SI-0000-0004',
          systemType: 'CAS',
          docType: '01',
          transClass: 'B2B',
          buyerName: 'Buyer Four Corp',
          buyerTin: '004445556',
          items: const [
            RawLineItemInput(
              itemCd: 'SKU-04',
              itemNm: 'Missing CAS Item',
              unit: 'UNIT',
              qty: 1,
              unitPrice: 4000.00,
              taxClassification: 'VATABLE',
            ),
          ],
        ),
      );
      expect(invNoCas.status, 'TRANSMITTED');

      // 5. Invoice present in EIS but absent from ERP control extract (UNMATCHED_IN_ERP)
      final invUnmatched = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          branchCd: '0000',
          sourceSystem: 'SAP_B1',
          compInvoiceId: 'SI-0000-0005',
          systemType: 'CAS',
          docType: '01',
          transClass: 'B2B',
          buyerName: 'Buyer Five Corp',
          buyerTin: '005556667',
          items: const [
            RawLineItemInput(
              itemCd: 'SKU-05',
              itemNm: 'Unmatched ERP Item',
              unit: 'UNIT',
              qty: 1,
              unitPrice: 5000.00,
              taxClassification: 'VATABLE',
            ),
          ],
        ),
      );
      expect(invUnmatched.status, 'TRANSMITTED');

      // Use direct service matchThreeWayExceptions with filtered CAS list (dropping invNoCas's CAS entry)
      // plus 1 missing invoice in EIS (SI-ERP-MISSING-99).
      final allCas = ((engine.getCasBooks(taxpayerId: tp.id)['entries'] as List?) ??
              const [])
          .map((e) => CasJournalEntry.fromJson(e as Map<String, dynamic>))
          .toList();
      final casFiltered = allCas
          .where((e) => e.eisUniqueId != invNoCas.payload.eisUniqueId)
          .toList();

      const erpRows = [
        ErpControlInvoiceRow(
          invoiceNo: 'EXT-MATCH-01', // matches via externalRefId!
          issueDate: '2026-12-30',
          netSales: 1000.00,
          vatAmt: 120.00,
          totalAmountDue: 1120.00,
        ),
        ErpControlInvoiceRow(
          invoiceNo: 'SI-0000-0002',
          issueDate: '2026-12-30',
          netSales: 2000.00,
          vatAmt: 240.00,
          totalAmountDue: 2240.01, // 1 centavo variance!
        ),
        ErpControlInvoiceRow(
          invoiceNo: 'SI-0000-0003',
          issueDate: '2026-12-30',
          netSales: 3000.00,
          vatAmt: 360.00,
          totalAmountDue: 3360.00,
        ),
        ErpControlInvoiceRow(
          invoiceNo: 'SI-0000-0004',
          issueDate: '2026-12-30',
          netSales: 4000.00,
          vatAmt: 480.00,
          totalAmountDue: 4480.00,
        ),
        ErpControlInvoiceRow(
          invoiceNo: 'SI-ERP-MISSING-99',
          issueDate: '2026-12-30',
          netSales: 7500.00,
          vatAmt: 900.00,
          totalAmountDue: 8400.00,
        ),
      ];

      final directExceptions =
          ReconciliationCatalogService.matchThreeWayExceptions(
        eisInvoices: engine.getInvoices(tp.id),
        casEntries: casFiltered,
        erpControlRows: erpRows,
      );

      final categories = directExceptions.map((e) => e.category).toSet();
      expect(
        categories,
        containsAll({
          'MISSING_IN_EIS',
          'CENTAVO_VARIANCE',
          'BIR_ACK_PENDING_OR_REJECTED',
          'CAS_JOURNAL_MISSING_OR_UNBALANCED',
          'UNMATCHED_IN_ERP',
        }),
      );

      final centavoEx = directExceptions
          .firstWhere((e) => e.category == 'CENTAVO_VARIANCE');
      expect(centavoEx.invoiceNo, 'SI-0000-0002');
      expect(centavoEx.variancePhp, -0.01);

      // Verify unbalanced CAS entry also triggers CAS_JOURNAL_MISSING_OR_UNBALANCED
      final unbalancedCas = [
        ...casFiltered,
        CasJournalEntry(
          id: 'JRN-UNBAL',
          taxpayerId: tp.id,
          branchCd: '0000',
          bookType: 'SJ',
          entryDate: '2026-12-30',
          referenceNo: invNoCas.payload.compInvoiceId,
          eisUniqueId: invNoCas.payload.eisUniqueId,
          counterpartyName: 'Buyer Four Corp',
          particulars: 'Unbalanced test entry',
          lines: const [],
          totalDebit: 4480.00,
          totalCredit: 4479.99,
          createdAt: '2026-12-30T00:00:00Z',
        ),
      ];
      final unbalExceptions =
          ReconciliationCatalogService.matchThreeWayExceptions(
        eisInvoices: engine.getInvoices(tp.id),
        casEntries: unbalancedCas,
        erpControlRows: erpRows,
      );
      expect(
        unbalExceptions.any((e) =>
            e.invoiceNo == 'SI-0000-0004' &&
            e.category == 'CAS_JOURNAL_MISSING_OR_UNBALANCED'),
        isTrue,
      );

      // Verify engine.runReconciliation with CSV erpControlRaw
      const erpCsv = '''
invoice_no,issue_date,net_sales,vat_amt,total_amount_due,currency
EXT-MATCH-01,2026-12-30,1000.00,120.00,1120.00,PHP
SI-0000-0002,2026-12-30,2000.00,240.00,2240.01,PHP
SI-0000-0003,2026-12-30,3000.00,360.00,3360.00,PHP
SI-0000-0004,2026-12-30,4000.00,480.00,4480.00,PHP
SI-ERP-MISSING-99,2026-12-30,7500.00,900.00,8400.00,PHP
''';
      final run = engine.runReconciliation(
        taxpayerId: tp.id,
        periodLabel: '2026-12',
        erpControlRaw: erpCsv,
      );
      expect(run.status, 'DISCREPANCY');
      expect(run.erpControlCount, 5);
      expect(run.erpControlTotalDue, 19600.01);
      expect(run.discrepancyCount, greaterThanOrEqualTo(4));
      expect(
        run.exceptions.map((e) => e.category).toSet(),
        containsAll({
          'MISSING_IN_EIS',
          'CENTAVO_VARIANCE',
          'BIR_ACK_PENDING_OR_REJECTED',
          'UNMATCHED_IN_ERP',
        }),
      );

      // Verify JSON round-trip on ReconciliationRunModel
      final roundTripRun = ReconciliationRunModel.fromJson(run.toJson());
      expect(roundTripRun.erpControlCount, run.erpControlCount);
      expect(roundTripRun.erpControlTotalDue, run.erpControlTotalDue);
      expect(roundTripRun.discrepancyCount, run.discrepancyCount);
      expect(roundTripRun.exceptions.length, run.exceptions.length);

      // Verify toAuditCsv export
      final csvOut = run.toAuditCsv();
      expect(csvOut, contains('2026-12'));
      expect(csvOut, contains('DISCREPANCY'));
      expect(csvOut, contains('MISSING_IN_EIS'));
      expect(csvOut, contains('CENTAVO_VARIANCE'));
      expect(csvOut, contains('SI-ERP-MISSING-99'));

      // Verify PDF 1.4 export
      final pdfBytes = BirPdfTemplates.renderReconciliationPdf(
        run,
        taxpayerName: tp.registeredName,
        taxpayerTin: tp.tin,
      );
      _verifyPdf14(pdfBytes);
      final pdfText = latin1.decode(pdfBytes);
      expect(pdfText, contains('RECONCILIATION'));
      expect(pdfText, contains('SI-ERP-MISSING-99'));
      expect(pdfText, contains('CENTAVO_VARIANCE'));
    });

    test('returns MATCHED when ERP, EIS, and CAS match to the exact centavo',
        () async {
      final engine = EisEngineService(persistence: _InMemoryPersistence());
      final tp = engine.registerTaxpayer(
        tin: '009887766',
        taxType: 'VAT',
        registeredName: 'Clean Match Corp',
        businessName: 'Clean Match',
        email: 'tax@cleanmatch.ph',
        eisCertId: 'EISC2026',
        pttNumber: 'PTT-CLEAN-01',
        headOfficeAddress: const BirAddress(
          street: 'BGC',
          barangay: 'Fort Bonifacio',
          city: 'Taguig',
          province: 'Metro Manila',
          zipCode: '1634',
        ),
      );

      final inv = await engine.ingestAndTransmitInvoice(
        CanonicalIngestInput(
          taxpayerId: tp.id,
          branchCd: '0000',
          sourceSystem: 'XERO',
          compInvoiceId: 'XERO-CLEAN-01',
          systemType: 'CAS',
          docType: '01',
          transClass: 'B2B',
          buyerName: 'Clean Buyer Inc.',
          buyerTin: '001234567',
          items: const [
            RawLineItemInput(
              itemCd: 'SKU-CLEAN',
              itemNm: 'Clean Service',
              unit: 'UNIT',
              qty: 3,
              unitPrice: 333.33,
              taxClassification: 'VATABLE',
            ),
          ],
        ),
      );

      final run = engine.runReconciliation(
        taxpayerId: tp.id,
        periodLabel: '2026-12',
        erpControlRows: [
          ErpControlInvoiceRow(
            invoiceNo: 'XERO-CLEAN-01',
            issueDate: inv.payload.issueDtm.substring(0, 10),
            netSales: inv.payload.summary.netSales,
            vatAmt: inv.payload.summary.vatAmt,
            totalAmountDue: inv.payload.summary.totalAmountDue,
          ),
        ],
      );

      expect(run.status, 'MATCHED');
      expect(run.discrepancyCount, 0);
      expect(run.exceptions, isEmpty);
      expect(run.erpControlCount, 1);
      expect(run.erpControlTotalDue, inv.payload.summary.totalAmountDue);
    });
  });
}
