// Gene - Dec, 25, 2026: widget and integration tests for overhaul UI workflows, QR inspector, partial memos, CSV pre-flight, onboarding wizard, and command palette
import 'package:eis/core/bir/eis_engine_service.dart';
import 'package:eis/main.dart';
import 'package:eis/services/ies_api_client.dart';
import 'package:eis/state/eis_app_controller.dart';
import 'package:eis/theme/eis_neumorphic_theme.dart';
import 'package:eis/widgets/compliance_charts.dart';
import 'package:eis/widgets/csv_preflight_dialog.dart';
import 'package:eis/widgets/invoice_inspector_sheet.dart';
import 'package:eis/widgets/onboarding_wizard_dialog.dart';
import 'package:eis/widgets/partial_memo_dialog.dart';
import 'package:eis/widgets/qr_code_widget.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'supabase_client_test.dart';

void main() {
  Future<IesApiClient> buildSeededLocalClient() async {
    final engine = EisEngineService(persistPath: null);
    await engine.seedDefaultDemoDataIfEmpty();
    return IesApiClient(engineProvider: () async => engine);
  }

  group('Phase 6 & 7 UI Workflows', () {
    testWidgets('ComplianceAnalyticsStrip and QrCodeWidget render cleanly on desktop and 375px mobile', (tester) async {
      final api = await buildSeededLocalClient();
      final invoices = await api.fetchInvoices();

      for (final size in const [Size(1280, 800), Size(375, 812)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            theme: EisTheme.light(),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    ComplianceAnalyticsStrip(invoices: invoices),
                    const SizedBox(height: 12),
                    const QrCodeWidget(
                      data: 'BIR-EIS|v2.01|20261225EC12345600000001|123456789-0000|01|1120.00|ABCD',
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('VAT Position & Transmission Telemetry'), findsOneWidget);
        expect(find.text('3-Day BIR SLA Countdown Radar'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('InvoiceInspectorDialog displays Receipt & QR, Transmission & CAS, and Crypto JSON tabs', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final api = await buildSeededLocalClient();
      final invoices = await api.fetchInvoices();
      final inv = invoices.first;

      await tester.pumpWidget(
        MaterialApp(
          theme: EisTheme.light(),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showInvoiceInspectorDialog(
                    ctx,
                    invoice: inv,
                    api: api,
                    allInvoices: invoices,
                  ),
                  child: const Text('Open Inspector'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Inspector'));
      await tester.pumpAndSettle();

      expect(find.text('BIR Receipt & QR'), findsOneWidget);
      expect(find.text('Download A4 EOPT Invoice (.html)'), findsOneWidget);
      expect(find.byType(QrCodeWidget), findsOneWidget);

      await tester.tap(find.text('Transmission & CAS'));
      await tester.pumpAndSettle();
      expect(find.text('Query BIR Status'), findsOneWidget);
      await tester.tap(find.text('Query BIR Status'));
      await tester.pumpAndSettle();
      expect(find.text('Remaining Creditable Net'), findsOneWidget);

      await tester.tap(find.text('Crypto Proof & JSON'));
      await tester.pumpAndSettle();
      expect(find.text('BIR EIS JSON v2.01 Payload'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PartialMemoDialog validates partial line edits and returns structured submission', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final api = await buildSeededLocalClient();
      final invoices = await api.fetchInvoices();
      final inv = invoices.firstWhere((i) => i.docType == '01' || i.docType == '02');
      PartialMemoSubmission? submitted;

      await tester.pumpWidget(
        MaterialApp(
          theme: EisTheme.light(),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    submitted = await showPartialMemoDialog(
                      ctx,
                      invoice: inv,
                      isDebit: false,
                      remainingCreditableNetSales: inv.summary.netSales,
                    );
                  },
                  child: const Text('Open Memo'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Memo'));
      await tester.pumpAndSettle();

      expect(find.text('Issue Credit Memo (DocType 03)'), findsOneWidget);
      await tester.tap(find.text('Partial Line-Level Adjustment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Transmit Credit Memo'));
      await tester.pumpAndSettle();

      expect(submitted, isNotNull);
      expect(submitted!.correctionCd, '01');
      expect(submitted!.items, isNotNull);
      expect(submitted!.items, isNotEmpty);
    });

    testWidgets('CsvPreflightDialog filters invalid rows and outputs clean CSV', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      const csv = '''InvoiceNo,BuyerName,BuyerTIN,DocType,TransClass,ItemName,Qty,UnitPrice,TaxClass,AtcCode,BranchCd,Direction
INV-GOOD-1,Acme Corp,123456789,01,B2B,Server,1,15000,VATABLE,WC158,0000,SALES
INV-BAD-2,NoTin Corp,,01,B2B,Cable,1,500,VATABLE,,0000,SALES''';

      String? resultCsv;
      await tester.pumpWidget(
        MaterialApp(
          theme: EisTheme.light(),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    resultCsv = await showCsvPreflightDialog(
                      ctx,
                      rawCsv: csv,
                    );
                  },
                  child: const Text('Pre-Flight'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Pre-Flight'));
      await tester.pumpAndSettle();

      expect(find.text('1 Valid'), findsOneWidget);
      expect(find.text('1 Flagged'), findsOneWidget);

      await tester.tap(find.text('Dispatch 1 Valid Row(s)'));
      await tester.pumpAndSettle();

      expect(resultCsv, isNotNull);
      expect(resultCsv, contains('INV-GOOD-1'));
      expect(resultCsv, isNot(contains('INV-BAD-2')));
    });

    testWidgets('TaxpayerOnboardingWizard registers taxpayer, branch, permits, and smoke invoice', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final api = await buildSeededLocalClient();
      bool? completed;

      await tester.pumpWidget(
        MaterialApp(
          theme: EisTheme.light(),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    completed = await showTaxpayerOnboardingWizard(
                      ctx,
                      api: api,
                    );
                  },
                  child: const Text('Start Wizard'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Start Wizard'));
      await tester.pumpAndSettle();

      // Step 1
      await tester.enterText(
        find.widgetWithText(TextField, '9-Digit TIN (e.g. 234567890)'),
        '555666777',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'BIR Registered Name'),
        'Laguna Precision Mfg. Corp.',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Billing / Compliance Email'),
        'tax@example.com',
      );
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      // Step 2
      await tester.enterText(
        find.widgetWithText(TextField, 'Head Office Street & Building'),
        '10 Technopark Blvd',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'BranchCd (0001)'),
        '0001',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Branch Name (e.g. Cebu Branch)'),
        'Calamba Plant',
      );
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      // Step 3 -> Provision
      await tester.tap(find.text('Register & Provision Keys'));
      await tester.pumpAndSettle();
      expect(
        find.text('Taxpayer Registered & Vault Keys Provisioned'),
        findsOneWidget,
      );

      // Step 4 -> Smoke invoice
      await tester.tap(find.text('Send Smoke Invoice'));
      await tester.pumpAndSettle();
      expect(find.text('BIR EIS Go-Live Smoke Test Passed'), findsOneWidget);

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(completed, isTrue);
      final taxpayers = await api.fetchTaxpayers();
      final created = taxpayers.firstWhere((t) => t.tin == '555666777');
      expect(created.branches.length, 2);
    });

    testWidgets('CommandPaletteDialog filters actions/invoices and EisAppController coordinates shell state', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final api = await buildSeededLocalClient();
      final ctrl = EisAppController(api: api);
      addTearDown(ctrl.dispose);
      await ctrl.refreshAll();
      expect(ctrl.taxpayers, isNotEmpty);
      expect(ctrl.invoices, isNotEmpty);

      await tester.pumpWidget(IesApp(apiClient: api));
      await tester.pumpAndSettle();

      // Open Cmd+K pill in AppBar on desktop
      expect(find.text('Cmd+K'), findsOneWidget);
      await tester.tap(find.text('Cmd+K'));
      await tester.pumpAndSettle();

      expect(
        find.text('CAS 6 Books & PFRS Financial Statements'),
        findsOneWidget,
      );
      await tester.tap(find.text('CAS 6 Books & PFRS Financial Statements'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('CAS 6 Books PFRS Income Statement & Balance Sheet and Statutory Form 2550Q & 1601-EQ work end-to-end', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final api = await buildSeededLocalClient();
      await tester.pumpWidget(IesApp(apiClient: api));
      await tester.pumpAndSettle();

      // Switch to CAS 6 Books
      await tester.tap(find.text('CAS 6 Books'));
      await tester.pumpAndSettle();
      expect(find.text('Income Statement (P&L)'), findsOneWidget);
      expect(find.text('Balance Sheet'), findsOneWidget);

      await tester.tap(find.text('Income Statement (P&L)'));
      await tester.pumpAndSettle();
      expect(find.text('Export P&L CSV'), findsOneWidget);

      await tester.tap(find.text('Balance Sheet'));
      await tester.pumpAndSettle();
      expect(find.text('Export Balance Sheet CSV'), findsOneWidget);

      // Switch to Statutory Reports and generate BIR Form 2550Q and Form 1601-EQ
      await tester.tap(find.text('.DAT & 2307'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Form 2550Q (VAT Return)'));
      await tester.pumpAndSettle();
      expect(find.text('Download 2550Q .CSV'), findsOneWidget);
      expect(find.text('Download Printable 2550Q .HTML'), findsOneWidget);

      await tester.tap(find.text('Form 1601-EQ (EWT Return)'));
      await tester.pumpAndSettle();
      expect(find.text('Download 1601-EQ .CSV'), findsOneWidget);
      expect(find.text('Download Printable 1601-EQ .HTML'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Invoicing POS presets, ERP CSV Pre-Flight, and Supabase Workspace MFA policy work end-to-end', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final transport = FakeSupabaseEisTransport();
      await transport.signIn(
        email: 'admin@example.com',
        password: 'ValidPassword123',
      );
      final api = IesApiClient(
        baseUrl: transport.projectUrl,
        supabaseTransport: transport,
      );
      await api.refreshSession();

      await tester.pumpWidget(IesApp(apiClient: api));
      await tester.pumpAndSettle();

      // Invoicing / POS Quick PH Presets
      await tester.tap(find.text('Invoicing / POS'));
      await tester.pumpAndSettle();
      expect(find.text('Zero-Rated Export'), findsOneWidget);
      await tester.tap(find.text('Zero-Rated Export'));
      await tester.pumpAndSettle();

      // ERP Connectors -> CSV & Keys segment -> Pre-Flight Workbench opens cleanly
      await tester.tap(find.text('ERP Connectors'));
      await tester.pumpAndSettle();
      final csvKeysTab = find.text('CSV & Keys');
      await tester.ensureVisible(csvKeysTab);
      await tester.pumpAndSettle();
      await tester.tap(csvKeysTab);
      await tester.pumpAndSettle();
      final preflightBtn = find.text('Pre-Flight Validate & Dispatch');
      await tester.ensureVisible(preflightBtn);
      await tester.pumpAndSettle();
      expect(preflightBtn, findsOneWidget);
      await tester.tap(preflightBtn);
      await tester.pumpAndSettle();
      expect(
        find.text('CSV Batch Pre-Flight Validation Workbench'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Update Workspace MFA enforcement policy via client
      final enabled = await api.updateWorkspaceSecurityPolicy(requireMfa: true);
      expect(enabled, isTrue);
      expect(api.activeWorkspace?.requireMfa, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
