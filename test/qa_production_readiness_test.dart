// Gene - Dec, 23, 2026: QA regression tests covering tax/accounting parity, ERP parsing,
// form validation, responsive light/dark viewports at 1.5x text scale, dialog enums, WCAG, and RBAC.

import 'package:eis/core/bir/bir_eis_schema.dart';
import 'package:eis/core/bir/eis_engine_service.dart';
import 'package:eis/core/bir/erp_connectors_service.dart';
import 'package:eis/core/bir/tax_calculator_service.dart';
import 'package:eis/main.dart';
import 'package:eis/models/ies_models.dart';
import 'package:eis/models/workspace_models.dart';
import 'package:eis/screens/vault_audit_screen.dart';
import 'package:eis/services/ies_api_client.dart';
// Gene - Dec, 25, 2026: import LogicalKeyboardKey and NeumorphicTapPill for keyboard a11y tests
import 'package:eis/widgets/neumorphic_widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'supabase_client_test.dart' show FakeSupabaseEisTransport;

EisEngineService _makeEngine() {
  final engine = EisEngineService(persistPath: null);
  engine.registerTaxpayer(
    tin: '009123456',
    taxType: 'VAT',
    registeredName: 'QA Test Corp.',
    businessName: 'QA Test PH',
    email: 'qa@example.ph',
    eisCertId: 'QAEIS001',
    headOfficeAddress: const BirAddress(
      street: '100 Ayala Ave',
      barangay: 'Bel-Air',
      city: 'Makati City',
      province: 'Metro Manila',
      zipCode: '1226',
    ),
  );
  return engine;
}

class _RoleScopedTransport extends FakeSupabaseEisTransport {
  final EisUserRole forcedRole;

  _RoleScopedTransport(this.forcedRole);

  @override
  Future<EisAuthSessionState> getSessionState({
    String? preferredWorkspaceId,
  }) async {
    await engine.seedDefaultDemoDataIfEmpty();
    final ws = WorkspaceMembershipModel(
      workspaceId: '22222222-2222-2222-2222-222222222222',
      workspaceCode: 'WS-QA-ROLE',
      workspaceName: 'QA Role Workspace',
      role: forcedRole,
      email: '${forcedRole.apiValue}@example.ph',
    );
    return EisAuthSessionState(
      isAuthenticated: true,
      userId: 'user-role-1',
      email: ws.email,
      workspaces: [ws],
      activeWorkspace: ws,
    );
  }
}

void main() {
  group('Gate 2: Tax, Accounting, Statutory & ERP Parity', () {
    test('EoptPreviewCalculator uses exact catalog rates, NON_VAT, and clamps negatives', () {
      final wc140 = EoptPreviewCalculator.compute(
        qty: 1,
        unitPrice: 10000,
        priceIncludesVat: false,
        taxClassification: 'VATABLE',
        buyerCategory: 'REGULAR',
        atcCode: 'WC140',
      );
      expect(wc140['cwt'], closeTo(1000, 0.01));

      final wi100 = EoptPreviewCalculator.compute(
        qty: 1,
        unitPrice: 10000,
        priceIncludesVat: false,
        taxClassification: 'VATABLE',
        buyerCategory: 'REGULAR',
        atcCode: 'WI100',
      );
      expect(wi100['cwt'], closeTo(500, 0.01));

      final wc515 = EoptPreviewCalculator.compute(
        qty: 1,
        unitPrice: 10000,
        priceIncludesVat: false,
        taxClassification: 'VATABLE',
        buyerCategory: 'REGULAR',
        atcCode: 'WC515',
      );
      expect(wc515['cwt'], closeTo(200, 0.01));

      final nonVat = EoptPreviewCalculator.compute(
        qty: 1,
        unitPrice: 10000,
        priceIncludesVat: false,
        taxClassification: 'VATABLE',
        buyerCategory: 'REGULAR',
        atcCode: null,
        sellerTaxType: 'NON_VAT',
      );
      expect(nonVat['vat'], 0.0);

      final neg = EoptPreviewCalculator.compute(
        qty: -2,
        unitPrice: -500,
        priceIncludesVat: false,
        taxClassification: 'VATABLE',
        buyerCategory: 'REGULAR',
        atcCode: 'WC160',
      );
      expect(neg['gross'], 0.0);
      expect(neg['totalDue'], 0.0);
    });

    test('clamps discount > gross, keeps otherChargesAmt balanced, and handles Purchase Credit Memo', () async {
      final engine = _makeEngine();

      final overDisc = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'IES_UI',
          transClass: 'B2C',
          buyerName: 'Discount Buyer',
          items: [
            RawLineItemInput(
              itemNm: 'Promo Item',
              qty: 1,
              unitPrice: 500,
              regularDiscountAmt: 9999,
            ),
          ],
          otherChargesAmt: 150,
        ),
      );
      expect(overDisc.status, 'TRANSMITTED');
      expect(overDisc.payload.summary.discountAmtForCheck, 500);
      expect(overDisc.payload.summary.netSales, 0);
      expect(overDisc.payload.summary.otherChargesAmt, 150);

      final cm = await engine.issueCreditMemo(overDisc.id, reason: 'Return');
      expect(cm.status, 'TRANSMITTED');
      expect(cm.payload.summary.otherChargesAmt, 0);

      final purchase = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'IES_UI',
          direction: 'PURCHASE',
          transClass: 'B2B',
          buyerName: 'Vendor Corp',
          buyerTin: '007111222',
          items: [
            RawLineItemInput(
              itemNm: 'Cloud Infra',
              qty: 1,
              unitPrice: 10000,
              atcCode: 'WC160',
            ),
          ],
          otherChargesAmt: 250,
        ),
      );
      expect(purchase.status, 'TRANSMITTED');

      final purchaseCm = await engine.issueCreditMemo(
        purchase.id,
        reason: 'Vendor rebate',
      );
      expect(purchaseCm.status, 'TRANSMITTED');
      expect(purchaseCm.direction, 'PURCHASE');

      final books = engine.getCasBooks();
      final tb = books['trialBalance'] as Map<String, dynamic>;
      expect(tb['isBalanced'], isTrue);

      final entries =
          (books['entries'] as List<dynamic>).cast<Map<String, dynamic>>();
      final pCmEntry = entries.firstWhere(
        (e) => e['eisUniqueId'] == purchaseCm.payload.eisUniqueId,
      );
      expect(pCmEntry['bookType'], 'GJ');
      final pCmLines =
          (pCmEntry['lines'] as List<dynamic>).cast<Map<String, dynamic>>();
      expect(
        pCmLines.any((l) => l['accountCode'] == '5010' && (l['credit'] as num) > 0),
        isTrue,
      );
    });

    test('excludes REJECTED docs, nets Credit Memos, splits multi-ATC rows, and filters period', () async {
      final engine = _makeEngine();

      final sale = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'IES_UI',
          transClass: 'B2B',
          buyerName: 'Multi ATC Client',
          buyerTin: '008222333',
          issueDtm: '2026-10-15T10:00:00',
          items: [
            RawLineItemInput(
              itemNm: 'Goods',
              qty: 1,
              unitPrice: 10000,
              atcCode: 'WC158',
            ),
            RawLineItemInput(
              itemNm: 'Services',
              qty: 1,
              unitPrice: 20000,
              atcCode: 'WC160',
            ),
          ],
        ),
      );
      expect(sale.status, 'TRANSMITTED');

      await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'IES_UI',
          transClass: 'B2B',
          buyerName: 'Bad B2B Buyer',
          issueDtm: '2026-10-16T10:00:00',
          items: [
            RawLineItemInput(
              itemNm: 'Blocked',
              qty: 1,
              unitPrice: 50000,
              atcCode: 'WC160',
            ),
          ],
        ),
      );

      final dashBeforeCm = engine.getDashboardSummary();
      final finBefore = dashBeforeCm['financialsPhp'] as Map<String, dynamic>;
      expect(finBefore['totalSales'], closeTo(30000, 0.01));

      final sawt = engine.generateWithholdingDat(
        null,
        'SAWT',
        period: '202610',
        filterByPeriod: true,
      );
      expect(sawt['rowCount'], 2);
      expect(sawt['datContent'].toString(), contains(',WC158,10000.00,1.00,100.00'));
      expect(sawt['datContent'].toString(), contains(',WC160,20000.00,2.00,400.00'));

      final slspEmptyPeriod = engine.generateSlsp(
        null,
        'SALES',
        period: '202609',
        filterByPeriod: true,
      );
      expect(slspEmptyPeriod['rowCount'], 0);

      await engine.issueCreditMemo(sale.id, reason: 'Full reversal');
      final dashAfterCm = engine.getDashboardSummary();
      final finAfter = dashAfterCm['financialsPhp'] as Map<String, dynamic>;
      expect(finAfter['totalSales'], closeTo(0, 0.01));
    });

    test('parses RFC 4180 CSV commas, QuickBooks expense lines, D365/QNE aliases, dedup, and retry rejection DLQ', () async {
      final csvParsed = parseCsvBatchToCanonical(
        'CompInvoiceId,BuyerName,BuyerTin,DocType,TransClass,ItemNm,Qty,UnitPrice,TaxClassification,AtcCode\n'
        'CSV-Q1,"Acme Corp., Inc.",007123456,01,B2B,"Consulting, Q4",1,10000,VATABLE,WC160',
      );
      expect(csvParsed, hasLength(1));
      expect(csvParsed.single.buyerName, 'Acme Corp., Inc.');
      expect(csvParsed.single.items.single.itemNm, 'Consulting, Q4');

      final qboBill = mapQuickBooksToCanonical({
        'Id': 'bill-99',
        'DocNumber': 'QB-EXP-99',
        'TxnType': 'Bill',
        'VendorRef': {'name': 'Hosting Vendor', 'tin': '006555444'},
        'Line': [
          {
            'Description': 'Server Rental',
            'Amount': 8000,
            'AccountBasedExpenseLineDetail': {
              'AccountRef': {'value': '6010', 'name': 'Hosting'},
              'TaxCodeRef': {'value': 'VAT12'},
              'AtcCode': 'WC100',
            },
          },
          {
            'Description': 'Hardware Part',
            'ItemBasedExpenseLineDetail': {
              'ItemRef': {'value': 'HW-1', 'name': 'Rack'},
              'Qty': 2,
              'UnitPrice': 1500,
              'TaxCodeRef': {'value': 'VAT12'},
            },
          },
        ],
      });
      expect(qboBill.items, hasLength(2));
      expect(qboBill.items.first.unitPrice, 8000);

      final d365 = mapDynamics365ToCanonical({
        'id': 'd365-1',
        'number': 'D365-1',
        'documentType': 'salesInvoice',
        'customerName': 'D365 Buyer',
        'vatRegistrationNumber': '005444333',
        'salesInvoiceLines': [
          {
            'itemNumber': 'ITEM-1',
            'description': 'License',
            'quantity': 1,
            'unitPrice': 5000,
          },
        ],
      });
      expect(d365.buyerTin, '005444333');
      expect(d365.items.single.itemCd, 'ITEM-1');

      final qne = mapQneToCanonical({
        'Id': 'qne-1',
        'DocCode': 'QNE-INV-1',
        'DocType': 'SI',
        'DebtorName': 'QNE Buyer',
        'TaxRegNo': '004333222',
        'Details': [
          {'StockCode': 'S-1', 'Description': 'Widget', 'Qty': 1, 'UnitPrice': 1000},
        ],
      });
      expect(qne.compInvoiceId, 'QNE-INV-1');
      expect(qne.buyerTin, '004333222');

      final engine = _makeEngine();
      final first = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'SAP_B1',
          externalRefId: 'SAP-DEDUP-1',
          compInvoiceId: 'SAP-DEDUP-1',
          transClass: 'B2C',
          buyerName: 'Repeat Buyer',
          items: [RawLineItemInput(itemNm: 'Item', qty: 1, unitPrice: 1000)],
        ),
      );
      final second = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'SAP_B1',
          externalRefId: 'SAP-DEDUP-1',
          compInvoiceId: 'SAP-DEDUP-1',
          transClass: 'B2C',
          buyerName: 'Repeat Buyer',
          items: [RawLineItemInput(itemNm: 'Item', qty: 1, unitPrice: 1000)],
        ),
      );
      expect(second.id, first.id);

      // Outage -> retry becomes REJECTED when invalid payload is retried
      engine.setGatewayConfig(simulateOutage: true);
      final queuedBad = await engine.ingestAndTransmitInvoice(
        const CanonicalIngestInput(
          sourceSystem: 'IES_UI',
          transClass: 'B2B',
          buyerName: 'Missing TIN Queued',
          items: [RawLineItemInput(itemNm: 'Service', qty: 1, unitPrice: 1000)],
        ),
      );
      expect(queuedBad.status, 'QUEUED_RETRY');

      engine.setGatewayConfig(simulateOutage: false);
      await engine.processRetryQueue();
      final afterRetry =
          engine.getInvoices().firstWhere((i) => i.id == queuedBad.id);
      expect(afterRetry.status, 'REJECTED');
      final dlqItem =
          engine.getDlqEntries().firstWhere((d) => d.invoiceId == queuedBad.id);
      expect(dlqItem.status, 'OPEN');
      // Gene - Dec, 25, 2026: verify retry rejection posts balanced GJ reversal and stores lossless CanonicalIngestInput in DLQ
      final canonicalItems =
          (dlqItem.canonicalPayload['items'] as List<dynamic>? ?? const []);
      expect(canonicalItems, hasLength(1));
      expect(
        (canonicalItems.first as Map)['itemNm'],
        'Service',
      );
      expect(dlqItem.canonicalPayload['buyerName'], 'Missing TIN Queued');

      final booksAfterReject = engine.getCasBooks();
      final tbAfterReject =
          booksAfterReject['trialBalance'] as Map<String, dynamic>;
      expect(tbAfterReject['isBalanced'], isTrue);
      final entriesAfterReject =
          (booksAfterReject['entries'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
      expect(
        entriesAfterReject.any(
          (e) =>
              e['bookType'] == 'GJ' &&
              e['eisUniqueId'] == queuedBad.payload.eisUniqueId &&
              e['referenceNo'].toString().startsWith('REV-'),
        ),
        isTrue,
      );

      // Reprocessing the retry-rejected DLQ entry with valid TIN must succeed with intact line item
      final reprocessed = await engine.reprocessDlq(
        dlqItem.id,
        {'buyerTin': '008999111'},
      );
      final reprocInv = reprocessed['invoice'] as Map<String, dynamic>;
      expect(reprocInv['status'], 'TRANSMITTED');
      expect(
        engine.auditTrail
            .getEntries()
            .any((a) => a.action == 'EIS_RETRY_REJECTED'),
        isTrue,
      );
    });
  });

  group('Gate 2/3/4/5: UI Validation, Dialogs, Responsive, WCAG & RBAC', () {
    testWidgets('InvoicingPosScreen validates qty, price, B2B TIN, and memo RefEisUniqueId',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final engine = _makeEngine();
      await tester.pumpWidget(
        IesApp(apiClient: IesApiClient(engineProvider: () async => engine)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Invoicing / POS'));
      await tester.pumpAndSettle();

      final submitBtn =
          find.text('Sign JWS, Encrypt AES-256 & Transmit to BIR EIS');

      await tester.enterText(
        find.widgetWithText(TextField, 'Qty'),
        '0',
      );
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();
      expect(find.text('Qty must be a positive number.'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, 'Qty'), '1');
      await tester.enterText(
        find.widgetWithText(TextField, 'Unit Price (PHP)'),
        '-50',
      );
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();
      expect(
        find.text('Unit Price (PHP) must be greater than 0.'),
        findsOneWidget,
      );

      await tester.enterText(
        find.widgetWithText(TextField, 'Unit Price (PHP)'),
        '1000',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Buyer TIN (9 digits)'),
        '123',
      );
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('B2B Buyer TIN must be 9 numeric digits'),
        findsOneWidget,
      );
    });

    testWidgets('Configure ERP Connection and Edit Permit dialogs open on seeded records without crash',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final engine = EisEngineService(persistPath: null);
      await engine.seedDefaultDemoDataIfEmpty();

      await tester.pumpWidget(
        IesApp(apiClient: IesApiClient(engineProvider: () async => engine)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('ERP Connectors'));
      await tester.pumpAndSettle();
      final cfgBtn = find.text('Configure').first;
      await tester.ensureVisible(cfgBtn);
      await tester.tap(cfgBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('Configure SAP Business One'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Vault & Audit'));
      await tester.pumpAndSettle();
      // final editPermit = find.byTooltip('Edit Permit').first;
      // await tester.ensureVisible(editPermit);
      // Gene - Dec, 23, 2026: scroll VaultAuditScreen ListView since permits sit below the fold
      final vaultScrollable = find.descendant(
        of: find.byType(VaultAuditScreen),
        matching: find.byType(Scrollable),
      );
      final editPermitAny = find.byTooltip('Edit Permit');
      // Gene - Dec, 23, 2026: drag until at least one permit row mounts (multiple permits are seeded)
      for (var i = 0; i < 20 && editPermitAny.evaluate().isEmpty; i++) {
        await tester.drag(vaultScrollable.first, const Offset(0, -400));
        await tester.pumpAndSettle();
      }
      // final editPermit = editPermitAny.first;
      // await tester.ensureVisible(editPermit);
      // await tester.tap(editPermit);
      // Gene - Dec, 25, 2026: wait for scroll settle and keep Edit Permit inside viewport before tapping
      final editPermit = editPermitAny.first;
      await tester.ensureVisible(editPermit);
      await tester.pumpAndSettle();
      if (tester.getCenter(editPermit).dy > 860) {
        await tester.drag(vaultScrollable.first, const Offset(0, -250));
        await tester.pumpAndSettle();
      }
      await tester.tap(editPermit);
      await tester.pumpAndSettle();
      expect(find.text('Edit BIR Permit'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('Renders cleanly across 375x812, 768x1024, and 1440x900 in light/dark at 1.5x text scale',
        (tester) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      final engine = EisEngineService(persistPath: null);
      await engine.seedDefaultDemoDataIfEmpty();

      final scenarios = <(Size, ThemeMode, double)>[
        (const Size(375, 812), ThemeMode.light, 1.5),
        (const Size(768, 1024), ThemeMode.dark, 1.5),
        (const Size(1440, 900), ThemeMode.light, 1.0),
      ];

      for (final (size, themeMode, scale) in scenarios) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        tester.platformDispatcher.textScaleFactorTestValue = scale;

        await tester.pumpWidget(
          IesApp(
            initialThemeMode: themeMode,
            apiClient: IesApiClient(engineProvider: () async => engine),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('Main shell satisfies labeled and minimum tap target WCAG guidelines',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final semantics = tester.ensureSemantics();
      // addTearDown(semantics.dispose);
      // Gene - Dec, 23, 2026: dispose semantics before Flutter's end-of-test handle check
      try {
        final engine = EisEngineService(persistPath: null);
        await engine.seedDefaultDemoDataIfEmpty();

        await tester.pumpWidget(
          IesApp(apiClient: IesApiClient(engineProvider: () async => engine)),
        );
        await tester.pumpAndSettle();

        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        // Gene - Dec, 25, 2026: assert Android 48x48dp tap targets and WCAG AA text contrast in light & dark themes
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));

        await tester.pumpWidget(
          IesApp(
            initialThemeMode: ThemeMode.dark,
            apiClient: IesApiClient(engineProvider: () async => engine),
          ),
        );
        await tester.pumpAndSettle();
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
      } finally {
        semantics.dispose();
      }
    });

    // Gene - Dec, 25, 2026: verify keyboard activation on NeumorphicTapPill, mobile CAS journal stacking, password recovery, Idempotency-Key, and storage archival
    testWidgets('NeumorphicTapPill activates with Enter and Space keys', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: NeumorphicTapPill(
                tooltip: 'Refresh',
                onTap: () => taps += 1,
                child: const Icon(Icons.refresh_rounded),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(taps, 2);
    });

    testWidgets('Mobile 375x812 uses concise bottom-nav labels and stacks expanded CAS journal lines cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final engine = EisEngineService(persistPath: null);
      await engine.seedDefaultDemoDataIfEmpty();

      await tester.pumpWidget(
        IesApp(apiClient: IesApiClient(engineProvider: () async => engine)),
      );
      await tester.pumpAndSettle();

      expect(find.text('ERPs'), findsOneWidget);
      expect(find.text('Books'), findsOneWidget);

      await tester.tap(find.text('Books'));
      await tester.pumpAndSettle();

      // Scroll down past the Trial Balance table so lazy ListView mounts the Book Entries ExpansionTiles
      final booksScrollable = find.byType(Scrollable).first;
      final tiles = find.byType(ExpansionTile);
      for (var i = 0; i < 12 && tiles.evaluate().isEmpty; i++) {
        await tester.drag(booksScrollable, const Offset(0, -350));
        await tester.pumpAndSettle();
      }
      // final firstTile = tiles.first;
      // await tester.ensureVisible(firstTile);
      // await tester.tap(firstTile);
      // Gene - Dec, 25, 2026: settle scroll before tapping ExpansionTile on 375x812 mobile
      final firstTile = tiles.first;
      await tester.ensureVisible(firstTile);
      await tester.pumpAndSettle();
      if (tester.getCenter(firstTile).dy > 720) {
        await tester.drag(booksScrollable, const Offset(0, -350));
        await tester.pumpAndSettle();
      }
      await tester.tap(firstTile);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Supabase mode completes password recovery, forwards Idempotency-Key, and enables storage archival',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final transport = FakeSupabaseEisTransport();
      await transport.signIn(
        email: 'admin@example.com',
        password: 'ValidPassword123',
      );
      transport.passwordRecoveryPending = true;

      final api = IesApiClient(
        baseUrl: 'https://example.supabase.co',
        supabaseTransport: transport,
      );

      await tester.pumpWidget(IesApp(apiClient: api));
      await tester.pumpAndSettle();

      expect(find.text('Set New Account Password'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'New Password'),
        'NewStrongPass2026',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Confirm New Password'),
        'NewStrongPass2026',
      );
      await tester.tap(find.text('Update Password & Continue'));
      await tester.pumpAndSettle();

      expect(transport.lastUpdatedPassword, 'NewStrongPass2026');
      expect(find.text('BIR EIS Compliance Command Center'), findsOneWidget);

      // Submit an invoice and confirm Idempotency-Key header is generated
      await tester.tap(find.text('Invoicing / POS'));
      await tester.pumpAndSettle();
      final submitBtn =
          find.text('Sign JWS, Encrypt AES-256 & Transmit to BIR EIS');
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();
      expect(transport.lastIdempotencyKey, isNotNull);
      expect(transport.lastIdempotencyKey, startsWith('ui-'));

      // Generate SLSP and confirm archiveToStorage defaults to true in Supabase mode
      await tester.tap(find.text('.DAT & 2307'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SLSP Sales (.DAT)'));
      await tester.pumpAndSettle();
      expect(transport.lastArchiveToStorage, isTrue);
    });

    testWidgets('RBAC gates unauthorized controls for cashier, auditor, and security_officer',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Cashier cannot flush retry queue or rotate keys
      final cashierApi = IesApiClient(
        baseUrl: 'https://example.supabase.co',
        supabaseTransport: _RoleScopedTransport(EisUserRole.cashier),
      );
      await tester.pumpWidget(IesApp(apiClient: cashierApi));
      await tester.pumpAndSettle();
      final flushBtn = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Flush 3-Day Retry Queue'),
      );
      expect(flushBtn.onPressed, isNull);

      await tester.tap(find.text('Vault & Audit'));
      await tester.pumpAndSettle();
      final rotateBtn = tester.widget<OutlinedButton>(
        find.widgetWithText(
          OutlinedButton,
          'Rotate RSA-2048 JWS & AES-256 Keys',
        ),
      );
      expect(rotateBtn.onPressed, isNull);

      // Auditor cannot submit invoices
      final auditorApi = IesApiClient(
        baseUrl: 'https://example.supabase.co',
        supabaseTransport: _RoleScopedTransport(EisUserRole.auditor),
      );
      await tester.pumpWidget(IesApp(apiClient: auditorApi));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Invoicing / POS'));
      await tester.pumpAndSettle();
      expect(
        find.text('View-only role (cannot issue invoices)'),
        findsOneWidget,
      );

      // Security officer gets confirmation dialog before rotating keys
      final secApi = IesApiClient(
        baseUrl: 'https://example.supabase.co',
        supabaseTransport: _RoleScopedTransport(EisUserRole.securityOfficer),
      );
      await tester.pumpWidget(IesApp(apiClient: secApi));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vault & Audit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rotate RSA-2048 JWS & AES-256 Keys').first);
      await tester.pumpAndSettle();
      expect(find.text('Rotate Signing Keys?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });
  });
}

extension on BirEisSummary {
  double get discountAmtForCheck => totalDiscountAmt;
}
