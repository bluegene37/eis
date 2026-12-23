// Gene - Dec, 4, 2026: browser Blob download helper using package:web (Wasm-safe)

import 'dart:async' show Timer;
import 'dart:js_interop';
import 'package:web/web.dart' as web;

Future<String?> downloadTextFile({
  required String filename,
  required String content,
  String mimeType = 'text/plain',
}) async {
  final safeName = filename
      .replaceAll(RegExp(r'[/\\:*?"<>|]+'), '_')
      .replaceAll('..', '_');
  final parts = <web.BlobPart>[content.toJS].toJS;
  final blob = web.Blob(parts, web.BlobPropertyBag(type: mimeType));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = safeName
    ..style.display = 'none';
  web.document.body?.appendChild(anchor);
  anchor.click();
  anchor.remove();
  // Gene - Dec, 23, 2026: delay object URL revoke so Safari and Firefox finish reading the blob
  Timer(const Duration(seconds: 1), () => web.URL.revokeObjectURL(url));
  return 'Downloaded $safeName';
}
