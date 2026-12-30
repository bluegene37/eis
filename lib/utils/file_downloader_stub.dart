// Gene - Dec, 4, 2026: fallback stub when neither dart:io nor JS interop is active
// Gene - Dec, 30, 2026: add binary PDF/file download stub alongside text download
import 'dart:typed_data';

Future<String?> downloadTextFile({
  required String filename,
  required String content,
  String mimeType = 'text/plain',
}) async =>
    null;

Future<String?> downloadBinaryFile({
  required String filename,
  required Uint8List bytes,
  String mimeType = 'application/pdf',
}) async =>
    'Stub binary download: $filename (${bytes.length} bytes)';
