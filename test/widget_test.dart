// Gene - Nov, 20, 2026: Ported BIR EIS/CAS widget & calculator tests from eis_flutter and added full embedded-engine UI integration test.
// Gene - Nov, 24, 2026: Migrated Serverpod backend dialog assertions to Supabase mode.
import 'dart:convert';
// import 'package:eis_v2/core/bir/eis_engine_service.dart';
// import 'package:eis_v2/main.dart';
// import 'package:eis_v2/models/ies_models.dart';
// import 'package:eis_v2/services/ies_api_client.dart';
// Gene - Nov, 20, 2026: Updated package imports from eis_v2 to eis.
import 'package:eis/core/bir/eis_engine_service.dart';
import 'package:eis/main.dart';
import 'package:eis/models/ies_models.dart';
import 'package:eis/services/ies_api_client.dart';
// Gene - Nov, 20, 2026: Added neumorphic theme tokens import for light/dark theme verification.
import 'package:eis/theme/eis_neumorphic_theme.dart';
// Gene - Dec, 4, 2026: import EisBrandLogo for header logo assertion
import 'package:eis/widgets/neumorphic_widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
// import 'package:serverpod_flutter/serverpod_flutter.dart';

IesApiClient buildMockApiClient() {
  final mockHttp = MockClient((request) async {
    final path = request.url.path;
    if (path.endsWith('/taxpayers')) {
      return http.Response(
        jsonEncode([
          {
            'id': 'TP-001',
            'workspaceId': 'WS-PH-DEFAULT',
            'tin': '009123456',
            'taxType': 'VAT',
            'registeredName': 'Mabuhay Tech & Solutions Inc.',
            'businessName': 'Mabuhay Tech PH',
            'email': 'compliance@mabuhaytech.ph',
            'eisCertId': 'EISC2026',
            'pttNumber': 'PTT-2026-0881',
            'keyId': 'bir-009123456-eisc2026',
            'publicKeyPem': '---PUBLIC KEY---',
            'branches': [
              {
                'branchCd': '0000',
                'branchName': 'Head Office',
                'address': {
                  'Street': 'Ayala Ave',
                  'Barangay': 'Bel-Air',
                  'City': 'Makati City',
                  'Province': 'Metro Manila',
                  'ZipCode': '1226',
                },
                'lastSequence': 5,
                'invoicePrefix': 'SI-0000',
              },
            ],
          },
        ]),
        200,
      );
    }
    if (path.endsWith('/dashboard/summary')) {
      return http.Response(
        jsonEncode({
          'gatewayConfig': {'mode': 'MOCK_BIR_SIMULATOR', 'simulateOutage': false},
          'taxpayerCount': 1,
          'invoiceCounts': {
            'total': 5,
            'transmitted': 5,
            'queuedRetry': 0,
            'rejected': 0,
          },
          'financialsPhp': {
            'totalSales': 250000,
            'totalOutputVat': 27000,
            'totalCwt': 3500,
          },
          'bySource': {'IES_UI': 2, 'XERO': 1, 'QUICKBOOKS': 1, 'ODOO': 1},
          'auditChain': {'valid': true, 'totalEntries': 6},
        }),
        200,
      );
    }
    if (path.endsWith('/invoices')) {
      return http.Response(
        jsonEncode([
          {
            'id': 'INV-1',
            'taxpayerId': 'TP-001',
            'branchCd': '0000',
            'sourceSystem': 'XERO',
            'direction': 'SALES',
            'status': 'TRANSMITTED',
            'retryCount': 0,
            'threeDayDeadlineAt': '2026-11-20T00:00:00Z',
            'jwsToken': 'eyJhbGciOiJSUzI1NiJ9.payload.sig',
            'aesEnvelope': {'algorithm': 'AES-256-GCM'},
            'lastReceipt': {'ackCode': 'ACK-200', 'birAckId': 'BIR-ACK-001'},
            'payload': {
              'EisUniqueId': '20261117EISC202600000001',
              'CompInvoiceId': 'XERO-2026-104',
              'IssueDtm': '2026-11-17T12:00:00',
              'DocType': '01',
              'TransClass': 'B2B',
              'Buyer': {'RegNm': 'Bayanihan Retail Corp', 'TIN': '008445566'},
              'Summary': {
                'GrossSalesAmt': 100000,
                'TotalDiscountAmt': 0,
                'ScPwdDiscountAmt': 0,
                'NetSales': 100000,
                'VATableSales': 100000,
                'VATExemptSales': 0,
                'ZeroRatedSales': 0,
                'VATAmt': 12000,
                'WithholdingTaxAmt': 2000,
                'TotalAmountDue': 110000,
              },
            },
          },
        ]),
        200,
      );
    }
    if (path.endsWith('/cas/books')) {
      return http.Response(
        jsonEncode({
          'entries': [],
          'trialBalance': {
            'rows': [],
            'totalDebits': 112000,
            'totalCredits': 112000,
            'isBalanced': true,
          },
        }),
        200,
      );
    }
    if (path.endsWith('/audit-trail')) {
      return http.Response(
        jsonEncode({
          'verification': {'valid': true, 'totalEntries': 1, 'brokenAtSeq': null},
          'entries': [
            {
              'seq': 1,
              'id': 'AUD-000001',
              'timestamp': '2026-11-17T12:00:00Z',
              'actor': 'system.admin',
              'action': 'REGISTER_TAXPAYER_TIN',
              'taxpayerTin': '009123456',
              'entityId': 'TP-001',
              'details': 'Registered taxpayer',
              'prevHash': 'GENESIS-BIR-ANNEX-B',
              'entryHash':
                  'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789',
            },
          ],
        }),
        200,
      );
    }
    return http.Response('{}', 200);
  });

  return IesApiClient(client: mockHttp);
}

void main() {
  test(
      'EoptPreviewCalculator computes 12% VAT, SC 20% VAT-Exempt, and CWT accurately',
      () {
    final b2b = EoptPreviewCalculator.compute(
      qty: 1,
      unitPrice: 100000,
      priceIncludesVat: false,
      taxClassification: 'VATABLE',
      buyerCategory: 'REGULAR',
      atcCode: 'WC160',
    );
    expect(b2b['vat'], closeTo(12000, 0.01));
    expect(b2b['cwt'], closeTo(2000, 0.01));
    expect(b2b['totalDue'], closeTo(110000, 0.01));

    final sc = EoptPreviewCalculator.compute(
      qty: 1,
      unitPrice: 1120,
      priceIncludesVat: true,
      taxClassification: 'VATABLE',
      buyerCategory: 'SENIOR_CITIZEN',
      atcCode: null,
    );
    expect(sc['gross'], closeTo(1000, 0.01));
    expect(sc['discount'], closeTo(200, 0.01));
    expect(sc['vat'], closeTo(0, 0.01));
    expect(sc['totalDue'], closeTo(800, 0.01));
  });

  testWidgets(
      'IES App renders Command Center and switches across BIR compliance tabs (REST mock)',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(IesApp(apiClient: buildMockApiClient()));
    await tester.pumpAndSettle();

    expect(find.byType(EisBrandLogo), findsOneWidget);
    expect(find.text('IES • BIR EIS v2.01 & CAS Hub'), findsOneWidget);
    expect(find.text('5 / 5'), findsOneWidget);
    expect(find.text('XERO-2026-104'), findsOneWidget);

    await tester.tap(find.text('CAS 6 Books'));
    await tester.pumpAndSettle();
    expect(find.text('BALANCED (DR == CR)'), findsOneWidget);

    await tester.tap(find.text('Vault & Audit'));
    await tester.pumpAndSettle();
    expect(find.text('CHAIN VERIFIED (1)'), findsOneWidget);
  });

  testWidgets(
      'IES App runs standalone with embedded BIR EIS/CAS engine and transmits live invoices',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final engine = EisEngineService(persistPath: null);
    await engine.seedDefaultDemoDataIfEmpty();

    await tester.pumpWidget(
      IesApp(
        apiClient: IesApiClient(engineProvider: () async => engine),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Local Engine'), findsOneWidget);
    expect(find.text('5 / 5'), findsOneWidget);
    expect(find.text('XERO-2026-104'), findsOneWidget);

    await tester.tap(find.text('CAS 6 Books'));
    await tester.pumpAndSettle();
    expect(find.text('BALANCED (DR == CR)'), findsOneWidget);

    await tester.tap(find.text('Vault & Audit'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('CHAIN VERIFIED'),
      findsOneWidget,
    );

    // Issue a live invoice through the embedded engine and confirm KPI counter increments to 6 / 6.
    await tester.tap(find.text('Invoicing / POS'));
    await tester.pumpAndSettle();

    final submitBtn =
        find.text('Sign JWS, Encrypt AES-256 & Transmit to BIR EIS');
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    await tester.tap(find.text('EIS Command'));
    await tester.pumpAndSettle();
    expect(find.text('6 / 6'), findsOneWidget);
  });

  // Gene - Nov, 20, 2026: Verify 3-mode backend dialog (Local, Serverpod, REST) and buildServerpodApiClient normalization.
  // testWidgets(
  //     'Backend Mode dialog exposes Local, Serverpod, and REST options and configures Serverpod client',
  //     (WidgetTester tester) async {
  //   tester.view.physicalSize = const Size(1280, 860);
  //   tester.view.devicePixelRatio = 1.0;
  //   addTearDown(tester.view.resetPhysicalSize);
  //
  //   final serverpodApi = buildServerpodApiClient('http://localhost:8080');
  //   expect(serverpodApi.isServerpod, isTrue);
  //   expect(serverpodApi.isEmbedded, isFalse);
  //   expect(serverpodApi.backendMode, EisBackendMode.serverpod);
  //   expect(serverpodApi.modeChipLabel, 'Serverpod RPC');
  //   // expect(serverpodApi.baseUrl, 'http://localhost:8080/');
  //   // Gene - Nov, 20, 2026: Assert against serverpod_flutter's platform-resolved `localhost` (10.0.2.2 in widget tests targeting Android).
  //   expect(serverpodApi.baseUrl, 'http://$localhost:8080/');
  //   expect(serverpodApi.baseUrl.endsWith('/'), isTrue);
  //
  //   final engine = EisEngineService(persistPath: null);
  //   await engine.seedDefaultDemoDataIfEmpty();
  //
  //   await tester.pumpWidget(
  //     IesApp(
  //       apiClient: IesApiClient(engineProvider: () async => engine),
  //     ),
  //   );
  //   await tester.pumpAndSettle();
  //
  //   await tester.tap(find.text('Local Engine'));
  //   await tester.pumpAndSettle();
  //
  //   expect(find.text('Backend Execution Mode'), findsOneWidget);
  //   expect(find.text('Local'), findsOneWidget);
  //   expect(find.text('Serverpod'), findsOneWidget);
  //   expect(find.text('REST'), findsOneWidget);
  //
  //   await tester.tap(find.text('Serverpod'));
  //   await tester.pumpAndSettle();
  //   expect(find.text('Serverpod RPC URL'), findsOneWidget);
  //
  //   await tester.tap(find.text('Cancel'));
  //   await tester.pumpAndSettle();
  // });

  // Gene - Nov, 24, 2026: Verify 3-mode backend dialog (Local, Supabase, REST) and buildSupabaseApiClient normalization.
  testWidgets(
      'Backend Mode dialog exposes Local, Supabase, and REST options and configures Supabase client',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final supabaseApi = buildSupabaseApiClient(
      'https://example.supabase.co/',
      'sb_publishable_test',
    );
    addTearDown(supabaseApi.dispose);
    expect(supabaseApi.isSupabase, isTrue);
    expect(supabaseApi.isEmbedded, isFalse);
    expect(supabaseApi.backendMode, EisBackendMode.supabase);
    expect(supabaseApi.modeChipLabel, 'Supabase');
    expect(supabaseApi.baseUrl, 'https://example.supabase.co');
    expect(supabaseApi.baseUrl.endsWith('/'), isFalse);

    final engine = EisEngineService(persistPath: null);
    await engine.seedDefaultDemoDataIfEmpty();

    await tester.pumpWidget(
      IesApp(
        apiClient: IesApiClient(engineProvider: () async => engine),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Local Engine'));
    await tester.pumpAndSettle();

    expect(find.text('Backend Execution Mode'), findsOneWidget);
    expect(find.text('Local'), findsOneWidget);
    expect(find.text('Supabase'), findsOneWidget);
    expect(find.text('REST'), findsOneWidget);

    await tester.tap(find.text('Supabase'));
    await tester.pumpAndSettle();
    expect(find.text('Supabase Project URL'), findsOneWidget);
    expect(find.text('Supabase Publishable / Anon Key'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  // Gene - Nov, 20, 2026: Verify Soft UI 2.0 Light & Dark theme tokens and live ThemeMode toggle.
  testWidgets('Neumorphic Light and Dark theme tokens toggle cleanly',
      (WidgetTester tester) async {
    expect(EisTheme.light().extension<EisNeumorphicTokens>(), isNotNull);
    expect(EisTheme.dark().extension<EisNeumorphicTokens>(), isNotNull);

    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      IesApp(
        initialThemeMode: ThemeMode.light,
        apiClient: buildMockApiClient(),
      ),
    );
    await tester.pumpAndSettle();

    final scaffoldCtx = tester.element(find.byType(Scaffold));
    expect(Theme.of(scaffoldCtx).brightness, Brightness.light);

    await tester.tap(find.byIcon(Icons.dark_mode_rounded));
    await tester.pumpAndSettle();

    final updatedCtx = tester.element(find.byType(Scaffold));
    expect(Theme.of(updatedCtx).brightness, Brightness.dark);
    expect(find.byIcon(Icons.light_mode_rounded), findsOneWidget);
  });

  // Gene - Nov, 20, 2026: Verify responsive mobile viewport (390x844) renders NavigationBar and switches tabs without overflow.
  testWidgets('Mobile viewport renders NavigationBar and switches tabs cleanly',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(IesApp(apiClient: buildMockApiClient()));
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);

    /*
    for (final label in [
      'Invoicing / POS',
      'ERP Connectors',
      'CAS 6 Books',
      '.DAT & 2307',
      'Vault & Audit',
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    */
    // Gene - Dec, 25, 2026: match concise single-word mobile NavigationBar labels
    for (final label in [
      'POS',
      'ERPs',
      'Books',
      'Reports',
      'Vault',
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tester.scrollUntilVisible(
      find.text('CHAIN VERIFIED (1)'),
      150,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('CHAIN VERIFIED (1)'), findsOneWidget);
  });

  // Gene - Dec, 5, 2026: verify Middleware Health, DLQ workbench, 3-way Recon, and Enterprise+SME ERPs on desktop and mobile
  testWidgets(
      'Command Center and ERP Connectors expose Enterprise+SME middleware controls on desktop and mobile without overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final engine = EisEngineService(persistPath: null);
    await engine.seedDefaultDemoDataIfEmpty();

    await tester.pumpWidget(
      IesApp(apiClient: IesApiClient(engineProvider: () async => engine)),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Active ERPs:'), findsOneWidget);
    expect(find.textContaining('Open DLQ: 1'), findsOneWidget);
    expect(
      find.text('Dead-Letter Queue (DLQ) Error Workbench'),
      findsOneWidget,
    );
    // expect(find.text('SAP-OINV-99102 (SYN004)'), findsOneWidget);
    // Gene - Dec, 5, 2026: match exact sourceSystem | externalRefId (errorCode) format in DLQ workbench
    expect(find.text('SAP_B1 | SAP-OINV-99102 (SYN004)'), findsOneWidget);
    expect(
      find.text('3-Way Reconciliation (ERP vs Middleware vs BIR vs CAS)'),
      findsOneWidget,
    );

    final reconBtn = find.text('Run Reconciliation');
    await tester.ensureVisible(reconBtn);
    await tester.tap(reconBtn);
    await tester.pumpAndSettle();

    await tester.tap(find.text('ERP Connectors'));
    await tester.pumpAndSettle();

    expect(
      find.text('Enterprise ERPs (SAP B1, NetSuite, Dynamics 365 BC)'),
      findsOneWidget,
    );
    expect(find.text('SAP Business One (Service Layer)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('QNE Optimum Accounting PH'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('QNE Optimum Accounting PH'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Tax & TINs'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    // Gene - Dec, 25, 2026: ensure tab bar clears AppBar bounds before tapping
    await tester.ensureVisible(find.text('Tax & TINs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tax & TINs'));
    await tester.pumpAndSettle();
    expect(
      find.text('ERP Tax Code to BIR Classification Rules'),
      findsOneWidget,
    );

    await tester.tap(find.text('Callbacks'));
    await tester.pumpAndSettle();
    expect(
      find.text('Signed Outbound ERP Webhook Deliveries'),
      findsOneWidget,
    );

    // Switch down to mobile width and confirm segmented hub + Cards stay overflow-free
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('ERPs (Big & SME)'));
    await tester.tap(find.text('ERPs (Big & SME)'));
    await tester.pumpAndSettle();
    expect(find.text('SAP Business One (Service Layer)'), findsOneWidget);
  });
}

/*
// Original Flutter starter smoke test preserved per Code Modification & Deprecation Policy:
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:eis_v2/main.dart';

void main() {
  testWidgets('Counter increments smoke test', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(const MyApp());

    // Verify that our counter starts at 0.
    expect(find.text('0'), findsOneWidget);
    expect(find.text('1'), findsNothing);

    // Tap the '+' icon and trigger a frame.
    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();

    // Verify that our counter has incremented.
    expect(find.text('0'), findsNothing);
    expect(find.text('1'), findsOneWidget);
  });
}
*/
