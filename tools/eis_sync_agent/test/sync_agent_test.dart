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
  /*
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
  */
  /*
  // Gene - Dec, 25, 2026: extend test helper with settle, retry, and clock options
  SyncAgentProcessor buildProcessor({
    String connector = 'generic_pos',
    String? hmacSecret,
    Duration settleDuration = Duration.zero,
    int maxRetries = 5,
    Duration retryBaseDelay = Duration.zero,
    DateTime Function()? clock,
  }) {
    return SyncAgentProcessor(
      config: SyncAgentConfig(
        supabaseUrl: 'http://127.0.0.1:${server.port}',
        apiKey: 'eis_wh_test_placeholder_key',
        inboxDir: tempInbox,
        connector: connector,
        taxpayerId: 'tp-001',
        hmacSecret: hmacSecret,
        settleDuration: settleDuration,
        maxRetries: maxRetries,
        retryBaseDelay: retryBaseDelay,
      ),
      clock: clock,
      log: (_) {},
    );
  }
  */
  // Gene - Dec, 30, 2026: add batchSize, enableHeartbeat, and log sink options to test helper
  SyncAgentProcessor buildProcessor({
    String connector = 'generic_pos',
    String? hmacSecret,
    Duration settleDuration = Duration.zero,
    int maxRetries = 5,
    Duration retryBaseDelay = Duration.zero,
    int batchSize = 200,
    bool enableHeartbeat = false,
    DateTime Function()? clock,
    void Function(String)? log,
  }) {
    return SyncAgentProcessor(
      config: SyncAgentConfig(
        supabaseUrl: 'http://127.0.0.1:${server.port}',
        apiKey: 'eis_wh_test_placeholder_key',
        inboxDir: tempInbox,
        connector: connector,
        taxpayerId: 'tp-001',
        hmacSecret: hmacSecret,
        settleDuration: settleDuration,
        maxRetries: maxRetries,
        retryBaseDelay: retryBaseDelay,
        batchSize: batchSize,
        enableHeartbeat: enableHeartbeat,
      ),
      clock: clock,
      log: log ?? (_) {},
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

  // Gene - Dec, 25, 2026: verify optional --log-file writes timestamped entries to disk
  test('writes timestamped logs to --log-file when configured', () async {
    final logFile = File('${tempInbox.path}/logs/agent.log');
    final cfg = SyncAgentConfig.parseArgs(
      [
        '--url=http://127.0.0.1:${server.port}',
        '--api-key=eis_wh_test_log',
        '--inbox=${tempInbox.path}',
        '--log-file=${logFile.path}',
      ],
      environment: const {},
    );
    final f = File('${tempInbox.path}/logtest.json');
    await f.writeAsString(jsonEncode({'compInvoiceId': 'LOG-1'}));

    final processor = SyncAgentProcessor(config: cfg, log: (_) {});
    try {
      await processor.processOnce();
    } finally {
      processor.close();
    }

    expect(await logFile.exists(), isTrue);
    final contents = await logFile.readAsString();
    expect(contents, contains('Synced logtest.json -> HTTP 200'));
  });

  // Gene - Dec, 25, 2026: skip temp, partial, dot, and Office lock files in inbox
  test('ignores temp, partial, dot, and lock filenames in inbox', () async {
    expect(SyncAgentProcessor.isEligibleFilename('invoice.tmp'), isFalse);
    expect(SyncAgentProcessor.isEligibleFilename('invoice.csv.part'), isFalse);
    expect(SyncAgentProcessor.isEligibleFilename('export.crdownload'), isFalse);
    expect(SyncAgentProcessor.isEligibleFilename('export.partial'), isFalse);
    expect(SyncAgentProcessor.isEligibleFilename(r'~$lock.csv'), isFalse);
    expect(SyncAgentProcessor.isEligibleFilename('.hidden.csv'), isFalse);
    expect(SyncAgentProcessor.isEligibleFilename('ready.csv'), isTrue);
    expect(SyncAgentProcessor.isEligibleFilename('ready.json'), isTrue);

    await File('${tempInbox.path}/draft.tmp').writeAsString('temp');
    await File('${tempInbox.path}/upload.part').writeAsString('part');
    await File('${tempInbox.path}/browser.crdownload').writeAsString('dl');
    await File('${tempInbox.path}/sync.partial').writeAsString('partial');
    await File('${tempInbox.path}/~\$lock.csv').writeAsString('lock');
    await File('${tempInbox.path}/.dotfile.json').writeAsString('{}');
    await File('${tempInbox.path}/ready.csv')
        .writeAsString('CompInvoiceId,BuyerName\nINV-1,Buyer\n');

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
    expect(await File('${tempInbox.path}/draft.tmp').exists(), isTrue);
    expect(await File('${tempInbox.path}/upload.part').exists(), isTrue);
    expect(await File('${tempInbox.path}/browser.crdownload').exists(), isTrue);
    expect(await File('${tempInbox.path}/sync.partial').exists(), isTrue);
    expect(await File('${tempInbox.path}/~\$lock.csv').exists(), isTrue);
    expect(await File('${tempInbox.path}/.dotfile.json').exists(), isTrue);
    expect(await Directory('${tempInbox.path}/failed').exists(), isFalse);
  });

  // Gene - Dec, 25, 2026: skip changing files during settle check and upload once stable
  test('defers file changing during settle window and uploads on next cycle',
      () async {
    final file = File('${tempInbox.path}/growing.csv');
    await file.writeAsString('CompInvoiceId,BuyerName\nINV-1,A\n');

    final processor = buildProcessor(
      settleDuration: const Duration(milliseconds: 140),
    );
    try {
      final firstRun = processor.processOnce();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await file.writeAsString(
        'CompInvoiceId,BuyerName\nINV-1,A\nINV-2,B\n',
      );
      final summary1 = await firstRun;
      expect(summary1.processed, 0);
      expect(summary1.skipped, 1);
      expect(receivedRequests, isEmpty);
      expect(await file.exists(), isTrue);

      final summary2 = await processor.processOnce();
      expect(summary2.processed, 1);
      expect(receivedRequests, hasLength(1));
      expect(receivedRequests.single.body['csv'], contains('INV-2,B'));
    } finally {
      processor.close();
    }
  });

  // Gene - Dec, 25, 2026: move file to failed/ with error sidecar after maxRetries 503 responses
  test('dead-letters file to failed/ with .error.json after maxRetries 503s',
      () async {
    nextStatus = 503;
    nextResponseBody = {'error': 'Service temporarily unavailable'};
    final file = File('${tempInbox.path}/flaky.json');
    await file.writeAsString(jsonEncode({'compInvoiceId': 'FLAKY-1'}));

    final processor = buildProcessor(
      maxRetries: 3,
      retryBaseDelay: Duration.zero,
    );
    try {
      final s1 = await processor.processOnce();
      expect(s1.retriedLater, 1);
      expect(s1.failed, 0);
      expect(await file.exists(), isTrue);

      final s2 = await processor.processOnce();
      expect(s2.retriedLater, 1);
      expect(s2.failed, 0);
      expect(await file.exists(), isTrue);

      final s3 = await processor.processOnce();
      expect(s3.retriedLater, 0);
      expect(s3.failed, 1);
    } finally {
      processor.close();
    }

    expect(receivedRequests, hasLength(3));
    expect(await file.exists(), isFalse);
    expect(await File('${tempInbox.path}/failed/flaky.json').exists(), isTrue);

    final errSidecar = File('${tempInbox.path}/failed/flaky.json.error.json');
    expect(await errSidecar.exists(), isTrue);
    final errJson =
        jsonDecode(await errSidecar.readAsString()) as Map<String, dynamic>;
    expect(errJson['attempts'], 3);
    expect(errJson['maxRetries'], 3);
    expect(errJson['statusCode'], 503);
    expect(
      errJson['responseBody'].toString(),
      contains('Service temporarily unavailable'),
    );
  });

  // Gene - Dec, 25, 2026: verify exponential backoff skips polls before nextAttemptAt
  test('applies exponential backoff between transient retry attempts', () async {
    nextStatus = 503;
    nextResponseBody = {'error': 'busy'};
    final file = File('${tempInbox.path}/backoff.json');
    await file.writeAsString(jsonEncode({'compInvoiceId': 'BK-1'}));

    var fakeNow = DateTime.utc(2026, 12, 25, 10, 0, 0);
    final processor = buildProcessor(
      maxRetries: 3,
      retryBaseDelay: const Duration(seconds: 10),
      clock: () => fakeNow,
    );
    try {
      // Attempt 1 at t=0 -> nextAttemptAt = t+10s
      final s1 = await processor.processOnce();
      expect(s1.retriedLater, 1);
      expect(receivedRequests, hasLength(1));

      // At t=5s, still in backoff window -> skip upload
      fakeNow = fakeNow.add(const Duration(seconds: 5));
      final sEarly = await processor.processOnce();
      expect(sEarly.skipped, 1);
      expect(sEarly.retriedLater, 0);
      expect(receivedRequests, hasLength(1));

      // Attempt 2 at t=10s -> nextAttemptAt = t+10s + 20s = t+30s
      fakeNow = fakeNow.add(const Duration(seconds: 5));
      final s2 = await processor.processOnce();
      expect(s2.retriedLater, 1);
      expect(receivedRequests, hasLength(2));

      // At t=25s, still in 20s backoff window -> skip upload
      fakeNow = fakeNow.add(const Duration(seconds: 15));
      final sEarly2 = await processor.processOnce();
      expect(sEarly2.skipped, 1);
      expect(receivedRequests, hasLength(2));

      // Attempt 3 at t=30s -> hits maxRetries=3 and moves to failed/
      fakeNow = fakeNow.add(const Duration(seconds: 5));
      final s3 = await processor.processOnce();
      expect(s3.failed, 1);
      expect(receivedRequests, hasLength(3));
      expect(
        await File('${tempInbox.path}/failed/backoff.json').exists(),
        isTrue,
      );
    } finally {
      processor.close();
    }
  });

  // Gene - Dec, 25, 2026: verify strict numeric flag parsing and CLI exit code 2
  test('validates --interval, --max-retries, and --settle-ms strictly', () async {
    final valid = SyncAgentConfig.parseArgs(
      [
        '--url=https://example.supabase.co',
        '--api-key=eis_wh_test',
        '--inbox=${tempInbox.path}',
        '--interval=10',
        '--max-retries=7',
        '--settle-ms=0',
      ],
      environment: const {},
    );
    expect(valid.pollSeconds, 10);
    expect(valid.maxRetries, 7);
    expect(valid.settleDuration, Duration.zero);

    for (final badArgs in [
      ['--interval=0'],
      ['--interval=-3'],
      ['--interval=abc'],
      ['--interval'],
      ['--max-retries=0'],
      ['--max-retries=-1'],
      ['--max-retries=xyz'],
      ['--max-retries'],
      ['--settle-ms=-1'],
      ['--settle-ms=nope'],
      ['--settle-ms'],
    ]) {
      expect(
        () => SyncAgentConfig.parseArgs(
          [
            '--url=https://example.supabase.co',
            '--api-key=eis_wh_test',
            '--inbox=${tempInbox.path}',
            ...badArgs,
          ],
          environment: const {},
        ),
        throwsFormatException,
        reason: 'Expected FormatException for $badArgs',
      );
    }

    final cliBad = await Process.run(
      Platform.resolvedExecutable,
      [
        'run',
        'bin/eis_sync_agent.dart',
        '--url=https://example.supabase.co',
        '--api-key=eis_wh_test',
        '--inbox=${tempInbox.path}',
        '--max-retries=0',
      ],
      workingDirectory: Directory.current.path,
    );
    expect(cliBad.exitCode, 2);
    expect(cliBad.stderr.toString(), contains('--max-retries'));
  });

  // Gene - Dec, 25, 2026: verify --check preflight checks readiness without uploading inbox files
  test('--check preflight verifies directories and exits 0 without uploading',
      () async {
    final pendingFile = File('${tempInbox.path}/do_not_upload.csv');
    await pendingFile.writeAsString('CompInvoiceId,BuyerName\nINV-9,Test\n');

    final processor = buildProcessor();
    try {
      final result = await processor.runPreflightCheck();
      expect(result.ok, isTrue);
      expect(result.directories['inbox']?['writable'], isTrue);
      expect(result.directories['processed']?['writable'], isTrue);
      expect(result.directories['failed']?['writable'], isTrue);
    } finally {
      processor.close();
    }

    final cliCheck = await Process.run(
      Platform.resolvedExecutable,
      [
        'run',
        'bin/eis_sync_agent.dart',
        '--url=http://127.0.0.1:${server.port}',
        '--api-key=eis_wh_test_placeholder_key',
        '--inbox=${tempInbox.path}',
        '--check',
      ],
      workingDirectory: Directory.current.path,
    );
    expect(cliCheck.exitCode, 0);
    final decoded =
        jsonDecode(cliCheck.stdout.toString()) as Map<String, dynamic>;
    expect(decoded['status'], 'ok');
    expect(receivedRequests, isEmpty);
    expect(await pendingFile.exists(), isTrue);
  });

  // Gene - Dec, 25, 2026: verify stable settle pass, 429 recovery, and network error dead-lettering
  test('uploads stable file cleanly when settleDuration > 0', () async {
    final file = File('${tempInbox.path}/stable.csv');
    await file.writeAsString('CompInvoiceId,BuyerName\nINV-STABLE,Ok\n');

    final processor = buildProcessor(
      settleDuration: const Duration(milliseconds: 50),
    );
    try {
      final summary = await processor.processOnce();
      expect(summary.processed, 1);
      expect(summary.skipped, 0);
    } finally {
      processor.close();
    }
    expect(receivedRequests, hasLength(1));
  });

  test('recovers when transient HTTP 429 clears before maxRetries', () async {
    nextStatus = 429;
    nextResponseBody = {'error': 'rate_limited'};
    final file = File('${tempInbox.path}/ratelimited.json');
    await file.writeAsString(jsonEncode({'compInvoiceId': 'RL-1'}));

    final processor = buildProcessor(maxRetries: 3);
    try {
      final s1 = await processor.processOnce();
      expect(s1.retriedLater, 1);
      expect(s1.processed, 0);

      nextStatus = 200;
      nextResponseBody = {'ackCode': 'ACK-RL'};
      final s2 = await processor.processOnce();
      expect(s2.processed, 1);
      expect(s2.failed, 0);
    } finally {
      processor.close();
    }

    expect(
      await File('${tempInbox.path}/processed/ratelimited.json').exists(),
      isTrue,
    );
  });

  test('dead-letters file after maxRetries network exceptions', () async {
    final closedServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final closedPort = closedServer.port;
    await closedServer.close(force: true);

    final file = File('${tempInbox.path}/netfail.json');
    await file.writeAsString(jsonEncode({'compInvoiceId': 'NET-1'}));

    final processor = SyncAgentProcessor(
      config: SyncAgentConfig(
        supabaseUrl: 'http://127.0.0.1:$closedPort',
        apiKey: 'eis_wh_test_placeholder_key',
        inboxDir: tempInbox,
        maxRetries: 2,
        settleDuration: Duration.zero,
        retryBaseDelay: Duration.zero,
      ),
      log: (_) {},
    );
    try {
      final s1 = await processor.processOnce();
      expect(s1.retriedLater, 1);
      final s2 = await processor.processOnce();
      expect(s2.failed, 1);
    } finally {
      processor.close();
    }

    final sidecar = File('${tempInbox.path}/failed/netfail.json.error.json');
    expect(await sidecar.exists(), isTrue);
    final errJson =
        jsonDecode(await sidecar.readAsString()) as Map<String, dynamic>;
    expect(errJson['attempts'], 2);
    expect(errJson['maxRetries'], 2);
    expect(errJson['statusCode'], isNull);
  });

  // Gene - Dec, 30, 2026: Task 7B tests for CSV/JSON batch chunking, crash-safe ledger, CLI validation, and heartbeat
  test('splits 550-row CSV into 3 chunks (200 + 200 + 150) retaining header and quoted fields',
      () async {
    final csvBuffer = StringBuffer('CompInvoiceId,BuyerName,Note\n');
    for (var i = 1; i <= 550; i++) {
      if (i == 2) {
        csvBuffer.writeln('INV-$i,"Buyer, Inc.","Line A\nLine B"');
      } else {
        csvBuffer.writeln('INV-$i,Buyer $i,Standard');
      }
    }
    final csvFile = File('${tempInbox.path}/large_batch.csv');
    await csvFile.writeAsString(csvBuffer.toString());

    final processor = buildProcessor(batchSize: 200);
    try {
      final summary = await processor.processOnce();
      expect(summary.processed, 1);
      expect(summary.failed, 0);
      expect(summary.retriedLater, 0);
    } finally {
      processor.close();
    }

    expect(receivedRequests, hasLength(3));
    final chunk0Csv = receivedRequests[0].body['csv'] as String;
    final chunk1Csv = receivedRequests[1].body['csv'] as String;
    final chunk2Csv = receivedRequests[2].body['csv'] as String;

    expect(chunk0Csv, startsWith('CompInvoiceId,BuyerName,Note\n'));
    expect(chunk1Csv, startsWith('CompInvoiceId,BuyerName,Note\n'));
    expect(chunk2Csv, startsWith('CompInvoiceId,BuyerName,Note\n'));
    expect(chunk0Csv, contains('"Buyer, Inc.","Line A\nLine B"'));
    expect(chunk0Csv, contains('INV-200,Buyer 200,Standard'));
    expect(chunk1Csv, contains('INV-201,Buyer 201,Standard'));
    expect(chunk1Csv, contains('INV-400,Buyer 400,Standard'));
    expect(chunk2Csv, contains('INV-401,Buyer 401,Standard'));
    expect(chunk2Csv, contains('INV-550,Buyer 550,Standard'));
    expect(chunk2Csv.trimRight().split('\n'), hasLength(151));

    final idemKeys = receivedRequests
        .map((r) => r.headers['idempotency-key'] ?? '')
        .toSet();
    expect(idemKeys, hasLength(3));

    expect(await csvFile.exists(), isFalse);
    expect(
      await File('${tempInbox.path}/processed/large_batch.csv').exists(),
      isTrue,
    );
    final ackFile = File('${tempInbox.path}/ack/large_batch.csv.ack.json');
    expect(await ackFile.exists(), isTrue);
    final ackJson =
        jsonDecode(await ackFile.readAsString()) as Map<String, dynamic>;
    expect(ackJson['chunkCount'], 3);
    expect(ackJson['totalChunksAcked'], 3);
    expect(ackJson['fileSha256'], isA<String>());
    expect((ackJson['chunks'] as List), hasLength(3));
  });

  test('splits 450-item JSON array and Map envelope into 200-item chunks',
      () async {
    final arrayItems = List.generate(
      450,
      (i) => {'compInvoiceId': 'ARR-${i + 1}', 'amount': 100 + i},
    );
    final arrayFile = File('${tempInbox.path}/array_batch.json');
    await arrayFile.writeAsString(jsonEncode(arrayItems));

    final envelopeItems = List.generate(
      250,
      (i) => {'compInvoiceId': 'ENV-${i + 1}'},
    );
    final envFile = File('${tempInbox.path}/envelope_batch.json');
    await envFile.writeAsString(
      jsonEncode({
        'batchId': 'B-2026',
        'source': 'erp_export',
        'invoices': envelopeItems,
      }),
    );

    final processor = buildProcessor(batchSize: 200);
    try {
      final summary = await processor.processOnce();
      expect(summary.processed, 2);
      expect(summary.failed, 0);
    } finally {
      processor.close();
    }

    expect(receivedRequests, hasLength(5));
    expect((receivedRequests[0].body['payload'] as List), hasLength(200));
    expect((receivedRequests[1].body['payload'] as List), hasLength(200));
    expect((receivedRequests[2].body['payload'] as List), hasLength(50));

    final envChunk0 = receivedRequests[3].body['payload'] as Map<String, dynamic>;
    final envChunk1 = receivedRequests[4].body['payload'] as Map<String, dynamic>;
    expect(envChunk0['batchId'], 'B-2026');
    expect(envChunk0['source'], 'erp_export');
    expect((envChunk0['invoices'] as List), hasLength(200));
    expect(envChunk1['batchId'], 'B-2026');
    expect((envChunk1['invoices'] as List), hasLength(50));
  });

  test('resumes partially acked batch from .eis_sync_ledger.jsonl without resending acked chunks',
      () async {
    final items = List.generate(
      450,
      (i) => {'compInvoiceId': 'RES-${i + 1}'},
    );
    final batchFile = File('${tempInbox.path}/resume_batch.json');
    await batchFile.writeAsString(jsonEncode(items));

    final customServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final customRequests = <Map<String, dynamic>>[];
    var failThirdChunk = true;
    customServer.listen((req) async {
      final raw = await utf8.decoder.bind(req).join();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      customRequests.add(decoded);
      if (failThirdChunk && customRequests.length == 3) {
        req.response.statusCode = 503;
        req.response.write(jsonEncode({'error': 'temp_unavailable'}));
      } else {
        req.response.statusCode = 200;
        req.response.write(jsonEncode({'ackCode': 'ACK-OK'}));
      }
      await req.response.close();
    });

    try {
      final p1 = SyncAgentProcessor(
        config: SyncAgentConfig(
          supabaseUrl: 'http://127.0.0.1:${customServer.port}',
          apiKey: 'eis_wh_super_secret_key',
          hmacSecret: 'super_secret_hmac',
          inboxDir: tempInbox,
          batchSize: 200,
          maxRetries: 3,
          settleDuration: Duration.zero,
          retryBaseDelay: Duration.zero,
        ),
        log: (_) {},
      );
      try {
        final s1 = await p1.processOnce();
        expect(s1.retriedLater, 1);
        expect(s1.processed, 0);
        expect(customRequests, hasLength(3));
        expect(await batchFile.exists(), isTrue);
      } finally {
        p1.close();
      }

      final ledgerFile = p1.config.ledgerFile;
      expect(await ledgerFile.exists(), isTrue);
      final ledgerText = await ledgerFile.readAsString();
      expect(ledgerText, isNot(contains('eis_wh_super_secret_key')));
      expect(ledgerText, isNot(contains('super_secret_hmac')));

      // Append a truncated trailing line to simulate mid-write crash.
      await ledgerFile.writeAsString(
        '{"fileSha256":"trunc',
        mode: FileMode.append,
        flush: true,
      );

      failThirdChunk = false;
      customRequests.clear();

      // Simulate fresh restart of the sync agent process.
      final p2 = SyncAgentProcessor(
        config: SyncAgentConfig(
          supabaseUrl: 'http://127.0.0.1:${customServer.port}',
          apiKey: 'eis_wh_super_secret_key',
          hmacSecret: 'super_secret_hmac',
          inboxDir: tempInbox,
          batchSize: 200,
          maxRetries: 3,
          settleDuration: Duration.zero,
          retryBaseDelay: Duration.zero,
        ),
        log: (_) {},
      );
      try {
        final s2 = await p2.processOnce();
        expect(s2.processed, 1);
        expect(s2.retriedLater, 0);
        expect(s2.failed, 0);
      } finally {
        p2.close();
      }

      // Only chunk 2 (the remaining 50 items) should be sent.
      expect(customRequests, hasLength(1));
      expect((customRequests.single['payload'] as List), hasLength(50));
      expect(
        await File('${tempInbox.path}/processed/resume_batch.json').exists(),
        isTrue,
      );
      final ackText = await File(
        '${tempInbox.path}/ack/resume_batch.json.ack.json',
      ).readAsString();
      expect(ackText, isNot(contains('eis_wh_super_secret_key')));
      expect(ackText, isNot(contains('super_secret_hmac')));
    } finally {
      await customServer.close(force: true);
    }
  });

  test('moves 100%-acked inbox file straight to processed/ with 0 HTTP calls',
      () async {
    final file = File('${tempInbox.path}/already_acked.json');
    await file.writeAsString(
      jsonEncode(
        List.generate(250, (i) => {'compInvoiceId': 'DONE-${i + 1}'}),
      ),
    );
    final fileSha = sha256.convert(await file.readAsBytes()).toString();

    final processor = buildProcessor(batchSize: 200);
    await processor.config.ledgerFile.writeAsString(
      '${jsonEncode({
        'fileSha256': fileSha,
        'fileName': 'already_acked.json',
        'chunkIndex': 0,
        'chunkCount': 2,
        'status': 'ACK',
        'httpStatus': 200,
        'ackAt': '2026-12-30T10:00:00Z',
      })}\n'
      '${jsonEncode({
        'fileSha256': fileSha,
        'fileName': 'already_acked.json',
        'chunkIndex': 1,
        'chunkCount': 2,
        'status': 'ACK',
        'httpStatus': 200,
        'ackAt': '2026-12-30T10:00:01Z',
      })}\n',
    );

    try {
      final summary = await processor.processOnce();
      expect(summary.processed, 1);
      expect(summary.failed, 0);
    } finally {
      processor.close();
    }

    expect(receivedRequests, isEmpty);
    expect(await file.exists(), isFalse);
    expect(
      await File('${tempInbox.path}/processed/already_acked.json').exists(),
      isTrue,
    );
    expect(
      await File('${tempInbox.path}/ack/already_acked.json.ack.json').exists(),
      isTrue,
    );
  });

  test('rejects invalid --batch-size values with FormatException and exit code 2',
      () async {
    for (final badArgs in [
      ['--batch-size=0'],
      ['--batch-size=-5'],
      ['--batch-size=abc'],
      ['--batch-size'],
    ]) {
      expect(
        () => SyncAgentConfig.parseArgs(
          [
            '--url=https://example.supabase.co',
            '--api-key=eis_wh_test',
            '--inbox=${tempInbox.path}',
            ...badArgs,
          ],
          environment: const {},
        ),
        throwsFormatException,
      );
    }

    final cliZero = await Process.run(
      Platform.resolvedExecutable,
      [
        'run',
        'bin/eis_sync_agent.dart',
        '--url=https://example.supabase.co',
        '--api-key=eis_wh_test',
        '--inbox=${tempInbox.path}',
        '--batch-size=0',
      ],
      workingDirectory: Directory.current.path,
    );
    expect(cliZero.exitCode, 2);
    expect(cliZero.stderr.toString(), contains('--batch-size'));

    final cliNeg = await Process.run(
      Platform.resolvedExecutable,
      [
        'run',
        'bin/eis_sync_agent.dart',
        '--url=https://example.supabase.co',
        '--api-key=eis_wh_test',
        '--inbox=${tempInbox.path}',
        '--batch-size=-5',
      ],
      workingDirectory: Directory.current.path,
    );
    expect(cliNeg.exitCode, 2);
  });

  test('sends middleware heartbeat when --heartbeat is enabled without leaking secrets',
      () async {
    final hbRequests =
        <({String path, Map<String, String> headers, Map<String, dynamic> body})>[];
    final hbServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    hbServer.listen((req) async {
      final raw = await utf8.decoder.bind(req).join();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final headers = <String, String>{};
      req.headers.forEach((k, v) => headers[k.toLowerCase()] = v.join(','));
      hbRequests.add((path: req.uri.path, headers: headers, body: decoded));
      req.response.statusCode = 200;
      req.response.write(jsonEncode({'ok': true}));
      await req.response.close();
    });

    try {
      final cfg = SyncAgentConfig.parseArgs(
        [
          '--url=http://127.0.0.1:${hbServer.port}',
          '--api-key=eis_wh_hb_secret_key',
          '--hmac-secret=hb_hmac_secret',
          '--inbox=${tempInbox.path}',
          '--heartbeat',
          '--settle-ms=0',
        ],
        environment: const {},
      );
      expect(cfg.enableHeartbeat, isTrue);

      final logs = <String>[];
      final processor = SyncAgentProcessor(config: cfg, log: logs.add);
      try {
        final f = File('${tempInbox.path}/hb_item.json');
        await f.writeAsString(jsonEncode({'compInvoiceId': 'HB-1'}));
        await processor.processOnce();
        final ok = await processor.sendHeartbeat(
          pendingFiles: 3,
          processedTotal: 1,
          failedTotal: 0,
        );
        expect(ok, isTrue);
      } finally {
        processor.close();
      }

      final mwCalls = hbRequests
          .where((r) => r.path == '/functions/v1/eis-middleware')
          .toList();
      expect(mwCalls, hasLength(2));
      expect(mwCalls.last.body['action'], 'record_agent_heartbeat');
      expect(mwCalls.last.body['pendingFiles'], 3);
      expect(mwCalls.last.body['processedCount'], 1);
      expect(mwCalls.last.body['agentVersion'], '2.1.0');
      expect(mwCalls.last.headers['x-eis-api-key'], 'eis_wh_hb_secret_key');
      expect(mwCalls.last.headers['x-eis-signature'], startsWith('sha256='));

      final joinedLogs = logs.join('\n');
      expect(joinedLogs, isNot(contains('eis_wh_hb_secret_key')));
      expect(joinedLogs, isNot(contains('hb_hmac_secret')));
    } finally {
      await hbServer.close(force: true);
    }
  });

  test('parses EIS_BATCH_SIZE and EIS_ENABLE_HEARTBEAT and swallows heartbeat failures',
      () async {
    final cfg = SyncAgentConfig.parseArgs(
      const [],
      environment: {
        'EIS_SUPABASE_URL': 'http://127.0.0.1:${server.port}',
        'EIS_API_KEY': 'eis_wh_env_key',
        'EIS_INBOX_DIR': tempInbox.path,
        'EIS_BATCH_SIZE': '50',
        'EIS_ENABLE_HEARTBEAT': 'true',
      },
    );
    expect(cfg.batchSize, 50);
    expect(cfg.enableHeartbeat, isTrue);

    expect(
      () => SyncAgentConfig.parseArgs(
        const [],
        environment: {
          'EIS_SUPABASE_URL': 'https://example.supabase.co',
          'EIS_API_KEY': 'eis_wh_env_key',
          'EIS_INBOX_DIR': tempInbox.path,
          'EIS_BATCH_SIZE': '0',
        },
      ),
      throwsFormatException,
    );

    // HTTP 500 on heartbeat should return false without throwing.
    nextStatus = 500;
    nextResponseBody = {'error': 'mw_down'};
    final pHttpErr = buildProcessor(enableHeartbeat: true);
    try {
      final ok = await pHttpErr.sendHeartbeat(pendingFiles: 2);
      expect(ok, isFalse);
      final summary = await pHttpErr.processOnce();
      expect(summary.processed, 0);
    } finally {
      pHttpErr.close();
    }

    // Network error on heartbeat should return false without throwing.
    final closedServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final closedPort = closedServer.port;
    await closedServer.close(force: true);
    final pNetErr = SyncAgentProcessor(
      config: SyncAgentConfig(
        supabaseUrl: 'http://127.0.0.1:$closedPort',
        apiKey: 'eis_wh_env_key',
        inboxDir: tempInbox,
        enableHeartbeat: true,
      ),
      log: (_) {},
    );
    try {
      expect(await pNetErr.sendHeartbeat(pendingFiles: 1), isFalse);
    } finally {
      pNetErr.close();
    }
  });
}
