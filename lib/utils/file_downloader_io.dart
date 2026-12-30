// Gene - Dec, 4, 2026: native desktop/mobile export saver under Documents/eis_exports
// Gene - Dec, 30, 2026: add binary export writer for native PDF downloads

import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';

String _sanitizeExportFilename(String filename) => filename
    .replaceAll(RegExp(r'[/\\:*?"<>|]+'), '_')
    .replaceAll('..', '_');

Future<File> _resolveExportFile(String filename) async {
  final safeName = _sanitizeExportFilename(filename);
  final docsDir = await getApplicationDocumentsDirectory();
  final exportDir = Directory(
    '${docsDir.path}${Platform.pathSeparator}eis_exports',
  );
  if (!await exportDir.exists()) {
    await exportDir.create(recursive: true);
  }
  return File('${exportDir.path}${Platform.pathSeparator}$safeName');
}

Future<String?> downloadTextFile({
  required String filename,
  required String content,
  String mimeType = 'text/plain',
}) async {
  // final safeName = filename.replaceAll(RegExp(r'[/\\]+'), '_');
  // Gene - Dec, 23, 2026: strip Windows-illegal chars and dot-dot sequences from exported filenames
  // final safeName = filename
  //     .replaceAll(RegExp(r'[/\\:*?"<>|]+'), '_')
  //     .replaceAll('..', '_');
  // final docsDir = await getApplicationDocumentsDirectory();
  // final exportDir = Directory(
  //   '${docsDir.path}${Platform.pathSeparator}eis_exports',
  // );
  // if (!await exportDir.exists()) {
  //   await exportDir.create(recursive: true);
  // }
  // final outFile = File(
  //   '${exportDir.path}${Platform.pathSeparator}$safeName',
  // );
  final outFile = await _resolveExportFile(filename);
  await outFile.writeAsString(content);
  return 'Saved to ${outFile.path}';
}

Future<String?> downloadBinaryFile({
  required String filename,
  required Uint8List bytes,
  String mimeType = 'application/pdf',
}) async {
  final outFile = await _resolveExportFile(filename);
  await outFile.writeAsBytes(bytes, flush: true);
  return 'Saved to ${outFile.path}';
}
