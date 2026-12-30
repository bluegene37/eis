// Gene - Dec, 30, 2026: Wasm-safe localStorage persistence using two-slot chunked KV protocol.

import 'package:web/web.dart' as web;
import 'eis_store_persistence.dart';

String _sanitizeNamespace(String path) {
  final trimmed = path.trim().replaceFirst(RegExp(r'^web://'), '');
  final clean = trimmed.replaceAll(RegExp(r'[^a-zA-Z0-9_.-]+'), '_');
  return clean.isEmpty ? 'eis_store_v2' : clean;
}

EisStorePersistence? createFilePersistence(String? path) {
  if (path == null || path.isEmpty) return null;
  return TwoSlotChunkedKvPersistence(
    namespace: _sanitizeNamespace(path),
    getItem: (key) => web.window.localStorage.getItem(key),
    setItem: (key, value) => web.window.localStorage.setItem(key, value),
    removeItem: (key) => web.window.localStorage.removeItem(key),
  );
}

Future<String?> resolveDefaultStorePath() async => 'web://eis_store_v2';
