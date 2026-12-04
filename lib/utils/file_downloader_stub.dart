// Gene - Dec, 4, 2026: fallback stub when neither dart:io nor JS interop is active

Future<String?> downloadTextFile({
  required String filename,
  required String content,
  String mimeType = 'text/plain',
}) async =>
    null;
