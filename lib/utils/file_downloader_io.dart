// Gene - Dec, 4, 2026: native desktop/mobile export saver under Documents/eis_exports

import 'dart:io';
import 'package:path_provider/path_provider.dart';

Future<String?> downloadTextFile({
  required String filename,
  required String content,
  String mimeType = 'text/plain',
}) async {
  final safeName = filename.replaceAll(RegExp(r'[/\\]+'), '_');
  final docsDir = await getApplicationDocumentsDirectory();
  final exportDir = Directory(
    '${docsDir.path}${Platform.pathSeparator}eis_exports',
  );
  if (!await exportDir.exists()) {
    await exportDir.create(recursive: true);
  }
  final outFile = File(
    '${exportDir.path}${Platform.pathSeparator}$safeName',
  );
  await outFile.writeAsString(content);
  return 'Saved to ${outFile.path}';
}
