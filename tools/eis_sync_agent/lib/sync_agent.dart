// Gene - Dec, 4, 2026: desktop ERP/POS inbox watcher and HTTPS pusher for Cloud EIS
// Gene - Dec, 5, 2026: enforce HTTPS for remote endpoints, deterministic Idempotency-Key, and optional HMAC-SHA256 signing

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';

/*
class SyncAgentConfig {
  final String supabaseUrl;
  final String apiKey;
  final Directory inboxDir;
  final String connector;
  final String? taxpayerId;
  final String? hmacSecret;
  final bool allowInsecureHttp;
  final int pollSeconds;
  // Gene - Dec, 25, 2026: optional persistent log file path for headless POS/ERP hosts
  final String? logFilePath;

  SyncAgentConfig({
    required String supabaseUrl,
    required String apiKey,
    required this.inboxDir,
    String connector = 'generic_pos',
    String? taxpayerId,
    String? hmacSecret,
    this.allowInsecureHttp = false,
    this.pollSeconds = 5,
    String? logFilePath,
  })  : supabaseUrl = supabaseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        apiKey = apiKey.trim(),
        connector = connector.trim().isEmpty ? 'generic_pos' : connector.trim(),
        taxpayerId = (taxpayerId != null && taxpayerId.trim().isNotEmpty)
            ? taxpayerId.trim()
            : null,
        hmacSecret = (hmacSecret != null && hmacSecret.trim().isNotEmpty)
            ? hmacSecret.trim()
            : null,
        logFilePath = (logFilePath != null && logFilePath.trim().isNotEmpty)
            ? logFilePath.trim()
            : null;
*/
/*
// Gene - Dec, 25, 2026: add settleDuration, maxRetries, and retry backoff settings
class SyncAgentConfig {
  final String supabaseUrl;
  final String apiKey;
  final Directory inboxDir;
  final String connector;
  final String? taxpayerId;
  final String? hmacSecret;
  final bool allowInsecureHttp;
  final int pollSeconds;
  final int maxRetries;
  final Duration settleDuration;
  final Duration retryBaseDelay;
  final Duration maxRetryDelay;
  final String? logFilePath;

  SyncAgentConfig({
    required String supabaseUrl,
    required String apiKey,
    required this.inboxDir,
    String connector = 'generic_pos',
    String? taxpayerId,
    String? hmacSecret,
    this.allowInsecureHttp = false,
    this.pollSeconds = 5,
    this.maxRetries = 5,
    this.settleDuration = const Duration(milliseconds: 300),
    this.retryBaseDelay = const Duration(seconds: 2),
    this.maxRetryDelay = const Duration(minutes: 5),
    String? logFilePath,
  })  : supabaseUrl = supabaseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        apiKey = apiKey.trim(),
        connector = connector.trim().isEmpty ? 'generic_pos' : connector.trim(),
        taxpayerId = (taxpayerId != null && taxpayerId.trim().isNotEmpty)
            ? taxpayerId.trim()
            : null,
        hmacSecret = (hmacSecret != null && hmacSecret.trim().isNotEmpty)
            ? hmacSecret.trim()
            : null,
        logFilePath = (logFilePath != null && logFilePath.trim().isNotEmpty)
            ? logFilePath.trim()
            : null;

  Uri get connectorUri => Uri.parse('$supabaseUrl/functions/v1/eis-connectors');
*/
// Gene - Dec, 30, 2026: add batchSize, enableHeartbeat, ledgerFile, and middlewareUri
class SyncAgentConfig {
  final String supabaseUrl;
  final String apiKey;
  final Directory inboxDir;
  final String connector;
  final String? taxpayerId;
  final String? hmacSecret;
  final bool allowInsecureHttp;
  final int pollSeconds;
  final int maxRetries;
  final int batchSize;
  final bool enableHeartbeat;
  final Duration settleDuration;
  final Duration retryBaseDelay;
  final Duration maxRetryDelay;
  final String? logFilePath;

  SyncAgentConfig({
    required String supabaseUrl,
    required String apiKey,
    required this.inboxDir,
    String connector = 'generic_pos',
    String? taxpayerId,
    String? hmacSecret,
    this.allowInsecureHttp = false,
    this.pollSeconds = 5,
    this.maxRetries = 5,
    this.batchSize = 200,
    this.enableHeartbeat = false,
    this.settleDuration = const Duration(milliseconds: 300),
    this.retryBaseDelay = const Duration(seconds: 2),
    this.maxRetryDelay = const Duration(minutes: 5),
    String? logFilePath,
  })  : supabaseUrl = supabaseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        apiKey = apiKey.trim(),
        connector = connector.trim().isEmpty ? 'generic_pos' : connector.trim(),
        taxpayerId = (taxpayerId != null && taxpayerId.trim().isNotEmpty)
            ? taxpayerId.trim()
            : null,
        hmacSecret = (hmacSecret != null && hmacSecret.trim().isNotEmpty)
            ? hmacSecret.trim()
            : null,
        logFilePath = (logFilePath != null && logFilePath.trim().isNotEmpty)
            ? logFilePath.trim()
            : null;

  Uri get connectorUri => Uri.parse('$supabaseUrl/functions/v1/eis-connectors');

  Uri get middlewareUri => Uri.parse('$supabaseUrl/functions/v1/eis-middleware');

  File get ledgerFile =>
      File('${inboxDir.path}${Platform.pathSeparator}.eis_sync_ledger.jsonl');

  bool get isUrlSafe {
    final uri = Uri.tryParse(supabaseUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return false;
    if (uri.scheme == 'https') return true;
    if (uri.scheme == 'http') {
      if (allowInsecureHttp) return true;
      final h = uri.host.toLowerCase();
      return h == 'localhost' || h == '127.0.0.1' || h == '10.0.2.2';
    }
    return false;
  }

/*
  static SyncAgentConfig parseArgs(
    List<String> args, {
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    String url = env['EIS_SUPABASE_URL'] ?? '';
    String apiKey = env['EIS_API_KEY'] ?? '';
    String inbox = env['EIS_INBOX_DIR'] ?? '';
    String connector = env['EIS_CONNECTOR'] ?? 'generic_pos';
    String? taxpayerId = env['EIS_TAXPAYER_ID'];
    String? hmacSecret = env['EIS_HMAC_SECRET'];
    bool allowInsecureHttp = env['EIS_ALLOW_INSECURE_HTTP'] == 'true';
    int pollSeconds = int.tryParse(env['EIS_POLL_SECONDS'] ?? '') ?? 5;
    // Gene - Dec, 25, 2026: read optional EIS_LOG_FILE or --log-file flag
    String? logFilePath = env['EIS_LOG_FILE'];

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      String? nextValue() {
        if (arg.contains('=')) {
          return arg.substring(arg.indexOf('=') + 1);
        }
        if (i + 1 < args.length) {
          i += 1;
          return args[i];
        }
        return null;
      }

      if (arg == '--url' || arg.startsWith('--url=')) {
        url = nextValue() ?? url;
      } else if (arg == '--api-key' || arg.startsWith('--api-key=')) {
        apiKey = nextValue() ?? apiKey;
      } else if (arg == '--inbox' || arg.startsWith('--inbox=')) {
        inbox = nextValue() ?? inbox;
      } else if (arg == '--connector' || arg.startsWith('--connector=')) {
        connector = nextValue() ?? connector;
      } else if (arg == '--taxpayer-id' || arg.startsWith('--taxpayer-id=')) {
        taxpayerId = nextValue();
      } else if (arg == '--hmac-secret' || arg.startsWith('--hmac-secret=')) {
        hmacSecret = nextValue();
      } else if (arg == '--allow-insecure-http') {
        allowInsecureHttp = true;
      } else if (arg == '--interval' || arg.startsWith('--interval=')) {
        final raw = nextValue();
        pollSeconds = int.tryParse(raw ?? '') ?? pollSeconds;
      } else if (arg == '--log-file' || arg.startsWith('--log-file=')) {
        logFilePath = nextValue();
      }
    }

    if (pollSeconds < 1) {
      pollSeconds = 1;
    }

    return SyncAgentConfig(
      supabaseUrl: url,
      apiKey: apiKey,
      inboxDir: Directory(inbox),
      connector: connector,
      taxpayerId: taxpayerId,
      hmacSecret: hmacSecret,
      allowInsecureHttp: allowInsecureHttp,
      pollSeconds: pollSeconds,
      logFilePath: logFilePath,
    );
  }
*/
  // Gene - Dec, 25, 2026: parse and validate numeric flags strictly instead of clamping
  static int _parseValidatedInt(
    String? raw, {
    required String name,
    required int minValue,
  }) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      throw FormatException(
        'Invalid $name value: expected an integer >= $minValue.',
      );
    }
    final parsed = int.tryParse(trimmed);
    if (parsed == null || parsed < minValue) {
      throw FormatException(
        'Invalid $name value "$trimmed": expected an integer >= $minValue.',
      );
    }
    return parsed;
  }

/*
  static SyncAgentConfig parseArgs(
    List<String> args, {
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    String url = env['EIS_SUPABASE_URL'] ?? '';
    String apiKey = env['EIS_API_KEY'] ?? '';
    String inbox = env['EIS_INBOX_DIR'] ?? '';
    String connector = env['EIS_CONNECTOR'] ?? 'generic_pos';
    String? taxpayerId = env['EIS_TAXPAYER_ID'];
    String? hmacSecret = env['EIS_HMAC_SECRET'];
    bool allowInsecureHttp = env['EIS_ALLOW_INSECURE_HTTP'] == 'true';

    final rawEnvInterval = env['EIS_POLL_SECONDS'];
    int pollSeconds = (rawEnvInterval != null && rawEnvInterval.trim().isNotEmpty)
        ? _parseValidatedInt(
            rawEnvInterval,
            name: 'EIS_POLL_SECONDS',
            minValue: 1,
          )
        : 5;

    final rawEnvRetries = env['EIS_MAX_RETRIES'];
    int maxRetries = (rawEnvRetries != null && rawEnvRetries.trim().isNotEmpty)
        ? _parseValidatedInt(
            rawEnvRetries,
            name: 'EIS_MAX_RETRIES',
            minValue: 1,
          )
        : 5;

    final rawEnvSettle = env['EIS_SETTLE_MS'];
    int settleMs = (rawEnvSettle != null && rawEnvSettle.trim().isNotEmpty)
        ? _parseValidatedInt(
            rawEnvSettle,
            name: 'EIS_SETTLE_MS',
            minValue: 0,
          )
        : 300;

    String? logFilePath = env['EIS_LOG_FILE'];

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      String? nextValue() {
        if (arg.contains('=')) {
          return arg.substring(arg.indexOf('=') + 1);
        }
        if (i + 1 < args.length) {
          i += 1;
          return args[i];
        }
        return null;
      }

      if (arg == '--url' || arg.startsWith('--url=')) {
        url = nextValue() ?? url;
      } else if (arg == '--api-key' || arg.startsWith('--api-key=')) {
        apiKey = nextValue() ?? apiKey;
      } else if (arg == '--inbox' || arg.startsWith('--inbox=')) {
        inbox = nextValue() ?? inbox;
      } else if (arg == '--connector' || arg.startsWith('--connector=')) {
        connector = nextValue() ?? connector;
      } else if (arg == '--taxpayer-id' || arg.startsWith('--taxpayer-id=')) {
        taxpayerId = nextValue();
      } else if (arg == '--hmac-secret' || arg.startsWith('--hmac-secret=')) {
        hmacSecret = nextValue();
      } else if (arg == '--allow-insecure-http') {
        allowInsecureHttp = true;
      } else if (arg == '--interval' || arg.startsWith('--interval=')) {
        pollSeconds = _parseValidatedInt(
          nextValue(),
          name: '--interval',
          minValue: 1,
        );
      } else if (arg == '--max-retries' || arg.startsWith('--max-retries=')) {
        maxRetries = _parseValidatedInt(
          nextValue(),
          name: '--max-retries',
          minValue: 1,
        );
      } else if (arg == '--settle-ms' || arg.startsWith('--settle-ms=')) {
        settleMs = _parseValidatedInt(
          nextValue(),
          name: '--settle-ms',
          minValue: 0,
        );
      } else if (arg == '--log-file' || arg.startsWith('--log-file=')) {
        logFilePath = nextValue();
      }
    }

    return SyncAgentConfig(
      supabaseUrl: url,
      apiKey: apiKey,
      inboxDir: Directory(inbox),
      connector: connector,
      taxpayerId: taxpayerId,
      hmacSecret: hmacSecret,
      allowInsecureHttp: allowInsecureHttp,
      pollSeconds: pollSeconds,
      maxRetries: maxRetries,
      settleDuration: Duration(milliseconds: settleMs),
      logFilePath: logFilePath,
    );
  }
*/
  // Gene - Dec, 30, 2026: parse and validate --batch-size / EIS_BATCH_SIZE and --heartbeat / EIS_ENABLE_HEARTBEAT
  static SyncAgentConfig parseArgs(
    List<String> args, {
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    String url = env['EIS_SUPABASE_URL'] ?? '';
    String apiKey = env['EIS_API_KEY'] ?? '';
    String inbox = env['EIS_INBOX_DIR'] ?? '';
    String connector = env['EIS_CONNECTOR'] ?? 'generic_pos';
    String? taxpayerId = env['EIS_TAXPAYER_ID'];
    String? hmacSecret = env['EIS_HMAC_SECRET'];
    bool allowInsecureHttp = env['EIS_ALLOW_INSECURE_HTTP'] == 'true';
    bool enableHeartbeat =
        env['EIS_ENABLE_HEARTBEAT']?.trim().toLowerCase() == 'true';

    final rawEnvInterval = env['EIS_POLL_SECONDS'];
    int pollSeconds = (rawEnvInterval != null && rawEnvInterval.trim().isNotEmpty)
        ? _parseValidatedInt(
            rawEnvInterval,
            name: 'EIS_POLL_SECONDS',
            minValue: 1,
          )
        : 5;

    final rawEnvRetries = env['EIS_MAX_RETRIES'];
    int maxRetries = (rawEnvRetries != null && rawEnvRetries.trim().isNotEmpty)
        ? _parseValidatedInt(
            rawEnvRetries,
            name: 'EIS_MAX_RETRIES',
            minValue: 1,
          )
        : 5;

    final rawEnvBatchSize = env['EIS_BATCH_SIZE'];
    int batchSize = (rawEnvBatchSize != null && rawEnvBatchSize.trim().isNotEmpty)
        ? _parseValidatedInt(
            rawEnvBatchSize,
            name: 'EIS_BATCH_SIZE',
            minValue: 1,
          )
        : 200;

    final rawEnvSettle = env['EIS_SETTLE_MS'];
    int settleMs = (rawEnvSettle != null && rawEnvSettle.trim().isNotEmpty)
        ? _parseValidatedInt(
            rawEnvSettle,
            name: 'EIS_SETTLE_MS',
            minValue: 0,
          )
        : 300;

    String? logFilePath = env['EIS_LOG_FILE'];

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      String? nextValue() {
        if (arg.contains('=')) {
          return arg.substring(arg.indexOf('=') + 1);
        }
        if (i + 1 < args.length) {
          i += 1;
          return args[i];
        }
        return null;
      }

      if (arg == '--url' || arg.startsWith('--url=')) {
        url = nextValue() ?? url;
      } else if (arg == '--api-key' || arg.startsWith('--api-key=')) {
        apiKey = nextValue() ?? apiKey;
      } else if (arg == '--inbox' || arg.startsWith('--inbox=')) {
        inbox = nextValue() ?? inbox;
      } else if (arg == '--connector' || arg.startsWith('--connector=')) {
        connector = nextValue() ?? connector;
      } else if (arg == '--taxpayer-id' || arg.startsWith('--taxpayer-id=')) {
        taxpayerId = nextValue();
      } else if (arg == '--hmac-secret' || arg.startsWith('--hmac-secret=')) {
        hmacSecret = nextValue();
      } else if (arg == '--allow-insecure-http') {
        allowInsecureHttp = true;
      } else if (arg == '--heartbeat') {
        enableHeartbeat = true;
      } else if (arg.startsWith('--heartbeat=')) {
        enableHeartbeat = nextValue()?.trim().toLowerCase() == 'true';
      } else if (arg == '--interval' || arg.startsWith('--interval=')) {
        pollSeconds = _parseValidatedInt(
          nextValue(),
          name: '--interval',
          minValue: 1,
        );
      } else if (arg == '--max-retries' || arg.startsWith('--max-retries=')) {
        maxRetries = _parseValidatedInt(
          nextValue(),
          name: '--max-retries',
          minValue: 1,
        );
      } else if (arg == '--batch-size' || arg.startsWith('--batch-size=')) {
        batchSize = _parseValidatedInt(
          nextValue(),
          name: '--batch-size',
          minValue: 1,
        );
      } else if (arg == '--settle-ms' || arg.startsWith('--settle-ms=')) {
        settleMs = _parseValidatedInt(
          nextValue(),
          name: '--settle-ms',
          minValue: 0,
        );
      } else if (arg == '--log-file' || arg.startsWith('--log-file=')) {
        logFilePath = nextValue();
      }
    }

    return SyncAgentConfig(
      supabaseUrl: url,
      apiKey: apiKey,
      inboxDir: Directory(inbox),
      connector: connector,
      taxpayerId: taxpayerId,
      hmacSecret: hmacSecret,
      allowInsecureHttp: allowInsecureHttp,
      pollSeconds: pollSeconds,
      maxRetries: maxRetries,
      batchSize: batchSize,
      enableHeartbeat: enableHeartbeat,
      settleDuration: Duration(milliseconds: settleMs),
      logFilePath: logFilePath,
    );
  }
}

/*
class SyncProcessSummary {
  final int processed;
  final int retriedLater;
  final int failed;

  const SyncProcessSummary({
    this.processed = 0,
    this.retriedLater = 0,
    this.failed = 0,
  });
}
*/
// Gene - Dec, 25, 2026: track skipped files and expose preflight readiness result
class SyncProcessSummary {
  final int processed;
  final int retriedLater;
  final int failed;
  final int skipped;

  const SyncProcessSummary({
    this.processed = 0,
    this.retriedLater = 0,
    this.failed = 0,
    this.skipped = 0,
  });
}

class SyncPreflightResult {
  final bool ok;
  final String status;
  final String connectorUri;
  final String connector;
  final bool httpsSafe;
  final bool allowInsecureHttp;
  final bool apiKeyConfigured;
  final bool hmacSigningEnabled;
  final int pollSeconds;
  final int maxRetries;
  final int settleMs;
  final Map<String, Map<String, dynamic>> directories;
  final List<String> errors;

  const SyncPreflightResult({
    required this.ok,
    required this.status,
    required this.connectorUri,
    required this.connector,
    required this.httpsSafe,
    required this.allowInsecureHttp,
    required this.apiKeyConfigured,
    required this.hmacSigningEnabled,
    required this.pollSeconds,
    required this.maxRetries,
    required this.settleMs,
    required this.directories,
    required this.errors,
  });

  Map<String, dynamic> toJson() => {
        'status': status,
        'ok': ok,
        'connectorUri': connectorUri,
        'connector': connector,
        'httpsSafe': httpsSafe,
        'allowInsecureHttp': allowInsecureHttp,
        'apiKeyConfigured': apiKeyConfigured,
        'hmacSigningEnabled': hmacSigningEnabled,
        'pollSeconds': pollSeconds,
        'maxRetries': maxRetries,
        'settleMs': settleMs,
        'directories': directories,
        if (errors.isNotEmpty) 'errors': errors,
      };
}

class _FileRetryState {
  final int attempts;
  final DateTime nextAttemptAt;

  const _FileRetryState({
    required this.attempts,
    required this.nextAttemptAt,
  });
}

/*
class SyncAgentProcessor {
  final SyncAgentConfig config;
  final HttpClient _httpClient;
  final void Function(String message) log;

/*
  SyncAgentProcessor({
    required this.config,
    HttpClient? httpClient,
    void Function(String message)? log,
  })  : _httpClient = httpClient ??
            (HttpClient()..connectionTimeout = const Duration(seconds: 20)),
        log = log ?? stdout.writeln;
*/
  // Gene - Dec, 25, 2026: mirror timestamped log lines to config.logFilePath when configured
  SyncAgentProcessor({
    required this.config,
    HttpClient? httpClient,
    void Function(String message)? log,
  })  : _httpClient = httpClient ??
            (HttpClient()..connectionTimeout = const Duration(seconds: 20)),
        log = _buildLogger(
          baseLog: log ?? stdout.writeln,
          logFilePath: config.logFilePath,
        );
*/
/*
// Gene - Dec, 25, 2026: track per-file retry backoff state and allow clock injection for tests
class SyncAgentProcessor {
  final SyncAgentConfig config;
  final HttpClient _httpClient;
  final void Function(String message) log;
  final DateTime Function() _clock;
  final Map<String, _FileRetryState> _retryStates = {};
*/
// Gene - Dec, 30, 2026: track cumulative processed/failed counts for middleware heartbeats
class SyncAgentProcessor {
  final SyncAgentConfig config;
  final HttpClient _httpClient;
  final void Function(String message) log;
  final DateTime Function() _clock;
  final Map<String, _FileRetryState> _retryStates = {};
  int _processedTotal = 0;
  int _failedTotal = 0;

  SyncAgentProcessor({
    required this.config,
    HttpClient? httpClient,
    void Function(String message)? log,
    DateTime Function()? clock,
  })  : _httpClient = httpClient ??
            (HttpClient()..connectionTimeout = const Duration(seconds: 20)),
        _clock = clock ?? DateTime.now,
        log = _buildLogger(
          baseLog: log ?? stdout.writeln,
          logFilePath: config.logFilePath,
        );

  static void Function(String message) _buildLogger({
    required void Function(String message) baseLog,
    String? logFilePath,
  }) {
    if (logFilePath == null || logFilePath.trim().isEmpty) {
      return baseLog;
    }
    final file = File(logFilePath);
    return (String message) {
      baseLog(message);
      try {
        if (!file.parent.existsSync()) {
          file.parent.createSync(recursive: true);
        }
        final ts = DateTime.now().toUtc().toIso8601String();
        file.writeAsStringSync(
          '[$ts] $message\n',
          mode: FileMode.append,
          flush: true,
        );
      } catch (_) {
        // Keep agent running even if disk log write fails.
      }
    };
  }

  void close({bool force = false}) {
    _httpClient.close(force: force);
  }

  // Gene - Dec, 23, 2026: cap inbox file size to 2 MiB to match Edge Function bounded parser
  static const int maxFileBytes = 2 * 1024 * 1024;

/*
  static bool isEligibleFilename(String name) {
    final lower = name.toLowerCase();
    if (name.startsWith('.')) return false;
    if (lower.endsWith('.tmp') ||
        lower.endsWith('.receipt.json') ||
        lower.endsWith('.error.json')) {
      return false;
    }
    return lower.endsWith('.csv') || lower.endsWith('.json');
  }

  Future<SyncProcessSummary> processOnce() async {
    if (!await config.inboxDir.exists()) {
      return const SyncProcessSummary();
    }

    final files = <File>[];
    await for (final entity in config.inboxDir.list(followLinks: false)) {
      if (entity is File) {
        final name = _basename(entity.path);
        if (isEligibleFilename(name)) {
          files.add(entity);
        }
      }
    }
    files.sort((a, b) => _basename(a.path).compareTo(_basename(b.path)));

    var processed = 0;
    var retriedLater = 0;
    var failed = 0;

    for (final file in files) {
      final name = _basename(file.path);
      try {
        // Gene - Dec, 23, 2026: reject oversized files before reading into memory
        final stat = await file.stat();
        if (stat.size > maxFileBytes) {
          await _moveToFolder(
            file,
            folderName: 'failed',
            sidecarSuffix: '.error.json',
            sidecarBody: jsonEncode({
              'file': name,
              'error': 'File exceeds 2 MiB upload limit (${stat.size} bytes).',
              'failedAt': DateTime.now().toUtc().toIso8601String(),
            }),
          );
          failed += 1;
          log('Rejected oversized file $name (${stat.size} bytes); moved to failed/.');
          continue;
        }
        final rawText = await file.readAsString();
        final requestBody = _buildRequestPayload(name, rawText);
        if (requestBody == null) {
          await _moveToFolder(
            file,
            folderName: 'failed',
            sidecarSuffix: '.error.json',
            sidecarBody: jsonEncode({
              'file': name,
              'error': 'Invalid or unsupported file payload.',
              'failedAt': DateTime.now().toUtc().toIso8601String(),
            }),
          );
          failed += 1;
          continue;
        }

        final response = await _postJson(
          requestBody,
          idempotencySeed: '$name:$rawText',
        );
        if (response.statusCode >= 200 && response.statusCode < 300) {
          await _moveToFolder(
            file,
            folderName: 'processed',
            sidecarSuffix: '.receipt.json',
            sidecarBody: response.body.trim().isEmpty
                ? jsonEncode({'status': response.statusCode})
                : response.body,
          );
          processed += 1;
          log('Synced $name -> HTTP ${response.statusCode}');
        } else if (response.statusCode == 408 ||
            response.statusCode == 429 ||
            response.statusCode >= 500) {
          retriedLater += 1;
          log(
            'Transient HTTP ${response.statusCode} for $name; keeping in inbox for retry.',
          );
        } else {
          await _moveToFolder(
            file,
            folderName: 'failed',
            sidecarSuffix: '.error.json',
            sidecarBody: jsonEncode({
              'file': name,
              'statusCode': response.statusCode,
              'response': _tryDecodeJson(response.body) ?? response.body,
              'failedAt': DateTime.now().toUtc().toIso8601String(),
            }),
          );
          failed += 1;
          log(
            'Rejected $name (HTTP ${response.statusCode}); moved to failed/.',
          );
        }
      } catch (e) {
        retriedLater += 1;
        log('Network or read error for $name ($e); keeping in inbox for retry.');
      }
    }

    return SyncProcessSummary(
      processed: processed,
      retriedLater: retriedLater,
      failed: failed,
    );
  }
*/
/*
  // Gene - Dec, 25, 2026: ignore partial/lock filenames, verify file stability, and cap transient retries
  static bool isEligibleFilename(String name) {
    final lower = name.toLowerCase();
    if (name.startsWith('.') || name.startsWith(r'~$')) return false;
    if (lower.endsWith('.tmp') ||
        lower.endsWith('.part') ||
        lower.endsWith('.crdownload') ||
        lower.endsWith('.partial') ||
        lower.endsWith('.receipt.json') ||
        lower.endsWith('.error.json')) {
      return false;
    }
    return lower.endsWith('.csv') || lower.endsWith('.json');
  }
*/
  // Gene - Dec, 30, 2026: also ignore .ack.json sidecars alongside dotfiles and temp files
  static bool isEligibleFilename(String name) {
    final lower = name.toLowerCase();
    if (name.startsWith('.') || name.startsWith(r'~$')) return false;
    if (lower.endsWith('.tmp') ||
        lower.endsWith('.part') ||
        lower.endsWith('.crdownload') ||
        lower.endsWith('.partial') ||
        lower.endsWith('.ack.json') ||
        lower.endsWith('.receipt.json') ||
        lower.endsWith('.error.json')) {
      return false;
    }
    return lower.endsWith('.csv') || lower.endsWith('.json');
  }

  Future<SyncPreflightResult> runPreflightCheck() async {
    final errors = <String>[];
    if (config.supabaseUrl.isEmpty) {
      errors.add('Missing --url (EIS_SUPABASE_URL).');
    } else if (!config.isUrlSafe) {
      errors.add('Insecure URL rejected: ${config.supabaseUrl}.');
    }
    if (config.apiKey.isEmpty) {
      errors.add('Missing --api-key (EIS_API_KEY).');
    }
    if (config.inboxDir.path.trim().isEmpty) {
      errors.add('Missing --inbox (EIS_INBOX_DIR).');
    }

    final sep = Platform.pathSeparator;
    final dirTargets = <String, Directory>{
      'inbox': config.inboxDir,
      'processed': Directory('${config.inboxDir.path}${sep}processed'),
      'failed': Directory('${config.inboxDir.path}${sep}failed'),
    };
    final dirStatuses = <String, Map<String, dynamic>>{};

    if (config.inboxDir.path.trim().isNotEmpty) {
      for (final entry in dirTargets.entries) {
        final probe = await _probeDirectoryWritable(entry.value);
        dirStatuses[entry.key] = probe;
        if (probe['writable'] != true) {
          errors.add(
            'Directory ${entry.key} (${entry.value.path}) is not writable: ${probe['error']}',
          );
        }
      }
    }

    final ok = errors.isEmpty;
    return SyncPreflightResult(
      ok: ok,
      status: ok ? 'ok' : 'error',
      connectorUri: config.supabaseUrl.isEmpty
          ? ''
          : config.connectorUri.toString(),
      connector: config.connector,
      httpsSafe: config.isUrlSafe,
      allowInsecureHttp: config.allowInsecureHttp,
      apiKeyConfigured: config.apiKey.isNotEmpty,
      hmacSigningEnabled: config.hmacSecret != null,
      pollSeconds: config.pollSeconds,
      maxRetries: config.maxRetries,
      settleMs: config.settleDuration.inMilliseconds,
      directories: dirStatuses,
      errors: errors,
    );
  }

  Future<Map<String, dynamic>> _probeDirectoryWritable(Directory dir) async {
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final probeFile = File(
        '${dir.path}${Platform.pathSeparator}.eis_check_${pid}_${_clock().microsecondsSinceEpoch}.tmp',
      );
      await probeFile.writeAsString('ok', flush: true);
      await probeFile.delete();
      return {'path': dir.path, 'writable': true};
    } catch (e) {
      return {'path': dir.path, 'writable': false, 'error': e.toString()};
    }
  }

  Future<FileStat?> _checkFileSettled(File file) async {
    final firstStat = await file.stat();
    if (firstStat.type == FileSystemEntityType.notFound) {
      return null;
    }
    if (config.settleDuration <= Duration.zero) {
      return firstStat;
    }
    await Future<void>.delayed(config.settleDuration);
    final secondStat = await file.stat();
    if (secondStat.type == FileSystemEntityType.notFound) {
      return null;
    }
    if (firstStat.size != secondStat.size ||
        firstStat.modified != secondStat.modified) {
      return null;
    }
    return secondStat;
  }

/*
  Future<SyncProcessSummary> processOnce() async {
    if (!await config.inboxDir.exists()) {
      return const SyncProcessSummary();
    }

    final files = <File>[];
    await for (final entity in config.inboxDir.list(followLinks: false)) {
      if (entity is File) {
        final name = _basename(entity.path);
        if (isEligibleFilename(name)) {
          files.add(entity);
        }
      }
    }
    files.sort((a, b) => _basename(a.path).compareTo(_basename(b.path)));

    final activePaths = files.map((f) => f.path).toSet();
    _retryStates.removeWhere((path, _) => !activePaths.contains(path));

    var processed = 0;
    var retriedLater = 0;
    var failed = 0;
    var skipped = 0;

    for (final file in files) {
      final name = _basename(file.path);
      final retryState = _retryStates[file.path];
      if (retryState != null && _clock().isBefore(retryState.nextAttemptAt)) {
        skipped += 1;
        continue;
      }

      try {
        final stat = await _checkFileSettled(file);
        if (stat == null) {
          skipped += 1;
          log('Skipping $name; file is still changing or unavailable.');
          continue;
        }

        if (stat.size > maxFileBytes) {
          _retryStates.remove(file.path);
          await _moveToFolder(
            file,
            folderName: 'failed',
            sidecarSuffix: '.error.json',
            sidecarBody: jsonEncode({
              'file': name,
              'error': 'File exceeds 2 MiB upload limit (${stat.size} bytes).',
              'failedAt': _clock().toUtc().toIso8601String(),
            }),
          );
          failed += 1;
          log('Rejected oversized file $name (${stat.size} bytes); moved to failed/.');
          continue;
        }

        final rawText = await file.readAsString();
        final requestBody = _buildRequestPayload(name, rawText);
        if (requestBody == null) {
          _retryStates.remove(file.path);
          await _moveToFolder(
            file,
            folderName: 'failed',
            sidecarSuffix: '.error.json',
            sidecarBody: jsonEncode({
              'file': name,
              'error': 'Invalid or unsupported file payload.',
              'failedAt': _clock().toUtc().toIso8601String(),
            }),
          );
          failed += 1;
          continue;
        }

        final response = await _postJson(
          requestBody,
          idempotencySeed: '$name:$rawText',
        );
        if (response.statusCode >= 200 && response.statusCode < 300) {
          _retryStates.remove(file.path);
          await _moveToFolder(
            file,
            folderName: 'processed',
            sidecarSuffix: '.receipt.json',
            sidecarBody: response.body.trim().isEmpty
                ? jsonEncode({'status': response.statusCode})
                : response.body,
          );
          processed += 1;
          log('Synced $name -> HTTP ${response.statusCode}');
        } else if (response.statusCode == 408 ||
            response.statusCode == 429 ||
            response.statusCode >= 500) {
          final movedToFailed = await _handleTransientFailure(
            file: file,
            name: name,
            statusCode: response.statusCode,
            responseBody: response.body,
            errorMessage: 'Transient HTTP ${response.statusCode}',
          );
          if (movedToFailed) {
            failed += 1;
          } else {
            retriedLater += 1;
          }
        } else {
          _retryStates.remove(file.path);
          await _moveToFolder(
            file,
            folderName: 'failed',
            sidecarSuffix: '.error.json',
            sidecarBody: jsonEncode({
              'file': name,
              'statusCode': response.statusCode,
              'response': _tryDecodeJson(response.body) ?? response.body,
              'failedAt': _clock().toUtc().toIso8601String(),
            }),
          );
          failed += 1;
          log(
            'Rejected $name (HTTP ${response.statusCode}); moved to failed/.',
          );
        }
      } catch (e) {
        final movedToFailed = await _handleTransientFailure(
          file: file,
          name: name,
          statusCode: null,
          responseBody: null,
          errorMessage: e.toString(),
        );
        if (movedToFailed) {
          failed += 1;
        } else {
          retriedLater += 1;
        }
      }
    }

    return SyncProcessSummary(
      processed: processed,
      retriedLater: retriedLater,
      failed: failed,
      skipped: skipped,
    );
  }
*/
  // Gene - Dec, 30, 2026: support chunked streaming, .eis_sync_ledger.jsonl crash recovery, and heartbeat reporting
  Future<List<File>> _listEligibleInboxFiles() async {
    if (!await config.inboxDir.exists()) {
      return const [];
    }
    final files = <File>[];
    await for (final entity in config.inboxDir.list(followLinks: false)) {
      if (entity is File) {
        final name = _basename(entity.path);
        if (isEligibleFilename(name)) {
          files.add(entity);
        }
      }
    }
    files.sort((a, b) => _basename(a.path).compareTo(_basename(b.path)));
    return files;
  }

  Future<Map<String, Map<int, Map<String, dynamic>>>> _loadLedger() async {
    final ledger = <String, Map<int, Map<String, dynamic>>>{};
    final ledgerFile = config.ledgerFile;
    if (!await ledgerFile.exists()) {
      return ledger;
    }
    try {
      final raw = await ledgerFile.readAsString();
      for (final line in const LineSplitter().convert(raw)) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is! Map<String, dynamic>) continue;
          final fileSha = decoded['fileSha256'];
          final chunkIndex = decoded['chunkIndex'];
          final status = decoded['status'];
          if (fileSha is String &&
              fileSha.isNotEmpty &&
              chunkIndex is int &&
              status == 'ACK') {
            final chunks = ledger.putIfAbsent(
              fileSha,
              () => <int, Map<String, dynamic>>{},
            );
            chunks[chunkIndex] = decoded;
          }
        } catch (_) {
          // Ignore truncated or corrupt trailing ledger lines after a crash.
        }
      }
    } catch (e) {
      log('Warning: unable to read ledger (${ledgerFile.path}): $e');
    }
    return ledger;
  }

  Future<void> _appendLedgerEntry(Map<String, dynamic> entry) async {
    final ledgerFile = config.ledgerFile;
    if (!await ledgerFile.parent.exists()) {
      await ledgerFile.parent.create(recursive: true);
    }
    await ledgerFile.writeAsString(
      '${jsonEncode(entry)}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  Future<SyncProcessSummary> processOnce() async {
    if (!await config.inboxDir.exists()) {
      if (config.enableHeartbeat) {
        await sendHeartbeat(
          pendingFiles: 0,
          processedTotal: _processedTotal,
          failedTotal: _failedTotal,
        );
      }
      return const SyncProcessSummary();
    }

    final files = await _listEligibleInboxFiles();
    final activePaths = files.map((f) => f.path).toSet();
    _retryStates.removeWhere((path, _) => !activePaths.contains(path));

    final ledger = await _loadLedger();

    var processed = 0;
    var retriedLater = 0;
    var failed = 0;
    var skipped = 0;

    for (final file in files) {
      final name = _basename(file.path);
      final retryState = _retryStates[file.path];
      if (retryState != null && _clock().isBefore(retryState.nextAttemptAt)) {
        skipped += 1;
        continue;
      }

      try {
        final stat = await _checkFileSettled(file);
        if (stat == null) {
          skipped += 1;
          log('Skipping $name; file is still changing or unavailable.');
          continue;
        }

        if (stat.size > maxFileBytes) {
          _retryStates.remove(file.path);
          await _moveToFolder(
            file,
            folderName: 'failed',
            sidecarSuffix: '.error.json',
            sidecarBody: jsonEncode({
              'file': name,
              'error': 'File exceeds 2 MiB upload limit (${stat.size} bytes).',
              'failedAt': _clock().toUtc().toIso8601String(),
            }),
          );
          failed += 1;
          _failedTotal += 1;
          log('Rejected oversized file $name (${stat.size} bytes); moved to failed/.');
          continue;
        }

        final rawBytes = await file.readAsBytes();
        final fileSha256 = sha256.convert(rawBytes).toString();
        String rawText;
        try {
          rawText = utf8.decode(rawBytes);
        } on FormatException {
          _retryStates.remove(file.path);
          await _moveToFolder(
            file,
            folderName: 'failed',
            sidecarSuffix: '.error.json',
            sidecarBody: jsonEncode({
              'file': name,
              'error': 'File is not valid UTF-8 text.',
              'failedAt': _clock().toUtc().toIso8601String(),
            }),
          );
          failed += 1;
          _failedTotal += 1;
          continue;
        }

        final chunks = _buildRequestChunks(name, rawText);
        if (chunks == null || chunks.isEmpty) {
          _retryStates.remove(file.path);
          await _moveToFolder(
            file,
            folderName: 'failed',
            sidecarSuffix: '.error.json',
            sidecarBody: jsonEncode({
              'file': name,
              'error': 'Invalid or unsupported file payload.',
              'failedAt': _clock().toUtc().toIso8601String(),
            }),
          );
          failed += 1;
          _failedTotal += 1;
          continue;
        }

        final chunkCount = chunks.length;
        final ackedForFile =
            ledger.putIfAbsent(fileSha256, () => <int, Map<String, dynamic>>{});
        final completedChunks = <Map<String, dynamic>>[];
        String? singleChunkResponseBody;
        int? singleChunkStatusCode;
        var allChunksAcked = true;
        var transmittedCount = 0;

        for (var chunkIndex = 0; chunkIndex < chunkCount; chunkIndex++) {
          final existingAck = ackedForFile[chunkIndex];
          if (existingAck != null) {
            completedChunks.add(existingAck);
            continue;
          }

          final idempotencySeed = chunkCount == 1
              ? '$name:$rawText'
              : '$fileSha256:chunk:$chunkIndex:$chunkCount';
          final response = await _postJson(
            chunks[chunkIndex],
            idempotencySeed: idempotencySeed,
          );

          if (response.statusCode >= 200 && response.statusCode < 300) {
            transmittedCount += 1;
            singleChunkResponseBody = response.body;
            singleChunkStatusCode = response.statusCode;
            final entry = <String, dynamic>{
              'fileSha256': fileSha256,
              'fileName': name,
              'chunkIndex': chunkIndex,
              'chunkCount': chunkCount,
              'status': 'ACK',
              'httpStatus': response.statusCode,
              'ackAt': _clock().toUtc().toIso8601String(),
            };
            await _appendLedgerEntry(entry);
            ackedForFile[chunkIndex] = entry;
            completedChunks.add(entry);
          } else if (response.statusCode == 408 ||
              response.statusCode == 429 ||
              response.statusCode >= 500) {
            final movedToFailed = await _handleTransientFailure(
              file: file,
              name: name,
              statusCode: response.statusCode,
              responseBody: response.body,
              errorMessage: chunkCount > 1
                  ? 'Transient HTTP ${response.statusCode} on chunk $chunkIndex/$chunkCount'
                  : 'Transient HTTP ${response.statusCode}',
            );
            if (movedToFailed) {
              failed += 1;
              _failedTotal += 1;
            } else {
              retriedLater += 1;
            }
            allChunksAcked = false;
            break;
          } else {
            _retryStates.remove(file.path);
            await _moveToFolder(
              file,
              folderName: 'failed',
              sidecarSuffix: '.error.json',
              sidecarBody: jsonEncode({
                'file': name,
                'statusCode': response.statusCode,
                'response': _tryDecodeJson(response.body) ?? response.body,
                'failedAt': _clock().toUtc().toIso8601String(),
              }),
            );
            failed += 1;
            _failedTotal += 1;
            allChunksAcked = false;
            log(
              'Rejected $name (HTTP ${response.statusCode}); moved to failed/.',
            );
            break;
          }
        }

        if (allChunksAcked) {
          _retryStates.remove(file.path);
          final String ackBody;
          if (chunkCount == 1) {
            if (singleChunkResponseBody != null) {
              ackBody = singleChunkResponseBody.trim().isEmpty
                  ? jsonEncode({'status': singleChunkStatusCode ?? 200})
                  : singleChunkResponseBody;
            } else {
              ackBody = jsonEncode({
                'status': completedChunks.single['httpStatus'] ?? 200,
                'fileSha256': fileSha256,
                'recoveredFromLedger': true,
              });
            }
          } else {
            ackBody = jsonEncode({
              'chunkCount': chunkCount,
              'totalChunksAcked': completedChunks.length,
              'fileSha256': fileSha256,
              'chunks': completedChunks,
            });
          }

          await _moveToFolder(
            file,
            folderName: 'processed',
            sidecarSuffix: '.receipt.json',
            sidecarBody: ackBody,
            ackSidecarBody: ackBody,
          );
          processed += 1;
          _processedTotal += 1;
          if (transmittedCount == 0) {
            log('Recovered $name from ledger ($chunkCount/$chunkCount chunks); moved to processed/.');
          } else if (chunkCount == 1) {
            log('Synced $name -> HTTP ${singleChunkStatusCode ?? 200}');
          } else {
            log('Synced $name in $chunkCount chunks ($transmittedCount sent this cycle)');
          }
        }
      } catch (e) {
        final movedToFailed = await _handleTransientFailure(
          file: file,
          name: name,
          statusCode: null,
          responseBody: null,
          errorMessage: e.toString(),
        );
        if (movedToFailed) {
          failed += 1;
          _failedTotal += 1;
        } else {
          retriedLater += 1;
        }
      }
    }

    if (config.enableHeartbeat) {
      final remainingPending = (await _listEligibleInboxFiles()).length;
      await sendHeartbeat(
        pendingFiles: remainingPending,
        processedTotal: _processedTotal,
        failedTotal: _failedTotal,
      );
    }

    return SyncProcessSummary(
      processed: processed,
      retriedLater: retriedLater,
      failed: failed,
      skipped: skipped,
    );
  }

  Future<bool> _handleTransientFailure({
    required File file,
    required String name,
    required int? statusCode,
    required String? responseBody,
    required String errorMessage,
  }) async {
    final nextAttempt = (_retryStates[file.path]?.attempts ?? 0) + 1;
    if (nextAttempt >= config.maxRetries) {
      _retryStates.remove(file.path);
      await _moveToFolder(
        file,
        folderName: 'failed',
        sidecarSuffix: '.error.json',
        sidecarBody: jsonEncode({
          'file': name,
          'error':
              'Max retry attempts reached ($nextAttempt/${config.maxRetries}): $errorMessage',
          'attempts': nextAttempt,
          'maxRetries': config.maxRetries,
          'statusCode': statusCode,
          'responseBody': responseBody,
          if (responseBody != null)
            'response': _tryDecodeJson(responseBody) ?? responseBody,
          'failedAt': _clock().toUtc().toIso8601String(),
        }),
      );
      log(
        'Max retries ($nextAttempt/${config.maxRetries}) reached for $name ($errorMessage); moved to failed/.',
      );
      return true;
    }

    final shift = (nextAttempt - 1).clamp(0, 30);
    final rawMs = config.retryBaseDelay.inMilliseconds * (1 << shift);
    final maxMs = config.maxRetryDelay.inMilliseconds;
    final delay = Duration(milliseconds: rawMs > maxMs ? maxMs : rawMs);
    _retryStates[file.path] = _FileRetryState(
      attempts: nextAttempt,
      nextAttemptAt: _clock().add(delay),
    );
    log(
      'Transient failure for $name (attempt $nextAttempt/${config.maxRetries}: $errorMessage); next retry in ${delay.inMilliseconds}ms.',
    );
    return false;
  }

/*
  Map<String, dynamic>? _buildRequestPayload(String filename, String rawText) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.csv')) {
      return {
        'action': 'csv',
        'csv': rawText,
        if (config.taxpayerId != null) 'taxpayerId': config.taxpayerId,
      };
    }

    try {
      final decoded = jsonDecode(rawText);
      if (decoded is Map<String, dynamic>) {
        if (decoded['action'] != null) {
          return {
            ...decoded,
            if (decoded['taxpayerId'] == null && config.taxpayerId != null)
              'taxpayerId': config.taxpayerId,
          };
        }
        return {
          'action': config.connector,
          'payload': decoded,
          if (config.taxpayerId != null) 'taxpayerId': config.taxpayerId,
        };
      }
      if (decoded is List) {
        return {
          'action': config.connector,
          'payload': decoded,
          if (config.taxpayerId != null) 'taxpayerId': config.taxpayerId,
        };
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // Gene - Dec, 5, 2026: enforce HTTPS on remote endpoints and add Idempotency-Key + optional HMAC-SHA256 signature
  Future<({int statusCode, String body})> _postJson(
    Map<String, dynamic> payload, {
    required String idempotencySeed,
  }) async {
    if (!config.isUrlSafe) {
      throw StateError(
        'Refusing to transmit API keys over insecure HTTP (${config.supabaseUrl}). Use https:// or --allow-insecure-http for local testing.',
      );
    }
    final encodedBody = jsonEncode(payload);
    final bodyDigest = sha256.convert(utf8.encode(idempotencySeed)).toString();
    final req = await _httpClient.postUrl(config.connectorUri).timeout(
          const Duration(seconds: 30),
        );
    req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
    req.headers.set('X-EIS-API-Key', config.apiKey);
    req.headers.set('Idempotency-Key', 'agent-$bodyDigest');

    if (config.hmacSecret != null) {
      final ts = (DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000)
          .toString();
      final hmac = Hmac(sha256, utf8.encode(config.hmacSecret!));
      final sigHex = hmac.convert(utf8.encode('$ts.$encodedBody')).toString();
      req.headers.set('X-EIS-Timestamp', ts);
      req.headers.set('X-EIS-Signature', 'sha256=$sigHex');
    }

    req.write(encodedBody);
    final res = await req.close().timeout(const Duration(seconds: 30));
    final body = await res.transform(utf8.decoder).join();
    return (statusCode: res.statusCode, body: body);
  }

  Future<void> _moveToFolder(
    File source, {
    required String folderName,
    required String sidecarSuffix,
    required String sidecarBody,
  }) async {
    final name = _basename(source.path);
    final sep = Platform.pathSeparator;
    final targetDir = Directory('${config.inboxDir.path}$sep$folderName');
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    // Gene - Dec, 23, 2026: avoid overwriting earlier archived files and receipts with the same name
    var archiveName = name;
    var destPath = '${targetDir.path}$sep$archiveName';
    if (await File(destPath).exists()) {
      final stamp = DateTime.now()
          .toUtc()
          .toIso8601String()
          .replaceAll(RegExp(r'[-:]'), '')
          .split('.')
          .first;
      archiveName = '${stamp}Z_$name';
      destPath = '${targetDir.path}$sep$archiveName';
    }

    final sidecarFile = File('${targetDir.path}$sep$archiveName$sidecarSuffix');
    await sidecarFile.writeAsString(sidecarBody);

    try {
      await source.rename(destPath);
    } catch (_) {
      await source.copy(destPath);
      await source.delete();
    }
  }
*/
  // Gene - Dec, 30, 2026: split oversized CSV and JSON batches into chunked payloads and add middleware heartbeat
  static List<String> _splitCsvRecords(String rawText) {
    final records = <String>[];
    var inQuotes = false;
    var start = 0;
    var i = 0;
    while (i < rawText.length) {
      final ch = rawText[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < rawText.length && rawText[i + 1] == '"') {
          i += 2;
          continue;
        }
        inQuotes = !inQuotes;
      } else if (!inQuotes && (ch == '\n' || ch == '\r')) {
        final record = rawText.substring(start, i);
        if (record.trim().isNotEmpty) {
          records.add(record);
        }
        if (ch == '\r' && i + 1 < rawText.length && rawText[i + 1] == '\n') {
          i += 2;
        } else {
          i += 1;
        }
        start = i;
        continue;
      }
      i += 1;
    }
    if (start < rawText.length) {
      final tail = rawText.substring(start);
      if (tail.trim().isNotEmpty) {
        records.add(tail);
      }
    }
    return records;
  }

  List<Map<String, dynamic>>? _buildRequestChunks(
    String filename,
    String rawText,
  ) {
    final lower = filename.toLowerCase();
    final batchSize = config.batchSize;

    if (lower.endsWith('.csv')) {
      final records = _splitCsvRecords(rawText);
      if (records.length <= 1 || (records.length - 1) <= batchSize) {
        return [
          {
            'action': 'csv',
            'csv': rawText,
            if (config.taxpayerId != null) 'taxpayerId': config.taxpayerId,
          },
        ];
      }

      final header = records.first;
      final dataRows = records.sublist(1);
      final chunks = <Map<String, dynamic>>[];
      for (var offset = 0; offset < dataRows.length; offset += batchSize) {
        final end = (offset + batchSize < dataRows.length)
            ? offset + batchSize
            : dataRows.length;
        final slice = dataRows.sublist(offset, end);
        chunks.add({
          'action': 'csv',
          'csv': '$header\n${slice.join('\n')}',
          if (config.taxpayerId != null) 'taxpayerId': config.taxpayerId,
        });
      }
      return chunks;
    }

    try {
      final decoded = jsonDecode(rawText);
      if (decoded is List) {
        if (decoded.length <= batchSize) {
          return [
            {
              'action': config.connector,
              'payload': decoded,
              if (config.taxpayerId != null) 'taxpayerId': config.taxpayerId,
            },
          ];
        }
        final chunks = <Map<String, dynamic>>[];
        for (var offset = 0; offset < decoded.length; offset += batchSize) {
          final end = (offset + batchSize < decoded.length)
              ? offset + batchSize
              : decoded.length;
          chunks.add({
            'action': config.connector,
            'payload': decoded.sublist(offset, end),
            if (config.taxpayerId != null) 'taxpayerId': config.taxpayerId,
          });
        }
        return chunks;
      }

      if (decoded is Map<String, dynamic>) {
        String? batchKey;
        for (final candidate in const ['invoices', 'records', 'items']) {
          final val = decoded[candidate];
          if (val is List && val.length > batchSize) {
            batchKey = candidate;
            break;
          }
        }
        if (batchKey == null &&
            decoded['action'] != null &&
            decoded['payload'] is List &&
            (decoded['payload'] as List).length > batchSize) {
          batchKey = 'payload';
        }

        if (batchKey != null) {
          final items = decoded[batchKey] as List;
          final chunks = <Map<String, dynamic>>[];
          for (var offset = 0; offset < items.length; offset += batchSize) {
            final end = (offset + batchSize < items.length)
                ? offset + batchSize
                : items.length;
            final chunkEnvelope = <String, dynamic>{
              ...decoded,
              batchKey: items.sublist(offset, end),
            };
            if (decoded['action'] != null) {
              chunks.add({
                ...chunkEnvelope,
                if (decoded['taxpayerId'] == null && config.taxpayerId != null)
                  'taxpayerId': config.taxpayerId,
              });
            } else {
              chunks.add({
                'action': config.connector,
                'payload': chunkEnvelope,
                if (config.taxpayerId != null) 'taxpayerId': config.taxpayerId,
              });
            }
          }
          return chunks;
        }

        if (decoded['action'] != null) {
          return [
            {
              ...decoded,
              if (decoded['taxpayerId'] == null && config.taxpayerId != null)
                'taxpayerId': config.taxpayerId,
            },
          ];
        }
        return [
          {
            'action': config.connector,
            'payload': decoded,
            if (config.taxpayerId != null) 'taxpayerId': config.taxpayerId,
          },
        ];
      }

      return null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> sendHeartbeat({
    required int pendingFiles,
    int processedTotal = 0,
    int failedTotal = 0,
  }) async {
    if (!config.isUrlSafe) {
      log('Skipping heartbeat: insecure URL rejected.');
      return false;
    }
    try {
      final payload = <String, dynamic>{
        'action': 'record_agent_heartbeat',
        'connector': config.connector,
        'taxpayerId': config.taxpayerId,
        'pendingFiles': pendingFiles,
        'processedCount': processedTotal,
        'failedCount': failedTotal,
        'agentVersion': '2.1.0',
        'timestamp': _clock().toUtc().toIso8601String(),
      };
      final response = await _sendSignedPost(
        config.middlewareUri,
        payload,
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return true;
      }
      log('Heartbeat returned HTTP ${response.statusCode}.');
      return false;
    } catch (e) {
      log('Heartbeat warning: $e');
      return false;
    }
  }

  Future<({int statusCode, String body})> _postJson(
    Map<String, dynamic> payload, {
    required String idempotencySeed,
  }) {
    return _sendSignedPost(
      config.connectorUri,
      payload,
      idempotencySeed: idempotencySeed,
    );
  }

  Future<({int statusCode, String body})> _sendSignedPost(
    Uri targetUri,
    Map<String, dynamic> payload, {
    String? idempotencySeed,
  }) async {
    if (!config.isUrlSafe) {
      throw StateError(
        'Refusing to transmit API keys over insecure HTTP (${config.supabaseUrl}). Use https:// or --allow-insecure-http for local testing.',
      );
    }
    final encodedBody = jsonEncode(payload);
    final req = await _httpClient.postUrl(targetUri).timeout(
          const Duration(seconds: 30),
        );
    req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
    req.headers.set('X-EIS-API-Key', config.apiKey);
    if (idempotencySeed != null) {
      final bodyDigest = sha256.convert(utf8.encode(idempotencySeed)).toString();
      req.headers.set('Idempotency-Key', 'agent-$bodyDigest');
    }

    if (config.hmacSecret != null) {
      final ts = (DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000)
          .toString();
      final hmac = Hmac(sha256, utf8.encode(config.hmacSecret!));
      final sigHex = hmac.convert(utf8.encode('$ts.$encodedBody')).toString();
      req.headers.set('X-EIS-Timestamp', ts);
      req.headers.set('X-EIS-Signature', 'sha256=$sigHex');
    }

    req.write(encodedBody);
    final res = await req.close().timeout(const Duration(seconds: 30));
    final body = await res.transform(utf8.decoder).join();
    return (statusCode: res.statusCode, body: body);
  }

  Future<void> _moveToFolder(
    File source, {
    required String folderName,
    required String sidecarSuffix,
    required String sidecarBody,
    String? ackSidecarBody,
  }) async {
    final name = _basename(source.path);
    final sep = Platform.pathSeparator;
    final targetDir = Directory('${config.inboxDir.path}$sep$folderName');
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    // Gene - Dec, 23, 2026: avoid overwriting earlier archived files and receipts with the same name
    var archiveName = name;
    var destPath = '${targetDir.path}$sep$archiveName';
    if (await File(destPath).exists()) {
      final stamp = DateTime.now()
          .toUtc()
          .toIso8601String()
          .replaceAll(RegExp(r'[-:]'), '')
          .split('.')
          .first;
      archiveName = '${stamp}Z_$name';
      destPath = '${targetDir.path}$sep$archiveName';
    }

    final sidecarFile = File('${targetDir.path}$sep$archiveName$sidecarSuffix');
    await sidecarFile.writeAsString(sidecarBody);

    if (ackSidecarBody != null) {
      final ackDir = Directory('${config.inboxDir.path}${sep}ack');
      if (!await ackDir.exists()) {
        await ackDir.create(recursive: true);
      }
      final ackFile = File('${ackDir.path}$sep$archiveName.ack.json');
      await ackFile.writeAsString(ackSidecarBody);
    }

    try {
      await source.rename(destPath);
    } catch (_) {
      await source.copy(destPath);
      await source.delete();
    }
  }

  static dynamic _tryDecodeJson(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  static String _basename(String fullPath) {
    final parts = fullPath.split(RegExp(r'[/\\]+'));
    return parts.isEmpty ? fullPath : parts.last;
  }
}
