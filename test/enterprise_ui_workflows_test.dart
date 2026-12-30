// Gene - Dec, 30, 2026: widget tests for Task 8A enterprise UI workflows (POS SKU/FX, Inspector PDF/Settlements, CAS Aging/COA/Period Close/GJ, Outbox pill, Command Palette)
import 'dart:convert';
import 'dart:io';

import 'package:eis/core/bir/eis_engine_service.dart';
import 'package:eis/core/bir/erp_connectors_service.dart';
import 'package:eis/core/bir/tax_calculator_service.dart';
import 'package:eis/main.dart';
import 'package:eis/services/ies_api_client.dart';
import 'package:eis/services/offline_pos_outbox_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'supabase_client_test.dart';

void main() {
  Future<({EisEngineService engine, IesApiClient api})> buildSeededLocal() async {
    final engine = EisEngineService(persistPath: null);
    await engine.seedDefaultDemoDataIfEmpty();
    final api = IesApiClient(engineProvider: () async => engine);
    return (engine: engine, api: api);
  }

  Directory mockPathProvider(WidgetTester tester) {
    final tempRoot = Directory.systemTemp.createTempSync('eis_8a_ui_test_');
    addTearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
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
    return tempRoot;
  }

  group('Task 8A Enterprise UI Workflows', () {
    testWidgets(
      'Invoicing/POS SKU Quick-Ring + USD FX (58.25) -> Inspector Download A4 PDF & partial CRJ settlement with Form 2307 CWT',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final tempRoot = mockPathProvider(tester);
        final ctx = await buildSeededLocal();
        ctx.engine.upsertProductCatalogItem(
          itemCode: 'SAAS-USD',
          itemName: 'Global SaaS License',
          unit: 'SEAT',
          unitPrice: 100.0,
          currencyCode: 'USD',
          taxClassification: 'VATABLE',
          defaultAtcCode: 'WC160',
        );

        await tester.pumpWidget(IesApp(apiClient: ctx.api));
        await tester.pumpAndSettle();

        // Navigate to Invoicing / POS tab
        await tester.tap(find.text('Invoicing / POS'));
        await tester.pumpAndSettle();

        // Pick SKU from Quick-Ring chip or picker
        final skuPicker = find.byKey(const Key('pos_sku_catalog_picker'));
        expect(skuPicker, findsOneWidget);
        expect(find.byKey(const Key('pos_manage_skus_btn')), findsOneWidget);

        final skuChip = find.textContaining('SAAS-USD');
        await tester.ensureVisible(skuChip.first);
        await tester.pumpAndSettle();
        await tester.tap(skuChip.first);
        await tester.pumpAndSettle();

        // Verify USD currency and default BSP FX rate 58.25 populated
        expect(find.byKey(const Key('pos_currency_dropdown')), findsOneWidget);
        final fxField = find.byKey(const Key('pos_fx_rate_field'));
        expect(fxField, findsOneWidget);
        final fxCtrl = tester.widget<TextField>(fxField).controller!;
        expect(fxCtrl.text, contains('58.25'));

        // Set due date
        final dueField = find.byKey(const Key('pos_due_date_field'));
        await tester.ensureVisible(dueField);
        await tester.enterText(dueField, '2026-12-31');
        await tester.pumpAndSettle();

        // Submit unpaid invoice
        final submitBtn = find.text('Sign JWS, Encrypt AES-256 & Transmit to BIR EIS');
        await tester.ensureVisible(submitBtn);
        await tester.pumpAndSettle();
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();

        // Scroll ListView down so lazy SectionCard for Last BIR EIS Transmission Result builds
        await tester.scrollUntilVisible(
          find.text('Inspect Receipt & QR'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        // Open Invoice Inspector from last transmission result
        final inspectBtn = find.text('Inspect Receipt & QR');
        await tester.ensureVisible(inspectBtn);
        await tester.pumpAndSettle();
        await tester.tap(inspectBtn);
        await tester.pumpAndSettle();

        // Verify payment & FX summary strip and PDF buttons
        expect(find.textContaining('Payment: UNPAID'), findsOneWidget);
        expect(find.textContaining('FX: USD @ 58.25'), findsOneWidget);
        final a4PdfBtn = find.byKey(const Key('inspector_download_a4_pdf'));
        expect(a4PdfBtn, findsOneWidget);
        expect(find.byKey(const Key('inspector_download_pos_pdf')), findsOneWidget);

        // Download A4 PDF and verify valid PDF file written
        await tester.tap(a4PdfBtn);
        final exportDir = Directory('${tempRoot.path}${Platform.pathSeparator}eis_exports');
        for (var i = 0; i < 10; i++) {
          await tester.pump();
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          });
          if (exportDir.existsSync() &&
              exportDir
                  .listSync()
                  .whereType<File>()
                  .any((f) => f.path.endsWith('.pdf'))) {
            break;
          }
        }
        await tester.pumpAndSettle();
        expect(exportDir.existsSync(), isTrue);
        final pdfFiles = exportDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.pdf'))
            .toList();
        expect(pdfFiles, isNotEmpty);
        expect(
          latin1.decode(pdfFiles.first.readAsBytesSync()),
          startsWith('%PDF-1.4\n'),
        );

        // Record partial CRJ settlement with Form 2307 CWT
        final recordBtn = find.byKey(const Key('inspector_record_payment_btn'));
        expect(recordBtn, findsOneWidget);
        await tester.tap(recordBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('settlement_amount_field')),
          '2500.00',
        );
        await tester.enterText(
          find.byKey(const Key('settlement_cwt_field')),
          '116.50',
        );
        await tester.enterText(
          find.byKey(const Key('settlement_ref_field')),
          'OR-2026-8801',
        );
        await tester.tap(find.text('Post Settlement'));
        await tester.pumpAndSettle();

        // Summary strip should now reflect PARTIAL payment
        expect(find.textContaining('Payment: PARTIAL'), findsOneWidget);

        // Switch to Transmission & CAS tab to verify both settlement row and CRJ entry rendered
        await tester.tap(find.text('Transmission & CAS'));
        await tester.pumpAndSettle();
        expect(find.textContaining('OR-2026-8801'), findsNWidgets(2));

        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CAS Books AR/AP Aging, Post Manual GJ Entry, and COA & Period Close (custom 6250 + lock period) work on desktop & 390px mobile',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        mockPathProvider(tester);
        final ctx = await buildSeededLocal();

        await tester.pumpWidget(IesApp(apiClient: ctx.api));
        await tester.pumpAndSettle();

        await tester.tap(find.text('CAS 6 Books'));
        await tester.pumpAndSettle();

        // 1. Post Manual GJ Entry
        final gjBtn = find.byKey(const Key('cas_post_manual_gj_btn'));
        expect(gjBtn, findsOneWidget);
        await tester.tap(gjBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextField, 'Reference No.'),
          'GJ-2026-999',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Particulars'),
          'Month-end bank fee accrual',
        );
        final debitFields = find.widgetWithText(TextField, 'Debit (PHP)');
        final creditFields = find.widgetWithText(TextField, 'Credit (PHP)');
        await tester.enterText(debitFields.at(0), '1500.00');
        await tester.enterText(creditFields.at(1), '1500.00');
        await tester.pumpAndSettle();

        await tester.tap(find.text('Post Journal Entry'));
        await tester.pumpAndSettle();
        expect(find.textContaining('GJ-2026-999'), findsWidgets);

        // 2. AR / AP Aging sub-tab
        final agingTab = find.byKey(const Key('cas_tab_aging'));
        await tester.ensureVisible(agingTab);
        await tester.tap(agingTab);
        await tester.pumpAndSettle();
        expect(find.text('Total Open'), findsOneWidget);
        expect(find.text('Download Aging CSV'), findsOneWidget);
        expect(find.text('Download Aging PDF'), findsOneWidget);

        // 3. COA & Period Close sub-tab -> Add custom account 6250 -> Close period
        final coaTab = find.byKey(const Key('cas_tab_period_close'));
        await tester.ensureVisible(coaTab);
        await tester.tap(coaTab);
        await tester.pumpAndSettle();

        final addCoaBtn = find.byKey(const Key('cas_add_custom_coa_btn'));
        await tester.ensureVisible(addCoaBtn);
        await tester.tap(addCoaBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextField, 'Account Code (e.g. 6250)'),
          '6250',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Account Name'),
          'Cloud Hosting & Telemetry',
        );
        await tester.tap(find.text('Save Account'));
        await tester.pumpAndSettle();
        expect(find.text('6250'), findsOneWidget);
        expect(find.text('Cloud Hosting & Telemetry'), findsOneWidget);

        // Close & Lock fiscal period
        final periodField = find.widgetWithText(TextField, 'Period (YYYY-MM)');
        await tester.ensureVisible(periodField);
        await tester.enterText(periodField, '2026-11');
        final closePeriodBtn = find.byKey(const Key('cas_close_period_btn'));
        await tester.ensureVisible(closePeriodBtn);
        await tester.tap(closePeriodBtn);
        await tester.pumpAndSettle();
        expect(find.textContaining('2026-11'), findsWidgets);
        expect(find.text('Unlock'), findsWidgets);

        // Resize to 390x844 mobile and verify zero overflows across CAS Aging & COA views
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        final mobileAgingTab = find.byKey(const Key('cas_tab_aging'));
        await tester.ensureVisible(mobileAgingTab);
        await tester.pumpAndSettle();
        await tester.tap(mobileAgingTab);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Offline Outbox top-bar pill appears for queued items, opens Outbox dialog, and drains on Sync; Command Palette exposes Task 8A launchers',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final transport = FakeSupabaseEisTransport();
        await transport.signIn(
          email: 'admin@example.com',
          password: 'ValidPassword123',
        );
        final outbox = OfflinePosOutboxService();
        final api = IesApiClient(
          baseUrl: transport.projectUrl,
          supabaseTransport: transport,
          outboxService: outbox,
        );
        await api.refreshSession();

        final wsId = api.activeWorkspace!.workspaceId;
        final taxpayers = await api.fetchTaxpayers();
        outbox.enqueue(
          workspaceId: wsId,
          taxpayerId: taxpayers.first.id,
          actionType: 'SUBMIT_INVOICE',
          primaryRef: 'POS-OFFLINE-001',
          payload: {
            'taxpayerId': taxpayers.first.id,
            'branchCd': '0000',
            'compInvoiceId': 'POS-OFFLINE-001',
            'sourceSystem': 'IES_UI',
            'systemType': 'POS',
            'docType': '01',
            'transClass': 'B2C',
            'buyerName': 'Walk-in Customer',
            'buyerCategory': 'REGULAR',
            'items': [
              {
                'itemNm': 'Espresso',
                'qty': 1,
                'unitPrice': 150,
                'priceIncludesVat': true,
                'taxClassification': 'VATABLE',
              },
            ],
          },
        );

        await tester.pumpWidget(IesApp(apiClient: api));
        await tester.pumpAndSettle();

        final outboxChip = find.byKey(const Key('shell_offline_outbox_chip'));
        expect(outboxChip, findsOneWidget);
        expect(find.textContaining('Outbox: 1 pending'), findsOneWidget);

        await tester.tap(outboxChip);
        await tester.pumpAndSettle();
        expect(find.text('Offline POS Outbox'), findsOneWidget);
        expect(find.textContaining('SUBMIT_INVOICE'), findsOneWidget);

        await tester.tap(find.text('Sync Outbox Now'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('shell_offline_outbox_chip')), findsNothing);

        // Open Command Palette and verify new Task 8A launchers via search filter
        await tester.tap(find.text('Cmd+K'));
        await tester.pumpAndSettle();

        final paletteSearch = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        );
        for (final pair in const [
          ('Sync Offline', 'Sync Offline POS Outbox'),
          ('AR/AP Aging', 'Open CAS Books & AR/AP Aging'),
          ('CAS Annex A-F', 'Open CAS Annex A-F & Vault Audit'),
          ('Statutory Forms', 'Open Statutory Forms (2306, 2550Q, 1604-E/F)'),
        ]) {
          await tester.enterText(paletteSearch, pair.$1);
          await tester.pumpAndSettle();
          expect(find.text(pair.$2), findsOneWidget);
        }

        // Test jumping to Statutory Reports via Command Palette
        await tester.tap(
          find.text('Open Statutory Forms (2306, 2550Q, 1604-E/F)'),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Form 2550Q'), findsWidgets);

        // Verify 390x844 mobile viewport with outbox pill active has zero overflows
        outbox.enqueue(
          workspaceId: wsId,
          taxpayerId: taxpayers.first.id,
          actionType: 'SUBMIT_INVOICE',
          primaryRef: 'POS-OFFLINE-002',
          payload: {'taxpayerId': taxpayers.first.id, 'items': []},
        );
        await tester.tap(find.byIcon(Icons.refresh_rounded).first);
        await tester.pumpAndSettle();

        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('shell_offline_outbox_chip')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Dispose widget tree so controller timers are cancelled
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });

  // Gene - Dec, 30, 2026: widget tests for Task 8B (3-way recon CSV/PDF, ERP pull & heartbeat, Forms 2306/1604-E/F & PDFs, CAS Annex A-F, 6-tab responsive sweep)
  group('Task 8B Enterprise UI Workflows', () {
    Future<void> waitForPdfExport(
      WidgetTester tester,
      Directory tempRoot, {
      int expectedMinCount = 1,
    }) async {
      final exportDir =
          Directory('${tempRoot.path}${Platform.pathSeparator}eis_exports');
      for (var i = 0; i < 12; i++) {
        await tester.pump();
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        });
        if (exportDir.existsSync()) {
          final count = exportDir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.pdf'))
              .length;
          if (count >= expectedMinCount) break;
        }
      }
      await tester.pumpAndSettle();
    }

    testWidgets(
      'Connectors: 3-Way Centavo Recon CSV/PDF, Sync Agent Online badge, and Pull Now',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final tempRoot = mockPathProvider(tester);
        final ctx = await buildSeededLocal();
        ctx.engine.recordAgentHeartbeat(
          connectionId: 'con-pos-agent',
          pendingFiles: 4,
          agentVersion: '1.2.0',
        );

        await tester.pumpWidget(IesApp(apiClient: ctx.api));
        await tester.pumpAndSettle();

        await tester.tap(find.text('ERP Connectors'));
        await tester.pumpAndSettle();

        // Sync Agent Online badge and Pull Now button render on con-pos-agent
        expect(find.textContaining('Sync Agent Online'), findsWidgets);
        expect(find.textContaining('4 pending'), findsWidgets);

        final pullBtn = find.byKey(const Key('erp_pull_btn_con-pos-agent'));
        await tester.scrollUntilVisible(
          pullBtn,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(pullBtn, findsOneWidget);
        await tester.tap(pullBtn);
        await tester.pumpAndSettle();
        expect(find.textContaining('Pulled'), findsWidgets);

        // Open 3-Way Centavo Recon dialog, load sample variance CSV, and run
        final attachBtn = find.byKey(const Key('recon_attach_erp_csv_btn'));
        await tester.scrollUntilVisible(
          attachBtn,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(attachBtn, findsOneWidget);
        await tester.tap(attachBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('recon_erp_csv_input')), findsOneWidget);
        await tester.tap(find.byKey(const Key('recon_load_sample_csv_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Run 3-Way Centavo Recon'));
        await tester.pumpAndSettle();

        expect(find.textContaining('ERP Control:'), findsWidgets);
        expect(find.textContaining('CENTAVO_VARIANCE'), findsWidgets);
        expect(find.textContaining('MISSING_IN_EIS'), findsWidgets);

        final reconPdfBtn = find.byKey(const Key('recon_download_pdf_btn'));
        await tester.scrollUntilVisible(
          reconPdfBtn,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(reconPdfBtn, findsOneWidget);
        await tester.tap(reconPdfBtn);
        await waitForPdfExport(tester, tempRoot);

        final exportDir =
            Directory('${tempRoot.path}${Platform.pathSeparator}eis_exports');
        final pdfs = exportDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.pdf'))
            .toList();
        expect(pdfs, isNotEmpty);
        expect(latin1.decode(pdfs.last.readAsBytesSync()), startsWith('%PDF-1.4\n'));
        // Verify populated Connectors + 3-Way Recon exceptions stay overflow-free on 390x844 mobile
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Statutory Reports: Form 2306 (FWT) & Form 1604-E Alphalist generation and PDF downloads',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final tempRoot = mockPathProvider(tester);
        final ctx = await buildSeededLocal();
        final tp = ctx.engine.getTaxpayers().first;

        // Seed Q4 2026 purchase carrying FWT (WC260) and EWT (WC160) so 2306 and 1604-E populate
        await ctx.engine.ingestAndTransmitInvoice(
          CanonicalIngestInput(
            taxpayerId: tp.id,
            sourceSystem: 'IES_UI',
            docType: '02',
            direction: 'PURCHASE',
            issueDtm: '2026-11-15T10:00:00',
            buyerName: 'Pacific Licensing Corp',
            buyerTin: '876543210',
            items: const [
              RawLineItemInput(
                itemNm: 'Annual Software Royalty',
                qty: 1,
                unitPrice: 10000.0,
                taxClassification: 'VAT_EXEMPT',
                atcCode: 'WC260',
              ),
              RawLineItemInput(
                itemNm: 'Compliance Retainer',
                qty: 1,
                unitPrice: 5000.0,
                taxClassification: 'VAT_EXEMPT',
                atcCode: 'WC160',
              ),
            ],
          ),
        );

        await tester.pumpWidget(IesApp(apiClient: ctx.api));
        await tester.pumpAndSettle();

        await tester.tap(find.text('.DAT & 2307'));
        await tester.pumpAndSettle();

        // Generate Form 2550Q and Form 1601-EQ and verify native PDF buttons render
        await tester.tap(find.text('Form 2550Q (VAT Return)'));
        await tester.pumpAndSettle();
        expect(find.text('Download 2550Q .PDF'), findsOneWidget);

        await tester.tap(find.text('Form 1601-EQ (EWT Return)'));
        await tester.pumpAndSettle();
        expect(find.text('Download 1601-EQ .PDF'), findsOneWidget);

        // Generate BIR Form 2306 and download PDF
        final gen2306Btn = find.byKey(const Key('statutory_generate_2306_btn'));
        await tester.scrollUntilVisible(
          gen2306Btn,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(gen2306Btn);
        await tester.pumpAndSettle();

        expect(find.textContaining('WC260'), findsWidgets);
        final pdf2306Btn =
            find.byKey(const Key('statutory_download_2306_pdf_btn'));
        await tester.scrollUntilVisible(
          pdf2306Btn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(pdf2306Btn);
        await waitForPdfExport(tester, tempRoot, expectedMinCount: 1);

        // Generate Annual Form 1604-E Alphalist and download PDF
        final gen1604Btn = find.byKey(const Key('statutory_generate_1604_btn'));
        await tester.scrollUntilVisible(
          gen1604Btn,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(gen1604Btn);
        await tester.pumpAndSettle();

        expect(find.textContaining('Pacific Licensing Corp'), findsWidgets);
        final pdf1604Btn =
            find.byKey(const Key('statutory_download_1604_pdf_btn'));
        await tester.scrollUntilVisible(
          pdf1604Btn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(pdf1604Btn);
        await waitForPdfExport(tester, tempRoot, expectedMinCount: 2);

        final exportDir =
            Directory('${tempRoot.path}${Platform.pathSeparator}eis_exports');
        final pdfs = exportDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.pdf'))
            .toList();
        expect(pdfs.length, greaterThanOrEqualTo(2));
        for (final pdf in pdfs) {
          expect(latin1.decode(pdf.readAsBytesSync()), startsWith('%PDF-1.4\n'));
        }
        // Verify populated Statutory Reports cards stay overflow-free on 390x844 mobile
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Vault & Audit: BIR CAS Annex A-F & eAFS Readiness evaluation and PDF export',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final tempRoot = mockPathProvider(tester);
        final ctx = await buildSeededLocal();

        await tester.pumpWidget(IesApp(apiClient: ctx.api));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Vault & Audit'));
        await tester.pumpAndSettle();

        final runAnnexBtn = find.byKey(const Key('vault_run_cas_annex_btn'));
        await tester.scrollUntilVisible(
          runAnnexBtn,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(runAnnexBtn);
        await tester.pumpAndSettle();

        expect(find.textContaining('7 / 7'), findsWidgets);
        expect(find.textContaining('eAFS Ready'), findsWidgets);
        expect(find.textContaining('Annex A:'), findsWidgets);
        expect(find.textContaining('Annex F:'), findsWidgets);

        final downloadAnnexPdfBtn =
            find.byKey(const Key('vault_download_cas_annex_pdf_btn'));
        await tester.scrollUntilVisible(
          downloadAnnexPdfBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(downloadAnnexPdfBtn);
        await waitForPdfExport(tester, tempRoot);

        final exportDir =
            Directory('${tempRoot.path}${Platform.pathSeparator}eis_exports');
        final pdfs = exportDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.pdf'))
            .toList();
        expect(pdfs, isNotEmpty);
        expect(latin1.decode(pdfs.last.readAsBytesSync()), startsWith('%PDF-1.4\n'));
        // Verify populated Vault & CAS Annex A-F card stays overflow-free on 390x844 mobile
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Full 6-tab navigation sweep on Desktop (1440x900) and Mobile (390x844) renders with zero overflows',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        mockPathProvider(tester);
        final ctx = await buildSeededLocal();
        ctx.engine.recordAgentHeartbeat(
          connectionId: 'con-pos-agent',
          pendingFiles: 2,
          agentVersion: '1.2.0',
        );

        await tester.pumpWidget(IesApp(apiClient: ctx.api));
        await tester.pumpAndSettle();

        for (final label in const [
          'EIS Command',
          'Invoicing / POS',
          'ERP Connectors',
          'CAS 6 Books',
          '.DAT & 2307',
          'Vault & Audit',
        ]) {
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Desktop tab $label');
        }

        // Switch to 390x844 Mobile viewport and sweep all 6 mobile tabs
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();

        for (final mobileLabel in const [
          'Command',
          'POS',
          'ERPs',
          'Books',
          'Reports',
          'Vault',
        ]) {
          await tester.tap(find.text(mobileLabel));
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Mobile tab $mobileLabel',
          );
        }

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });
}
