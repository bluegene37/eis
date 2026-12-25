// Gene - Dec, 25, 2026: pure-Dart ISO/IEC 18004 QR Code encoder (Byte mode, ECC Level M, Versions 1-10)
import 'dart:convert';
import 'dart:typed_data';

class QrMatrix {
  final int version;
  final int size;
  final List<List<bool>> modules;

  const QrMatrix({
    required this.version,
    required this.size,
    required this.modules,
  });
}

class _QrVersionSpec {
  final int version;
  final int totalCodewords;
  final int ecPerBlock;
  final int group1Blocks;
  final int group1Data;
  final int group2Blocks;
  final int group2Data;
  final List<int> alignmentCenters;

  const _QrVersionSpec({
    required this.version,
    required this.totalCodewords,
    required this.ecPerBlock,
    required this.group1Blocks,
    required this.group1Data,
    this.group2Blocks = 0,
    this.group2Data = 0,
    required this.alignmentCenters,
  });

  int get dataCapacityBytes =>
      group1Blocks * group1Data + group2Blocks * group2Data;

  int get size => 17 + 4 * version;
}

// ISO/IEC 18004 Table 9 capacities for Error Correction Level M, Versions 1-10.
const List<_QrVersionSpec> _versionSpecsM = [
  _QrVersionSpec(
    version: 1,
    totalCodewords: 26,
    ecPerBlock: 10,
    group1Blocks: 1,
    group1Data: 16,
    alignmentCenters: [],
  ),
  _QrVersionSpec(
    version: 2,
    totalCodewords: 44,
    ecPerBlock: 16,
    group1Blocks: 1,
    group1Data: 28,
    alignmentCenters: [6, 18],
  ),
  _QrVersionSpec(
    version: 3,
    totalCodewords: 70,
    ecPerBlock: 26,
    group1Blocks: 1,
    group1Data: 44,
    alignmentCenters: [6, 22],
  ),
  _QrVersionSpec(
    version: 4,
    totalCodewords: 100,
    ecPerBlock: 18,
    group1Blocks: 2,
    group1Data: 32,
    alignmentCenters: [6, 26],
  ),
  _QrVersionSpec(
    version: 5,
    totalCodewords: 134,
    ecPerBlock: 24,
    group1Blocks: 2,
    group1Data: 43,
    alignmentCenters: [6, 30],
  ),
  _QrVersionSpec(
    version: 6,
    totalCodewords: 172,
    ecPerBlock: 16,
    group1Blocks: 4,
    group1Data: 27,
    alignmentCenters: [6, 34],
  ),
  _QrVersionSpec(
    version: 7,
    totalCodewords: 196,
    ecPerBlock: 18,
    group1Blocks: 4,
    group1Data: 31,
    alignmentCenters: [6, 22, 38],
  ),
  _QrVersionSpec(
    version: 8,
    totalCodewords: 242,
    ecPerBlock: 22,
    group1Blocks: 2,
    group1Data: 38,
    group2Blocks: 2,
    group2Data: 39,
    alignmentCenters: [6, 24, 42],
  ),
  _QrVersionSpec(
    version: 9,
    totalCodewords: 292,
    ecPerBlock: 22,
    group1Blocks: 3,
    group1Data: 36,
    group2Blocks: 2,
    group2Data: 37,
    alignmentCenters: [6, 26, 46],
  ),
  _QrVersionSpec(
    version: 10,
    totalCodewords: 346,
    ecPerBlock: 26,
    group1Blocks: 4,
    group1Data: 43,
    group2Blocks: 1,
    group2Data: 44,
    alignmentCenters: [6, 28, 50],
  ),
];

// Version information bitstrings for versions 7-10 (18 bits each, BCH(18,6)).
const Map<int, int> _versionInfoBits = {
  7: 0x07C94,
  8: 0x085BC,
  9: 0x09A99,
  10: 0x0A4D3,
};

// Precomputed format strings for ECC Level M (indicator 00) and masks 0..7.
const List<int> _formatInfoBitsM = [
  0x5412,
  0x5125,
  0x5E7C,
  0x5B4B,
  0x45F9,
  0x40CE,
  0x4F97,
  0x4AA0,
];

int _gfMul(int a, int b) {
  var x = a;
  var y = b;
  var res = 0;
  for (var i = 0; i < 8; i++) {
    if ((y & 1) != 0) res ^= x;
    final hi = (x & 0x80) != 0;
    x = (x << 1) & 0xFF;
    if (hi) x ^= 0x1D; // Primitive polynomial x^8 + x^4 + x^3 + x^2 + 1
    y >>= 1;
  }
  return res;
}

List<int> _rsGeneratorPoly(int degree) {
  var poly = <int>[1];
  var root = 1;
  for (var i = 0; i < degree; i++) {
    final next = List<int>.filled(poly.length + 1, 0);
    for (var j = 0; j < poly.length; j++) {
      next[j] ^= poly[j];
      next[j + 1] ^= _gfMul(poly[j], root);
    }
    poly = next;
    root = _gfMul(root, 2);
  }
  return poly;
}

List<int> _rsRemainder(List<int> data, int ecLen) {
  final gen = _rsGeneratorPoly(ecLen);
  final rem = List<int>.filled(ecLen, 0);
  for (final byte in data) {
    final factor = byte ^ rem[0];
    for (var i = 0; i < ecLen - 1; i++) {
      rem[i] = rem[i + 1] ^ _gfMul(gen[i + 1], factor);
    }
    rem[ecLen - 1] = _gfMul(gen[ecLen], factor);
  }
  return rem;
}

/// Encodes [data] as an ISO/IEC 18004 QR matrix (ECC Level M, Versions 1-10).
QrMatrix encodeQrCode(String data) {
  var bytes = Uint8List.fromList(utf8.encode(data));
  // Clamp gracefully if caller passes > Version 10 capacity (213 bytes).
  if (bytes.length > 213) {
    bytes = bytes.sublist(0, 213);
  }

  _QrVersionSpec? chosen;
  for (final spec in _versionSpecsM) {
    final charCountBits = spec.version <= 9 ? 8 : 16;
    final neededBits = 4 + charCountBits + bytes.length * 8;
    if (neededBits <= spec.dataCapacityBytes * 8) {
      chosen = spec;
      break;
    }
  }
  final spec = chosen ?? _versionSpecsM.last;
  final charCountBits = spec.version <= 9 ? 8 : 16;

  // 1. Build bit stream: Byte mode (0100) + char count + bytes + terminator + pad.
  final bits = <int>[];
  void appendBits(int value, int length) {
    for (var i = length - 1; i >= 0; i--) {
      bits.add((value >> i) & 1);
    }
  }

  appendBits(0x4, 4);
  appendBits(bytes.length, charCountBits);
  for (final b in bytes) {
    appendBits(b, 8);
  }

  final maxBits = spec.dataCapacityBytes * 8;
  final termLen = (maxBits - bits.length).clamp(0, 4);
  appendBits(0, termLen);
  while (bits.length % 8 != 0) {
    bits.add(0);
  }
  final dataCodewords = <int>[];
  for (var i = 0; i < bits.length; i += 8) {
    var val = 0;
    for (var j = 0; j < 8; j++) {
      val = (val << 1) | bits[i + j];
    }
    dataCodewords.add(val);
  }
  const padBytes = [0xEC, 0x11];
  var padIdx = 0;
  while (dataCodewords.length < spec.dataCapacityBytes) {
    dataCodewords.add(padBytes[padIdx % 2]);
    padIdx++;
  }

  // 2. Split into Reed-Solomon blocks and interleave data + EC codewords.
  final dataBlocks = <List<int>>[];
  final ecBlocks = <List<int>>[];
  var offset = 0;
  for (var i = 0; i < spec.group1Blocks; i++) {
    final block = dataCodewords.sublist(offset, offset + spec.group1Data);
    offset += spec.group1Data;
    dataBlocks.add(block);
    ecBlocks.add(_rsRemainder(block, spec.ecPerBlock));
  }
  for (var i = 0; i < spec.group2Blocks; i++) {
    final block = dataCodewords.sublist(offset, offset + spec.group2Data);
    offset += spec.group2Data;
    dataBlocks.add(block);
    ecBlocks.add(_rsRemainder(block, spec.ecPerBlock));
  }

  final interleaved = <int>[];
  final maxDataLen =
      spec.group2Blocks > 0 ? spec.group2Data : spec.group1Data;
  for (var i = 0; i < maxDataLen; i++) {
    for (final b in dataBlocks) {
      if (i < b.length) interleaved.add(b[i]);
    }
  }
  for (var i = 0; i < spec.ecPerBlock; i++) {
    for (final ec in ecBlocks) {
      interleaved.add(ec[i]);
    }
  }

  // 3. Place function patterns on the base matrix.
  final n = spec.size;
  final isFunc = List.generate(n, (_) => List<bool>.filled(n, false));
  final base = List.generate(n, (_) => List<bool>.filled(n, false));

  void setFunc(int r, int c, bool dark) {
    if (r < 0 || r >= n || c < 0 || c >= n) return;
    base[r][c] = dark;
    isFunc[r][c] = true;
  }

  void drawFinder(int top, int left) {
    for (var dr = -1; dr <= 7; dr++) {
      for (var dc = -1; dc <= 7; dc++) {
        final r = top + dr;
        final c = left + dc;
        if (r < 0 || r >= n || c < 0 || c >= n) continue;
        final inOuter = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6;
        final dark = inOuter &&
            (dr == 0 ||
                dr == 6 ||
                dc == 0 ||
                dc == 6 ||
                (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4));
        setFunc(r, c, dark);
      }
    }
  }

  drawFinder(0, 0);
  drawFinder(0, n - 7);
  drawFinder(n - 7, 0);

  // Timing patterns
  for (var i = 8; i < n - 8; i++) {
    final dark = i % 2 == 0;
    setFunc(6, i, dark);
    setFunc(i, 6, dark);
  }

  // Alignment patterns
  for (final rCenter in spec.alignmentCenters) {
    for (final cCenter in spec.alignmentCenters) {
      if ((rCenter == 6 && cCenter == 6) ||
          (rCenter == 6 && cCenter == n - 7) ||
          (rCenter == n - 7 && cCenter == 6)) {
        continue;
      }
      for (var dr = -2; dr <= 2; dr++) {
        for (var dc = -2; dc <= 2; dc++) {
          final dist = dr.abs() > dc.abs() ? dr.abs() : dc.abs();
          setFunc(rCenter + dr, cCenter + dc, dist != 1);
        }
      }
    }
  }

  // Reserve format info areas and dark module
  for (var i = 0; i <= 8; i++) {
    if (i != 6) {
      isFunc[8][i] = true;
      isFunc[i][8] = true;
    }
  }
  for (var i = n - 8; i < n; i++) {
    isFunc[8][i] = true;
    isFunc[i][8] = true;
  }
  setFunc(n - 8, 8, true);

  // Version info blocks for version >= 7
  final verBits = _versionInfoBits[spec.version];
  if (verBits != null) {
    for (var i = 0; i < 18; i++) {
      final bit = ((verBits >> i) & 1) == 1;
      final a = n - 11 + (i % 3);
      final b = i ~/ 3;
      setFunc(a, b, bit);
      setFunc(b, a, bit);
    }
  }

  // 4. Fill data bits in zigzag column pairs (right-to-left, skipping col 6).
  var bitIndex = 0;
  final totalDataBits = interleaved.length * 8;
  var upward = true;
  for (var right = n - 1; right >= 1; right -= 2) {
    if (right == 6) right = 5;
    for (var step = 0; step < n; step++) {
      final r = upward ? (n - 1 - step) : step;
      for (var dx = 0; dx < 2; dx++) {
        final c = right - dx;
        if (!isFunc[r][c]) {
          var dark = false;
          if (bitIndex < totalDataBits) {
            final cw = interleaved[bitIndex >> 3];
            dark = ((cw >> (7 - (bitIndex & 7))) & 1) == 1;
            bitIndex++;
          }
          base[r][c] = dark;
        }
      }
    }
    upward = !upward;
  }

  // 5. Evaluate all 8 mask patterns and choose lowest penalty score.
  List<List<bool>>? bestModules;
  var bestPenalty = 1 << 30;
  for (var mask = 0; mask < 8; mask++) {
    final candidate = _applyMaskAndFormat(base, isFunc, n, mask);
    final penalty = _evaluatePenalty(candidate, n);
    if (penalty < bestPenalty) {
      bestPenalty = penalty;
      bestModules = candidate;
    }
  }

  return QrMatrix(
    version: spec.version,
    size: n,
    modules: bestModules!,
  );
}

List<List<bool>> _applyMaskAndFormat(
  List<List<bool>> base,
  List<List<bool>> isFunc,
  int n,
  int mask,
) {
  final grid = List.generate(n, (r) => List<bool>.from(base[r]));
  for (var r = 0; r < n; r++) {
    for (var c = 0; c < n; c++) {
      if (isFunc[r][c]) continue;
      final invert = switch (mask) {
        0 => (r + c) % 2 == 0,
        1 => r % 2 == 0,
        2 => c % 3 == 0,
        3 => (r + c) % 3 == 0,
        4 => ((r ~/ 2) + (c ~/ 3)) % 2 == 0,
        5 => ((r * c) % 2) + ((r * c) % 3) == 0,
        6 => (((r * c) % 2) + ((r * c) % 3)) % 2 == 0,
        _ => (((r + c) % 2) + ((r * c) % 3)) % 2 == 0,
      };
      if (invert) grid[r][c] = !grid[r][c];
    }
  }

  final fmt = _formatInfoBitsM[mask];
  // Write 15 format bits (bit 14 is MSB, placed near top-left first)
  final topLeftCoords = [
    [8, 0],
    [8, 1],
    [8, 2],
    [8, 3],
    [8, 4],
    [8, 5],
    [8, 7],
    [8, 8],
    [7, 8],
    [5, 8],
    [4, 8],
    [3, 8],
    [2, 8],
    [1, 8],
    [0, 8],
  ];
  final splitCoords = [
    [n - 1, 8],
    [n - 2, 8],
    [n - 3, 8],
    [n - 4, 8],
    [n - 5, 8],
    [n - 6, 8],
    [n - 7, 8],
    [8, n - 8],
    [8, n - 7],
    [8, n - 6],
    [8, n - 5],
    [8, n - 4],
    [8, n - 3],
    [8, n - 2],
    [8, n - 1],
  ];
  for (var i = 0; i < 15; i++) {
    final bit = ((fmt >> (14 - i)) & 1) == 1;
    grid[topLeftCoords[i][0]][topLeftCoords[i][1]] = bit;
    grid[splitCoords[i][0]][splitCoords[i][1]] = bit;
  }
  return grid;
}

int _evaluatePenalty(List<List<bool>> grid, int n) {
  var penalty = 0;
  // Rule 1: adjacent runs of 5+ same-color modules in rows and columns
  for (var r = 0; r < n; r++) {
    var runLen = 1;
    for (var c = 1; c < n; c++) {
      if (grid[r][c] == grid[r][c - 1]) {
        runLen++;
      } else {
        if (runLen >= 5) penalty += 3 + (runLen - 5);
        runLen = 1;
      }
    }
    if (runLen >= 5) penalty += 3 + (runLen - 5);
  }
  for (var c = 0; c < n; c++) {
    var runLen = 1;
    for (var r = 1; r < n; r++) {
      if (grid[r][c] == grid[r - 1][c]) {
        runLen++;
      } else {
        if (runLen >= 5) penalty += 3 + (runLen - 5);
        runLen = 1;
      }
    }
    if (runLen >= 5) penalty += 3 + (runLen - 5);
  }
  // Rule 2: 2x2 blocks of same color
  for (var r = 0; r < n - 1; r++) {
    for (var c = 0; c < n - 1; c++) {
      final v = grid[r][c];
      if (v == grid[r][c + 1] &&
          v == grid[r + 1][c] &&
          v == grid[r + 1][c + 1]) {
        penalty += 3;
      }
    }
  }
  // Rule 4: dark/light balance
  var darkCount = 0;
  for (var r = 0; r < n; r++) {
    for (var c = 0; c < n; c++) {
      if (grid[r][c]) darkCount++;
    }
  }
  final pct = (darkCount * 100) ~/ (n * n);
  penalty += ((pct - 50).abs() ~/ 5) * 10;
  return penalty;
}

/// Renders a [QrMatrix] into a compact inline SVG using a single compound path.
String qrMatrixToSvg(
  QrMatrix matrix, {
  int quietZone = 4,
  int modulePx = 4,
  String darkColor = '#0F172A',
  String lightColor = '#FFFFFF',
}) {
  final totalModules = matrix.size + quietZone * 2;
  final px = totalModules * modulePx;
  final path = StringBuffer();
  for (var r = 0; r < matrix.size; r++) {
    for (var c = 0; c < matrix.size; c++) {
      if (!matrix.modules[r][c]) continue;
      final x = c + quietZone;
      final y = r + quietZone;
      path.write('M$x,${y}h1v1h-1z');
    }
  }
  return '<svg xmlns="http://www.w3.org/2000/svg" width="$px" height="$px" '
      'viewBox="0 0 $totalModules $totalModules" shape-rendering="crispEdges" '
      'role="img" aria-label="BIR EIS Verification QR Code">'
      '<rect width="100%" height="100%" fill="$lightColor"/>'
      '<path d="${path.toString()}" fill="$darkColor"/>'
      '</svg>';
}
