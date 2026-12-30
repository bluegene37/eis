// Gene - Dec, 4, 2026: browser Blob download helper using package:web (Wasm-safe)
// Gene - Dec, 30, 2026: add binary Blob export helper for PDF downloads

import 'dart:async' show Timer;
import 'dart:js_interop';
import 'dart:typed_data';
import 'package:web/web.dart' as web;

String _sanitizeExportFilename(String filename) => filename
    .replaceAll(RegExp(r'[/\\:*?"<>|]+'), '_')
    .replaceAll('..', '_');

void _triggerBlobDownload(
  String safeName,
  JSArray<web.BlobPart> parts,
  String mimeType,
) {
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
}

Future<String?> downloadTextFile({
  required String filename,
  required String content,
  String mimeType = 'text/plain',
}) async {
  // final safeName = filename
  //     .replaceAll(RegExp(r'[/\\:*?"<>|]+'), '_')
  //     .replaceAll('..', '_');
  // final parts = <web.BlobPart>[content.toJS].toJS;
  // final blob = web.Blob(parts, web.BlobPropertyBag(type: mimeType));
  // final url = web.URL.createObjectURL(blob);
  // final anchor = web.document.createElement('a') as web.HTMLAnchorElement
  //   ..href = url
  //   ..download = safeName
  //   ..style.display = 'none';
  // web.document.body?.appendChild(anchor);
  // anchor.click();
  // anchor.remove();
  // // Gene - Dec, 23, 2026: delay object URL revoke so Safari and Firefox finish reading the blob
  // Timer(const Duration(seconds: 1), () => web.URL.revokeObjectURL(url));
  final safeName = _sanitizeExportFilename(filename);
  final parts = <web.BlobPart>[content.toJS].toJS;
  _triggerBlobDownload(safeName, parts, mimeType);
  return 'Downloaded $safeName';
}

Future<String?> downloadBinaryFile({
  required String filename,
  required Uint8List bytes,
  String mimeType = 'application/pdf',
}) async {
  final safeName = _sanitizeExportFilename(filename);
  final parts = <web.BlobPart>[bytes.toJS].toJS;
  _triggerBlobDownload(safeName, parts, mimeType);
  return 'Downloaded $safeName';
}
