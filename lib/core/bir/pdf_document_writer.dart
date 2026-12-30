// Gene - Dec, 30, 2026: pure-Dart ISO 32000-1 / PDF 1.4 vector generator with WinAnsi escaping, QR matrix rendering, and auto pagination
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'qr_matrix_encoder.dart';

class PdfDocumentWriter {
  final double pageWidth;
  final double pageHeight;
  final double margin;
  final String title;
  final String author;
  final String? footerDigest;

  final List<StringBuffer> _pages = <StringBuffer>[];
  double cursorY;

  PdfDocumentWriter({
    this.pageWidth = 595.28,
    this.pageHeight = 841.89,
    this.margin = 36.0,
    this.title = 'BIR EIS Compliance Document',
    this.author = 'EIS BIR v2.01 Engine',
    this.footerDigest,
  }) : cursorY = margin {
    _pages.add(StringBuffer());
  }

  factory PdfDocumentWriter.a4Portrait({
    double margin = 36.0,
    String title = 'BIR EIS Compliance Document',
    String? footerDigest,
  }) =>
      PdfDocumentWriter(
        pageWidth: 595.28,
        pageHeight: 841.89,
        margin: margin,
        title: title,
        footerDigest: footerDigest,
      );

  factory PdfDocumentWriter.a4Landscape({
    double margin = 36.0,
    String title = 'BIR EIS Compliance Document',
    String? footerDigest,
  }) =>
      PdfDocumentWriter(
        pageWidth: 841.89,
        pageHeight: 595.28,
        margin: margin,
        title: title,
        footerDigest: footerDigest,
      );

  factory PdfDocumentWriter.thermal80mm({
    double pageHeight = 640.0,
    double margin = 10.0,
    String title = 'POS Thermal Receipt',
    String? footerDigest,
  }) =>
      PdfDocumentWriter(
        pageWidth: 226.77,
        pageHeight: pageHeight,
        margin: margin,
        title: title,
        footerDigest: footerDigest,
      );

  double get contentWidth => pageWidth - (margin * 2);
  double get bottomLimit => pageHeight - margin - 24.0;
  int get pageCount => _pages.length;

  StringBuffer get _currentStream => _pages.last;

  static String _normalizeWinAnsi(String input) {
    final normalized = input
        .replaceAll('\r\n', ' ')
        .replaceAll('\n', ' ')
        .replaceAll('\r', ' ')
        .replaceAll('\t', ' ')
        .replaceAll('\u20B1', 'PHP ')
        .replaceAll('\u2014', '-')
        .replaceAll('\u2013', '-')
        .replaceAll('\u2018', "'")
        .replaceAll('\u2019', "'")
        .replaceAll('\u201C', '"')
        .replaceAll('\u201D', '"')
        .replaceAll('\u2022', '*')
        .replaceAll('\u00A0', ' ')
        .replaceAll('\u2026', '...');

    final out = StringBuffer();
    for (final rune in normalized.runes) {
      if ((rune >= 32 && rune <= 126) || (rune >= 160 && rune <= 255)) {
        out.writeCharCode(rune);
      } else if (rune < 32 || rune == 127) {
        out.write(' ');
      } else {
        out.write('?');
      }
    }
    return out.toString();
  }

  static String sanitizePdfText(String input) {
    return _normalizeWinAnsi(input)
        .replaceAll(r'\', r'\\')
        .replaceAll('(', r'\(')
        .replaceAll(')', r'\)');
  }

  static double estimateTextWidth(
    String text, {
    required double fontSize,
    bool monospace = false,
    bool bold = false,
  }) {
    final clean = _normalizeWinAnsi(text);
    if (monospace) {
      return clean.length * 0.60 * fontSize;
    }
    var units = 0.0;
    for (var i = 0; i < clean.length; i++) {
      final ch = clean[i];
      if (ch == ' ' ||
          ch == 'i' ||
          ch == 'l' ||
          ch == 'I' ||
          ch == '.' ||
          ch == ',' ||
          ch == ':' ||
          ch == ';' ||
          ch == '!' ||
          ch == "'") {
        units += 0.27;
      } else if (ch == 'f' ||
          ch == 'j' ||
          ch == 'r' ||
          ch == 't' ||
          ch == '(' ||
          ch == ')' ||
          ch == '[' ||
          ch == ']' ||
          ch == '-' ||
          ch == '/') {
        units += 0.34;
      } else if (ch == 'm' || ch == 'w' || ch == 'M' || ch == 'W') {
        units += 0.84;
      } else if (ch == 'G' ||
          ch == 'O' ||
          ch == 'Q' ||
          ch == 'C' ||
          ch == 'D' ||
          ch == 'H' ||
          ch == 'N' ||
          ch == 'R' ||
          ch == 'U') {
        units += 0.72;
      } else if (ch.codeUnitAt(0) >= 65 && ch.codeUnitAt(0) <= 90) {
        units += 0.66;
      } else {
        units += 0.54;
      }
    }
    return units * fontSize * (bold ? 1.05 : 1.0);
  }

  String _n(double value) => value.toStringAsFixed(2);

  String _rgb(List<double> rgb) {
    final r = rgb.isNotEmpty ? rgb[0].clamp(0.0, 1.0) : 0.0;
    final g = rgb.length > 1 ? rgb[1].clamp(0.0, 1.0) : 0.0;
    final b = rgb.length > 2 ? rgb[2].clamp(0.0, 1.0) : 0.0;
    return '${r.toStringAsFixed(3)} ${g.toStringAsFixed(3)} ${b.toStringAsFixed(3)}';
  }

  void addPage() {
    _pages.add(StringBuffer());
    cursorY = margin;
  }

  void ensureSpace(double neededHeight) {
    if (cursorY + neededHeight > bottomLimit && cursorY > margin + 2.0) {
      addPage();
    }
  }

  void advanceY(double delta) {
    cursorY += delta;
  }

  void drawText(
    String text, {
    required double x,
    required double yTop,
    double fontSize = 9.5,
    String font = 'F1',
    List<double> rgb = const [0.06, 0.09, 0.16],
  }) {
    _drawTextOnStream(
      _currentStream,
      text,
      x: x,
      yTop: yTop,
      fontSize: fontSize,
      font: font,
      rgb: rgb,
    );
  }

  void _drawTextOnStream(
    StringBuffer stream,
    String text, {
    required double x,
    required double yTop,
    double fontSize = 9.5,
    String font = 'F1',
    List<double> rgb = const [0.06, 0.09, 0.16],
  }) {
    final baselineY = pageHeight - yTop - (fontSize * 0.82);
    final escaped = sanitizePdfText(text);
    stream.writeln(
      'BT /${_safeFontKey(font)} ${_n(fontSize)} Tf ${_rgb(rgb)} rg 1 0 0 1 ${_n(x)} ${_n(baselineY)} Tm ($escaped) Tj ET',
    );
  }

  String _safeFontKey(String font) {
    if (font == 'F1' || font == 'F2' || font == 'F3' || font == 'F4') {
      return font;
    }
    return 'F1';
  }

  void drawRightAlignedText(
    String text, {
    required double rightX,
    required double yTop,
    double fontSize = 9.5,
    String font = 'F1',
    List<double> rgb = const [0.06, 0.09, 0.16],
  }) {
    final width = estimateTextWidth(
      text,
      fontSize: fontSize,
      monospace: font == 'F3' || font == 'F4',
      bold: font == 'F2' || font == 'F4',
    );
    drawText(
      text,
      x: rightX - width,
      yTop: yTop,
      fontSize: fontSize,
      font: font,
      rgb: rgb,
    );
  }

  void drawCenteredText(
    String text, {
    required double centerX,
    required double yTop,
    double fontSize = 9.5,
    String font = 'F1',
    List<double> rgb = const [0.06, 0.09, 0.16],
  }) {
    final width = estimateTextWidth(
      text,
      fontSize: fontSize,
      monospace: font == 'F3' || font == 'F4',
      bold: font == 'F2' || font == 'F4',
    );
    drawText(
      text,
      x: centerX - (width / 2.0),
      yTop: yTop,
      fontSize: fontSize,
      font: font,
      rgb: rgb,
    );
  }

  List<String> _wrapLines(
    String text, {
    required double maxWidth,
    required double fontSize,
    required String font,
  }) {
    final clean = _normalizeWinAnsi(text).trim();
    if (clean.isEmpty) return const [''];
    final mono = font == 'F3' || font == 'F4';
    final bold = font == 'F2' || font == 'F4';
    final words = clean.split(RegExp(r'\s+'));
    final lines = <String>[];
    var current = '';

    for (final word in words) {
      final candidate = current.isEmpty ? word : '$current $word';
      final w = estimateTextWidth(
        candidate,
        fontSize: fontSize,
        monospace: mono,
        bold: bold,
      );
      if (w <= maxWidth || current.isEmpty) {
        if (estimateTextWidth(
              word,
              fontSize: fontSize,
              monospace: mono,
              bold: bold,
            ) >
            maxWidth) {
          if (current.isNotEmpty) {
            lines.add(current);
            current = '';
          }
          // Split long token so it fits inside maxWidth.
          var chunk = '';
          for (var i = 0; i < word.length; i++) {
            final nextChunk = chunk + word[i];
            if (estimateTextWidth(
                  nextChunk,
                  fontSize: fontSize,
                  monospace: mono,
                  bold: bold,
                ) >
                maxWidth &&
                chunk.isNotEmpty) {
              lines.add(chunk);
              chunk = word[i];
            } else {
              chunk = nextChunk;
            }
          }
          current = chunk;
        } else {
          current = candidate;
        }
      } else {
        lines.add(current);
        current = word;
      }
    }
    if (current.isNotEmpty) {
      lines.add(current);
    }
    return lines.isEmpty ? const [''] : lines;
  }

  double drawWrappedText(
    String text, {
    required double x,
    required double yTop,
    required double maxWidth,
    double fontSize = 9.0,
    double lineHeight = 12.5,
    String font = 'F1',
    List<double> rgb = const [0.06, 0.09, 0.16],
  }) {
    final lines = _wrapLines(
      text,
      maxWidth: maxWidth,
      fontSize: fontSize,
      font: font,
    );
    var y = yTop;
    for (final line in lines) {
      drawText(line, x: x, yTop: y, fontSize: fontSize, font: font, rgb: rgb);
      y += lineHeight;
    }
    return y;
  }

  void drawFilledRect({
    required double x,
    required double yTop,
    required double width,
    required double height,
    required List<double> fillRgb,
  }) {
    final yBottom = pageHeight - yTop - height;
    _currentStream.writeln(
      'q ${_rgb(fillRgb)} rg ${_n(x)} ${_n(yBottom)} ${_n(width)} ${_n(height)} re f Q',
    );
  }

  void drawStrokedRect({
    required double x,
    required double yTop,
    required double width,
    required double height,
    double lineWidth = 0.7,
    List<double> strokeRgb = const [0.78, 0.83, 0.88],
    List<double>? fillRgb,
  }) {
    final yBottom = pageHeight - yTop - height;
    if (fillRgb != null) {
      _currentStream.writeln(
        'q ${_n(lineWidth)} w ${_rgb(strokeRgb)} RG ${_rgb(fillRgb)} rg ${_n(x)} ${_n(yBottom)} ${_n(width)} ${_n(height)} re B Q',
      );
    } else {
      _currentStream.writeln(
        'q ${_n(lineWidth)} w ${_rgb(strokeRgb)} RG ${_n(x)} ${_n(yBottom)} ${_n(width)} ${_n(height)} re S Q',
      );
    }
  }

  void drawHorizontalRule({
    required double x1,
    required double x2,
    required double yTop,
    double lineWidth = 0.6,
    List<double> rgb = const [0.80, 0.84, 0.90],
  }) {
    _drawHorizontalRuleOnStream(
      _currentStream,
      x1: x1,
      x2: x2,
      yTop: yTop,
      lineWidth: lineWidth,
      rgb: rgb,
    );
  }

  void _drawHorizontalRuleOnStream(
    StringBuffer stream, {
    required double x1,
    required double x2,
    required double yTop,
    double lineWidth = 0.6,
    List<double> rgb = const [0.80, 0.84, 0.90],
  }) {
    final y = pageHeight - yTop;
    stream.writeln(
      'q ${_n(lineWidth)} w ${_rgb(rgb)} RG ${_n(x1)} ${_n(y)} m ${_n(x2)} ${_n(y)} l S Q',
    );
  }

  void drawQrMatrix(
    String payloadData, {
    required double x,
    required double yTop,
    required double size,
  }) {
    final qr = encodeQrCode(payloadData);
    const quietModules = 2;
    final totalModules = qr.size + quietModules * 2;
    final moduleSize = size / totalModules;
    final bgYBottom = pageHeight - yTop - size;

    final s = _currentStream;
    s.writeln('q');
    s.writeln('1 1 1 rg');
    s.writeln('${_n(x)} ${_n(bgYBottom)} ${_n(size)} ${_n(size)} re');
    s.writeln('f');
    s.writeln('0 0 0 rg');

    var bufferedRects = 0;
    for (var r = 0; r < qr.size; r++) {
      for (var c = 0; c < qr.size; c++) {
        if (!qr.modules[r][c]) continue;
        final mx = x + (c + quietModules) * moduleSize;
        final myTop = yTop + (r + quietModules) * moduleSize;
        final my = pageHeight - myTop - moduleSize;
        s.write('${_n(mx)} ${_n(my)} ${_n(moduleSize)} ${_n(moduleSize)} re\n');
        bufferedRects++;
        if (bufferedRects >= 60) {
          s.write('f\n');
          bufferedRects = 0;
        }
      }
    }
    if (bufferedRects > 0) {
      s.write('f\n');
    }
    s.writeln('Q');
  }

  void drawTitleBanner({
    required String title,
    required String subtitle,
    String? badgeText,
    List<double> accentRgb = const [0.04, 0.38, 0.35],
  }) {
    final subLines = _wrapLines(
      subtitle,
      maxWidth: badgeText != null ? contentWidth - 150 : contentWidth - 20,
      fontSize: 8.5,
      font: 'F1',
    );
    final bannerHeight = math.max(46.0, 28.0 + subLines.length * 11.0);
    ensureSpace(bannerHeight + 8.0);

    drawStrokedRect(
      x: margin,
      yTop: cursorY,
      width: contentWidth,
      height: bannerHeight,
      lineWidth: 0.8,
      strokeRgb: accentRgb,
      fillRgb: const [0.95, 0.98, 0.97],
    );
    drawFilledRect(
      x: margin,
      yTop: cursorY,
      width: 5.0,
      height: bannerHeight,
      fillRgb: accentRgb,
    );

    drawText(
      title,
      x: margin + 12.0,
      yTop: cursorY + 8.0,
      fontSize: 13.0,
      font: 'F2',
      rgb: accentRgb,
    );

    if (badgeText != null && badgeText.trim().isNotEmpty) {
      final badgeW = math.min(
        140.0,
        estimateTextWidth(badgeText, fontSize: 8.0, bold: true) + 16.0,
      );
      final badgeX = margin + contentWidth - badgeW - 10.0;
      drawFilledRect(
        x: badgeX,
        yTop: cursorY + 8.0,
        width: badgeW,
        height: 16.0,
        fillRgb: accentRgb,
      );
      drawCenteredText(
        badgeText,
        centerX: badgeX + badgeW / 2.0,
        yTop: cursorY + 11.5,
        fontSize: 8.0,
        font: 'F2',
        rgb: const [1.0, 1.0, 1.0],
      );
    }

    var subY = cursorY + 25.0;
    for (final line in subLines) {
      drawText(
        line,
        x: margin + 12.0,
        yTop: subY,
        fontSize: 8.5,
        font: 'F1',
        rgb: const [0.28, 0.34, 0.41],
      );
      subY += 11.0;
    }

    cursorY += bannerHeight + 10.0;
  }

  void drawSectionHeader(String title) {
    ensureSpace(24.0);
    drawText(
      title,
      x: margin,
      yTop: cursorY,
      fontSize: 10.0,
      font: 'F2',
      rgb: const [0.04, 0.38, 0.35],
    );
    drawHorizontalRule(
      x1: margin,
      x2: margin + contentWidth,
      yTop: cursorY + 13.0,
      lineWidth: 0.8,
      rgb: const [0.04, 0.38, 0.35],
    );
    cursorY += 18.0;
  }

  void drawKeyValueGrid(
    List<({String label, String value})> items, {
    int columns = 2,
  }) {
    if (items.isEmpty) return;
    final safeCols = math.max(1, columns);
    const gap = 8.0;
    final colW = (contentWidth - gap * (safeCols - 1)) / safeCols;

    for (var i = 0; i < items.length; i += safeCols) {
      final rowItems = items.sublist(
        i,
        math.min(i + safeCols, items.length),
      );
      var maxLines = 1;
      final wrappedValues = <List<String>>[];
      for (final item in rowItems) {
        final lines = _wrapLines(
          item.value,
          maxWidth: colW - 14.0,
          fontSize: 8.8,
          font: 'F1',
        );
        wrappedValues.add(lines);
        if (lines.length > maxLines) maxLines = lines.length;
      }

      final boxH = 16.0 + maxLines * 11.5;
      ensureSpace(boxH + 4.0);

      for (var c = 0; c < rowItems.length; c++) {
        final x = margin + c * (colW + gap);
        drawStrokedRect(
          x: x,
          yTop: cursorY,
          width: colW,
          height: boxH,
          lineWidth: 0.5,
          strokeRgb: const [0.85, 0.88, 0.92],
          fillRgb: const [0.98, 0.99, 1.0],
        );
        drawText(
          rowItems[c].label.toUpperCase(),
          x: x + 7.0,
          yTop: cursorY + 4.5,
          fontSize: 7.2,
          font: 'F2',
          rgb: const [0.40, 0.46, 0.55],
        );
        var valY = cursorY + 14.5;
        for (final line in wrappedValues[c]) {
          drawText(
            line,
            x: x + 7.0,
            yTop: valY,
            fontSize: 8.8,
            font: 'F1',
            rgb: const [0.06, 0.09, 0.16],
          );
          valY += 11.5;
        }
      }
      cursorY += boxH + 5.0;
    }
    cursorY += 4.0;
  }

  void drawTable({
    required List<String> headers,
    required List<double> columnWidths,
    required List<List<String>> rows,
    Set<int> rightAlignColumns = const {},
    double fontSize = 8.2,
  }) {
    final colCount = math.min(headers.length, columnWidths.length);
    if (colCount == 0) return;

    final totalWidth =
        columnWidths.take(colCount).fold<double>(0.0, (a, b) => a + b);
    const cellPadX = 4.5;
    final lineH = fontSize + 2.6;
    const headerH = 19.0;

    void drawHeaderRow() {
      ensureSpace(headerH + 16.0);
      drawStrokedRect(
        x: margin,
        yTop: cursorY,
        width: totalWidth,
        height: headerH,
        lineWidth: 0.6,
        strokeRgb: const [0.76, 0.82, 0.88],
        fillRgb: const [0.92, 0.95, 0.97],
      );
      var x = margin;
      for (var c = 0; c < colCount; c++) {
        final w = columnWidths[c];
        final textY = cursorY + 5.5;
        if (rightAlignColumns.contains(c)) {
          drawRightAlignedText(
            headers[c],
            rightX: x + w - cellPadX,
            yTop: textY,
            fontSize: fontSize,
            font: 'F2',
            rgb: const [0.08, 0.14, 0.22],
          );
        } else {
          drawText(
            headers[c],
            x: x + cellPadX,
            yTop: textY,
            fontSize: fontSize,
            font: 'F2',
            rgb: const [0.08, 0.14, 0.22],
          );
        }
        x += w;
      }
      cursorY += headerH;
    }

    drawHeaderRow();

    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      final wrappedCols = <List<String>>[];
      var maxLines = 1;
      for (var c = 0; c < colCount; c++) {
        final cellText = c < row.length ? row[c] : '';
        final maxW = math.max(12.0, columnWidths[c] - cellPadX * 2);
        final lines = _wrapLines(
          cellText,
          maxWidth: maxW,
          fontSize: fontSize,
          font: 'F1',
        );
        wrappedCols.add(lines);
        if (lines.length > maxLines) maxLines = lines.length;
      }

      final rowH = math.max(16.0, maxLines * lineH + 5.0);
      if (cursorY + rowH > bottomLimit) {
        addPage();
        drawHeaderRow();
      }

      if (r.isOdd) {
        drawFilledRect(
          x: margin,
          yTop: cursorY,
          width: totalWidth,
          height: rowH,
          fillRgb: const [0.98, 0.99, 1.0],
        );
      }

      var x = margin;
      for (var c = 0; c < colCount; c++) {
        final w = columnWidths[c];
        var textY = cursorY + 4.0;
        for (final line in wrappedCols[c]) {
          if (rightAlignColumns.contains(c)) {
            drawRightAlignedText(
              line,
              rightX: x + w - cellPadX,
              yTop: textY,
              fontSize: fontSize,
              font: 'F1',
              rgb: const [0.08, 0.12, 0.18],
            );
          } else {
            drawText(
              line,
              x: x + cellPadX,
              yTop: textY,
              fontSize: fontSize,
              font: 'F1',
              rgb: const [0.08, 0.12, 0.18],
            );
          }
          textY += lineH;
        }
        x += w;
      }

      drawHorizontalRule(
        x1: margin,
        x2: margin + totalWidth,
        yTop: cursorY + rowH,
        lineWidth: 0.4,
        rgb: const [0.87, 0.90, 0.94],
      );
      cursorY += rowH;
    }

    cursorY += 8.0;
  }

  Uint8List buildBytes() {
    final totalPages = _pages.length;
    final finalizedStreams = <Uint8List>[];

    for (var i = 0; i < totalPages; i++) {
      final copy = StringBuffer(_pages[i].toString());
      final footerY = pageHeight - margin - 14.0;
      _drawHorizontalRuleOnStream(
        copy,
        x1: margin,
        x2: pageWidth - margin,
        yTop: footerY - 3.0,
        lineWidth: 0.5,
        rgb: const [0.80, 0.84, 0.88],
      );

      final isCompact = pageWidth < 300.0;
      final footerLeft = isCompact
          ? 'Page ${i + 1}/$totalPages | EIS BIR v2.01'
          : 'Page ${i + 1} of $totalPages | Generated by EIS BIR v2.01 Compliance Engine';
      _drawTextOnStream(
        copy,
        footerLeft,
        x: margin,
        yTop: footerY,
        fontSize: isCompact ? 6.5 : 7.5,
        font: 'F1',
        rgb: const [0.42, 0.48, 0.56],
      );

      if (!isCompact && footerDigest != null && footerDigest!.trim().isNotEmpty) {
        final rawDigest = footerDigest!.trim();
        final digestLabel = rawDigest.length > 36
            ? '${rawDigest.substring(0, 36)}...'
            : rawDigest;
        final w = estimateTextWidth(digestLabel, fontSize: 7.2, monospace: true);
        _drawTextOnStream(
          copy,
          digestLabel,
          x: pageWidth - margin - w,
          yTop: footerY,
          fontSize: 7.2,
          font: 'F3',
          rgb: const [0.42, 0.48, 0.56],
        );
      }

      final normalizedStream = _normalizeWinAnsiStream(copy.toString());
      finalizedStreams.add(Uint8List.fromList(latin1.encode(normalizedStream)));
    }

    // Object ID layout:
    // 1 = Catalog, 2 = Pages, 3..6 = Fonts (F1..F4), 7 = Info
    // For page p (0..totalPages-1): PageObj = 8 + p*2, ContentObj = 9 + p*2
    const catalogId = 1;
    const pagesId = 2;
    const f1Id = 3;
    const f2Id = 4;
    const f3Id = 5;
    const f4Id = 6;
    const infoId = 7;
    final totalObjects = 7 + totalPages * 2;

    final out = BytesBuilder(copy: false);
    final offsets = List<int>.filled(totalObjects + 1, 0);

    void writeAscii(String s) {
      out.add(latin1.encode(s));
    }

    // PDF 1.4 Header + 4-byte binary comment marker
    writeAscii('%PDF-1.4\n');
    out.add(const [0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);

    void writeObj(int id, String body) {
      offsets[id] = out.length;
      writeAscii('$id 0 obj\n$body\nendobj\n');
    }

    writeObj(catalogId, '<< /Type /Catalog /Pages $pagesId 0 R >>');

    final kids = List.generate(totalPages, (p) => '${8 + p * 2} 0 R').join(' ');
    writeObj(pagesId, '<< /Type /Pages /Kids [$kids] /Count $totalPages >>');

    writeObj(
      f1Id,
      '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>',
    );
    writeObj(
      f2Id,
      '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>',
    );
    writeObj(
      f3Id,
      '<< /Type /Font /Subtype /Type1 /BaseFont /Courier /Encoding /WinAnsiEncoding >>',
    );
    writeObj(
      f4Id,
      '<< /Type /Font /Subtype /Type1 /BaseFont /Courier-Bold /Encoding /WinAnsiEncoding >>',
    );

    final escapedTitle = sanitizePdfText(title);
    final escapedAuthor = sanitizePdfText(author);
    writeObj(
      infoId,
      '<< /Title ($escapedTitle) /Author ($escapedAuthor) /Creator (EIS BIR v2.01) /Producer (Pure-Dart PDF 1.4 Writer) >>',
    );

    for (var p = 0; p < totalPages; p++) {
      final pageObjId = 8 + p * 2;
      final contentObjId = 9 + p * 2;
      final streamBytes = finalizedStreams[p];

      writeObj(
        pageObjId,
        '<< /Type /Page /Parent $pagesId 0 R /MediaBox [0 0 ${_n(pageWidth)} ${_n(pageHeight)}] '
        '/Resources << /Font << /F1 $f1Id 0 R /F2 $f2Id 0 R /F3 $f3Id 0 R /F4 $f4Id 0 R >> >> '
        '/Contents $contentObjId 0 R >>',
      );

      offsets[contentObjId] = out.length;
      writeAscii(
        '$contentObjId 0 obj\n<< /Length ${streamBytes.length} >>\nstream\n',
      );
      out.add(streamBytes);
      writeAscii('\nendstream\nendobj\n');
    }

    final xrefOffset = out.length;
    writeAscii('xref\n');
    writeAscii('0 ${totalObjects + 1}\n');
    writeAscii('0000000000 65535 f \n');
    for (var id = 1; id <= totalObjects; id++) {
      final row = '${offsets[id].toString().padLeft(10, '0')} 00000 n \n';
      writeAscii(row);
    }

    writeAscii(
      'trailer\n<< /Size ${totalObjects + 1} /Root $catalogId 0 R /Info $infoId 0 R >>\n'
      'startxref\n$xrefOffset\n%%EOF\n',
    );

    return out.toBytes();
  }

  String _normalizeWinAnsiStream(String rawStream) {
    final buf = StringBuffer();
    for (final rune in rawStream.runes) {
      if (rune <= 255) {
        buf.writeCharCode(rune);
      } else {
        buf.write('?');
      }
    }
    return buf.toString();
  }
}
