// Gene - Dec, 4, 2026: integration tests for desktop sync agent CSV, JSON, retry, and quarantine flows
// Gene - Dec, 5, 2026: add tests for HMAC signing, Idempotency-Key, HTTPS safety check, and Enterprise/PH ERP routing

import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:eis_sync_agent/sync_agent.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempInbox;
  late HttpServer server;
  final receivedRequests = <({Map<String, String> headers, Map<String, dynamic> body})>[];
  var nextStatus = 200;
  var nextResponseBody = <String, dynamic>{'ackCode': 'ACK-200'};

  setUp(() async {
    tempInbox = await Directory.systemTemp.createTemp('eis_sync_agent_test_');
    receivedRequests.clear();
    nextStatus = 200;
    nextResponseBody = {'ackCode': 'ACK-200', 'status': 'TRANSMITTED'};

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final rawBody = await utf8.decoder.bind(req).join();
      final decoded = jsonDecode(rawBody) as Map<String, dynamic>;
      final headers = <String, String>{};
      req.headers.forEach((name, values) {
        headers[name.toLowerCase()] = values.join(',');
      });
      receivedRequests.add((headers: headers, body: decoded));

      req.response.statusCode = nextStatus;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(nextResponseBody));
      await req.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    if (await tempInbox.exists()) {
      await tempInbox.delete(recursive: true);
    }
  });

  /*
  SyncAgentProcessor buildProcessor({String connector = 'generic_pos'}) {
    return SyncAgentProcessor(
      config: SyncAgentConfig(
        supabaseUrl: 'http://127.0.0.1:${server.port}',
        apiKey: 'eis_wh_test_placeholder_key',
        inboxDir: tempInbox,
        connector: connector,
        taxpayerId: 'tp-001',
      ),
      log: (_) {},
    );
  }
  */
  // Gene - Dec, 5, 2026: allow optional hmacSecret parameter in test helper
  SyncAgentProcessor buildProcessor({
    String connector = 'generic_pos',
    String? hmacSecret,
  }) {
    return SyncAgentProcessor(
      config: SyncAgentConfig(
        supabaseUrl: 'http://127.0.0.1:${server.port}',
        apiKey: 'eis_wh_test_placeholder_key',
        inboxDir: tempInbox,
        connector: connector,
        taxpayerId: 'tp-001',
        hmacSecret: hmacSecret,
      ),
      log: (_) {},
    );
  }

  test('uploads .csv batch with X-EIS-API-Key and archives receipt', () async {
    final csvFile = File('${tempInbox.path}/batch_01.csv');
    await csvFile.writeAsString(
      'CompInvoiceId,BuyerName,BuyerTin,DocType,TransClass,ItemNm,Qty,UnitPrice,TaxClassification,AtcCode\n'
      'INV-100,Manila Retail Corp,007123456,01,B2B,POS Roll,2,500,VATABLE,WC158\n',
    );

    final processor = buildProcessor();
    try {
      final summary = await processor.processOnce();
      expect(summary.processed, 1);
      expect(summary.failed, 0);
      expect(summary.retriedLater, 0);
    } finally {
      processor.close();
    }

    expect(receivedRequests, hasLength(1));
    expect(
      receivedRequests.single.headers['x-eis-api-key'],
      'eis_wh_test_placeholder_key',
    );
    expect(receivedRequests.single.body['action'], 'csv');
    expect(receivedRequests.single.body['taxpayerId'], 'tp-001');
    expect(await csvFile.exists(), isFalse);
    expect(await File('${tempInbox.path}/processed/batch_01.csv').exists(), isTrue);
    expect(
      await File('${tempInbox.path}/processed/batch_01.csv.receipt.json').exists(),
      isTrue,
    );
  });

  test('uploads .json generic_pos payload and moves to processed/', () async {
    final jsonFile = File('${tempInbox.path}/qb_invoice_01.json');
    await jsonFile.writeAsString(
      jsonEncode({
        'externalRefId': 'qb-dt-100',
        'compInvoiceId': 'QB-100',
        'buyerName': 'Sample PH Buyer',
        'items': [
          {'itemNm': 'Consulting', 'qty': 1, 'unitPrice': 10000},
        ],
      }),
    );

    final processor = buildProcessor();
    try {
      final summary = await processor.processOnce();
      expect(summary.processed, 1);
    } finally {
      processor.close();
    }

    expect(receivedRequests.single.body['action'], 'generic_pos');
    expect(
      (receivedRequests.single.body['payload'] as Map)['compInvoiceId'],
      'QB-100',
    );
    expect(
      await File('${tempInbox.path}/processed/qb_invoice_01.json.receipt.json')
          .exists(),
      isTrue,
    );
  });

  test('keeps file in inbox when server returns HTTP 503 for retry', () async {
    nextStatus = 503;
    nextResponseBody = {'error': 'Service temporarily unavailable'};
    final file = File('${tempInbox.path}/retry_me.json');
    await file.writeAsString(jsonEncode({'compInvoiceId': 'RETRY-1'}));

    final processor = buildProcessor();
    try {
      final summary = await processor.processOnce();
      expect(summary.retriedLater, 1);
      expect(summary.processed, 0);
      expect(summary.failed, 0);
    } finally {
      processor.close();
    }

    expect(await file.exists(), isTrue);
    expect(await Directory('${tempInbox.path}/failed').exists(), isFalse);
  });

  test('moves file to failed/ with error JSON on HTTP 400 validation error', () async {
    nextStatus = 400;
    nextResponseBody = {'error': 'SYN004: Missing Buyer TIN for B2B'};
    final file = File('${tempInbox.path}/bad_invoice.json');
    await file.writeAsString(jsonEncode({'compInvoiceId': 'BAD-1'}));

    final processor = buildProcessor();
    try {
      final summary = await processor.processOnce();
      expect(summary.failed, 1);
      expect(summary.processed, 0);
    } finally {
      processor.close();
    }

    expect(await file.exists(), isFalse);
    expect(await File('${tempInbox.path}/failed/bad_invoice.json').exists(), isTrue);
    final errJson = jsonDecode(
      await File('${tempInbox.path}/failed/bad_invoice.json.error.json')
          .readAsString(),
    ) as Map<String, dynamic>;
    expect(errJson['statusCode'], 400);
  });

  // Gene - Dec, 5, 2026: verify HMAC-SHA256 signing headers, deterministic Idempotency-Key, HTTPS enforcement, and ERP routing
  test('attaches deterministic Idempotency-Key and valid HMAC-SHA256 headers for sap_b1',
      () async {
    const testSecret = 'test_hmac_placeholder_secret';
    final file = File('${tempInbox.path}/sap_inv_01.json');
    await file.writeAsString(
      jsonEncode({
        'DocEntry': 501,
        'DocNum': 20260501,
        'ObjType': '13',
        'CardName': 'SAP PH Buyer',
        'FederalTaxID': '007123456',
      }),
    );

    final processor = buildProcessor(
      connector: 'sap_b1',
      hmacSecret: testSecret,
    );
    try {
      final summary = await processor.processOnce();
      expect(summary.processed, 1);
    } finally {
      processor.close();
    }

    expect(receivedRequests, hasLength(1));
    final req = receivedRequests.single;
    expect(req.body['action'], 'sap_b1');
    final idem = req.headers['idempotency-key'] ?? '';
    expect(idem, startsWith('agent-'));
    expect(idem.length, greaterThan(16));

    final ts = req.headers['x-eis-timestamp'] ?? '';
    final sigHeader = req.headers['x-eis-signature'] ?? '';
    expect(ts, isNotEmpty);

    final sentBody = jsonEncode(req.body);
    final expectedDigest = Hmac(sha256, utf8.encode(testSecret))
        .convert(utf8.encode('$ts.$sentBody'))
        .toString();
    expect(sigHeader, 'sha256=$expectedDigest');
  });

  test('enforces HTTPS for non-localhost endpoints unless overridden', () {
    final insecureRemote = SyncAgentConfig(
      supabaseUrl: 'http://eis.example.com',
      apiKey: 'eis_wh_test',
      inboxDir: tempInbox,
    );
    expect(insecureRemote.isUrlSafe, isFalse);

    final secureRemote = SyncAgentConfig(
      supabaseUrl: 'https://eis.example.com',
      apiKey: 'eis_wh_test',
      inboxDir: tempInbox,
    );
    expect(secureRemote.isUrlSafe, isTrue);

    final localHttp = SyncAgentConfig(
      supabaseUrl: 'http://127.0.0.1:54321',
      apiKey: 'eis_wh_test',
      inboxDir: tempInbox,
    );
    expect(localHttp.isUrlSafe, isTrue);
  });

  // Gene - Dec, 23, 2026: verify 2 MiB file cap and non-destructive duplicate archive naming
  test('moves oversized inbox file (>2 MiB) to failed/ with error JSON', () async {
    final huge = File('${tempInbox.path}/huge.json');
    await huge.writeAsBytes(List<int>.filled((2 * 1024 * 1024) + 16, 65));

    final processor = buildProcessor();
    try {
      final summary = await processor.processOnce();
      expect(summary.failed, 1);
      expect(summary.processed, 0);
    } finally {
      processor.close();
    }

    expect(await huge.exists(), isFalse);
    expect(await File('${tempInbox.path}/failed/huge.json').exists(), isTrue);
    expect(
      await File('${tempInbox.path}/failed/huge.json.error.json').exists(),
      isTrue,
    );
  });

  test('preserves earlier archived file when same filename is processed again', () async {
    final processor = buildProcessor();
    try {
      final f1 = File('${tempInbox.path}/dup.json');
      await f1.writeAsString(jsonEncode({'compInvoiceId': 'DUP-1'}));
      await processor.processOnce();

      final f2 = File('${tempInbox.path}/dup.json');
      await f2.writeAsString(jsonEncode({'compInvoiceId': 'DUP-2'}));
      await processor.processOnce();
    } finally {
      processor.close();
    }

    final processedDir = Directory('${tempInbox.path}/processed');
    final jsonFiles = await processedDir
        .list()
        .where((e) => e is File && e.path.endsWith('.json') && !e.path.endsWith('.receipt.json'))
        .toList();
    expect(jsonFiles.length, 2);
  });
}
