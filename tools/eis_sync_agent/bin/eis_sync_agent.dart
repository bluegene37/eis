// Gene - Dec, 4, 2026: CLI entrypoint for local desktop ERP/POS sync watcher

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:eis_sync_agent/sync_agent.dart';

/*
void _printUsage() {
  stdout.writeln('''
EIS Desktop Accounting & POS Sync Agent

Watches an export inbox folder for .csv and .json invoices and pushes them
to your Cloud EIS Supabase Edge Function over HTTPS using X-EIS-API-Key.

Options (or set via environment variables):
  --url <supabase-url>        Env: EIS_SUPABASE_URL
  --api-key <key>             Env: EIS_API_KEY
  --inbox <folder-path>       Env: EIS_INBOX_DIR
  --connector <name>          Env: EIS_CONNECTOR (sap_b1, qne, zoho_books, generic_pos, csv, ...)
  --taxpayer-id <uuid>        Env: EIS_TAXPAYER_ID (optional)
  --hmac-secret <secret>      Env: EIS_HMAC_SECRET (optional X-EIS-Signature signing)
  --allow-insecure-http       Env: EIS_ALLOW_INSECURE_HTTP=true (dev only)
  --interval <seconds>        Env: EIS_POLL_SECONDS (default: 5)
  --log-file <path>           Env: EIS_LOG_FILE (optional persistent log file)
  --once                      Process inbox once and exit
  --help, -h                  Show this help
''');
}
*/
/*
// Gene - Dec, 25, 2026: document --max-retries, --settle-ms, and --check in CLI help
void _printUsage() {
  stdout.writeln('''
EIS Desktop Accounting & POS Sync Agent

Watches an export inbox folder for .csv and .json invoices and pushes them
to your Cloud EIS Supabase Edge Function over HTTPS using X-EIS-API-Key.

Options (or set via environment variables):
  --url <supabase-url>        Env: EIS_SUPABASE_URL
  --api-key <key>             Env: EIS_API_KEY
  --inbox <folder-path>       Env: EIS_INBOX_DIR
  --connector <name>          Env: EIS_CONNECTOR (sap_b1, qne, zoho_books, generic_pos, csv, ...)
  --taxpayer-id <uuid>        Env: EIS_TAXPAYER_ID (optional)
  --hmac-secret <secret>      Env: EIS_HMAC_SECRET (optional X-EIS-Signature signing)
  --allow-insecure-http       Env: EIS_ALLOW_INSECURE_HTTP=true (dev only)
  --interval <seconds>        Env: EIS_POLL_SECONDS (default: 5, min: 1)
  --max-retries <count>       Env: EIS_MAX_RETRIES (default: 5, min: 1)
  --settle-ms <ms>            Env: EIS_SETTLE_MS (default: 300, min: 0)
  --log-file <path>           Env: EIS_LOG_FILE (optional persistent log file)
  --check                     Verify config, HTTPS rules, and directory writability, then exit
  --once                      Process inbox once and exit
  --help, -h                  Show this help
''');
}
*/
// Gene - Dec, 30, 2026: add --batch-size and --heartbeat options to CLI usage output
void _printUsage() {
  stdout.writeln('''
EIS Desktop Accounting & POS Sync Agent

Watches an export inbox folder for .csv and .json invoices and pushes them
to your Cloud EIS Supabase Edge Function over HTTPS using X-EIS-API-Key.

Options (or set via environment variables):
  --url <supabase-url>        Env: EIS_SUPABASE_URL
  --api-key <key>             Env: EIS_API_KEY
  --inbox <folder-path>       Env: EIS_INBOX_DIR
  --connector <name>          Env: EIS_CONNECTOR (sap_b1, qne, zoho_books, generic_pos, csv, ...)
  --taxpayer-id <uuid>        Env: EIS_TAXPAYER_ID (optional)
  --hmac-secret <secret>      Env: EIS_HMAC_SECRET (optional X-EIS-Signature signing)
  --allow-insecure-http       Env: EIS_ALLOW_INSECURE_HTTP=true (dev only)
  --interval <seconds>        Env: EIS_POLL_SECONDS (default: 5, min: 1)
  --max-retries <count>       Env: EIS_MAX_RETRIES (default: 5, min: 1)
  --batch-size <count>        Env: EIS_BATCH_SIZE (default: 200, min: 1)
  --settle-ms <ms>            Env: EIS_SETTLE_MS (default: 300, min: 0)
  --heartbeat                 Env: EIS_ENABLE_HEARTBEAT=true (send poll heartbeats to eis-middleware)
  --log-file <path>           Env: EIS_LOG_FILE (optional persistent log file)
  --check                     Verify config, HTTPS rules, and directory writability, then exit
  --once                      Process inbox once and exit
  --help, -h                  Show this help
''');
}

Future<void> main(List<String> args) async {
  if (args.contains('--help') || args.contains('-h')) {
    _printUsage();
    return;
  }

/*
  final runOnce = args.contains('--once');
  final config = SyncAgentConfig.parseArgs(args);

  if (config.supabaseUrl.isEmpty ||
      config.apiKey.isEmpty ||
      config.inboxDir.path.trim().isEmpty) {
    stderr.writeln(
      'Missing required settings: --url (EIS_SUPABASE_URL), --api-key (EIS_API_KEY), and --inbox (EIS_INBOX_DIR).',
    );
    _printUsage();
    exitCode = 64;
    return;
  }

  if (!config.isUrlSafe) {
    stderr.writeln(
      'Insecure URL rejected: ${config.supabaseUrl}. Use https:// for production or pass --allow-insecure-http locally.',
    );
    exitCode = 64;
    return;
  }

  if (!await config.inboxDir.exists()) {
    await config.inboxDir.create(recursive: true);
  }

  final processor = SyncAgentProcessor(config: config);
*/
  // Gene - Dec, 25, 2026: enforce strict CLI flag validation and support --check preflight mode
  final runOnce = args.contains('--once');
  final runCheck = args.contains('--check');

  late final SyncAgentConfig config;
  try {
    config = SyncAgentConfig.parseArgs(args);
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    exitCode = 2;
    return;
  }

  if (config.supabaseUrl.isEmpty ||
      config.apiKey.isEmpty ||
      config.inboxDir.path.trim().isEmpty) {
    stderr.writeln(
      'Missing required settings: --url (EIS_SUPABASE_URL), --api-key (EIS_API_KEY), and --inbox (EIS_INBOX_DIR).',
    );
    _printUsage();
    exitCode = 64;
    return;
  }

  if (!config.isUrlSafe) {
    stderr.writeln(
      'Insecure URL rejected: ${config.supabaseUrl}. Use https:// for production or pass --allow-insecure-http locally.',
    );
    exitCode = 64;
    return;
  }

  final processor = SyncAgentProcessor(config: config);
  if (runCheck) {
    try {
      final result = await processor.runPreflightCheck();
      stdout.writeln(const JsonEncoder.withIndent('  ').convert(result.toJson()));
      if (!result.ok) {
        for (final err in result.errors) {
          stderr.writeln(err);
        }
        exitCode = 1;
      }
    } finally {
      processor.close();
    }
    return;
  }

  if (!await config.inboxDir.exists()) {
    await config.inboxDir.create(recursive: true);
  }
  stdout.writeln(
    'EIS Sync Agent watching ${config.inboxDir.path} -> ${config.connectorUri} (connector=${config.connector})',
  );

  if (runOnce) {
    try {
      await processor.processOnce();
    } finally {
      processor.close();
    }
    return;
  }

  var stopping = false;
  late final StreamSubscription<ProcessSignal> sigIntSub;
  StreamSubscription<ProcessSignal>? sigTermSub;
  sigIntSub = ProcessSignal.sigint.watch().listen((_) {
    stopping = true;
    stdout.writeln('Stopping EIS Sync Agent...');
  });
  // Gene - Dec, 23, 2026: handle SIGTERM cleanly on Linux/macOS containers and services
  if (!Platform.isWindows) {
    sigTermSub = ProcessSignal.sigterm.watch().listen((_) {
      stopping = true;
      stdout.writeln('Stopping EIS Sync Agent (SIGTERM)...');
    });
  }

  try {
    while (!stopping) {
      await processor.processOnce();
      if (stopping) break;
      await Future<void>.delayed(Duration(seconds: config.pollSeconds));
    }
  } finally {
    await sigIntSub.cancel();
    await sigTermSub?.cancel();
    processor.close();
  }
}
