// Gene - Dec, 4, 2026: desktop ERP/POS inbox watcher and HTTPS pusher for Cloud EIS
// Gene - Dec, 5, 2026: enforce HTTPS for remote endpoints, deterministic Idempotency-Key, and optional HMAC-SHA256 signing

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';

class SyncAgentConfig {
  final String supabaseUrl;
  final String apiKey;
  final Directory inboxDir;
  final String connector;
  final String? taxpayerId;
  final String? hmacSecret;
  final bool allowInsecureHttp;
  final int pollSeconds;

  SyncAgentConfig({
    required String supabaseUrl,
    required String apiKey,
    required this.inboxDir,
    String connector = 'generic_pos',
    String? taxpayerId,
    String? hmacSecret,
    this.allowInsecureHttp = false,
    this.pollSeconds = 5,
  })  : supabaseUrl = supabaseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        apiKey = apiKey.trim(),
        connector = connector.trim().isEmpty ? 'generic_pos' : connector.trim(),
        taxpayerId = (taxpayerId != null && taxpayerId.trim().isNotEmpty)
            ? taxpayerId.trim()
            : null,
        hmacSecret = (hmacSecret != null && hmacSecret.trim().isNotEmpty)
            ? hmacSecret.trim()
            : null;

  Uri get connectorUri => Uri.parse('$supabaseUrl/functions/v1/eis-connectors');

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
    );
  }
}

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

class SyncAgentProcessor {
  final SyncAgentConfig config;
  final HttpClient _httpClient;
  final void Function(String message) log;

  SyncAgentProcessor({
    required this.config,
    HttpClient? httpClient,
    void Function(String message)? log,
  })  : _httpClient = httpClient ??
            (HttpClient()..connectionTimeout = const Duration(seconds: 20)),
        log = log ?? stdout.writeln;

  void close({bool force = false}) {
    _httpClient.close(force: force);
  }

  // Gene - Dec, 23, 2026: cap inbox file size to 2 MiB to match Edge Function bounded parser
  static const int maxFileBytes = 2 * 1024 * 1024;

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
