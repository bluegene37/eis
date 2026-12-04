// Gene - Dec, 4, 2026: browser Blob download helper using package:web (Wasm-safe)

import 'dart:js_interop';
import 'package:web/web.dart' as web;

Future<String?> downloadTextFile({
  required String filename,
  required String content,
  String mimeType = 'text/plain',
}) async {
  final safeName = filename.replaceAll(RegExp(r'[/\\]+'), '_');
  final parts = <web.BlobPart>[content.toJS].toJS;
  final blob = web.Blob(parts, web.BlobPropertyBag(type: mimeType));
  final url = web.URL.createObjectURL(blob);
  try {
    final anchor = web.document.createElement('a') as web.HTMLAnchorElement
      ..href = url
      ..download = safeName
      ..style.display = 'none';
    web.document.body?.appendChild(anchor);
    anchor.click();
    anchor.remove();
  } finally {
    web.URL.revokeObjectURL(url);
  }
  return 'Downloaded $safeName';
}
