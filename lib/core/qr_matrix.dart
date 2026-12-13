import 'dart:convert';
import 'dart:typed_data';

enum QrEccLevel { medium, high }

/// Pure-Dart ISO/IEC 18004 QR Code encoder (Byte mode, ECC Levels M & H,
/// Versions 1–12) with zero external dependencies.
///
/// Supports UTF-8 payloads up to 213 bytes at ECC Level M (Version 10) and up
/// to 155 bytes at ECC Level H (Version 12) — comfortably covering Klipa
/// Connect's zero-knowledge pairing URLs (`~84` bytes, Version 8 at ECC-H)
/// with 30% recovery headroom for the centered Klipa logo mark.
final class QrMatrix {
  QrMatrix._({
    required this.version,
    required this.size,
    required this.maskPattern,
    required this.eccLevel,
    required Uint8List modules,
  }) : _modules = modules;

  static const int maxVersion = 10;
  static const int maxPayloadBytes = 213;

  final int version;
  final int size;
  final int maskPattern;
  final QrEccLevel eccLevel;
  final Uint8List _modules;

  /// Returns `true` when the module at ([row], [col]) is dark.
  bool isDark(int row, int col) {
    if (row < 0 || row >= size || col < 0 || col >= size) {
      throw RangeError('Module ($row, $col) out of bounds for size $size');
    }
    return _modules[row * size + col] != 0;
  }

  /// Encodes UTF-8 [text] as a QR matrix using Byte mode and ECC Level M.
  factory QrMatrix.encode(String text) {
    final bytes = utf8.encode(text);
    return QrMatrix.encodeBytes(Uint8List.fromList(bytes));
  }

  /// Encodes UTF-8 [text] as a QR matrix using Byte mode and ECC Level H (30%
  /// recovery), suitable for branded QR codes with a centered logo mark.
  factory QrMatrix.encodeHigh(String text) {
    final bytes = utf8.encode(text);
    return QrMatrix.encodeBytes(
      Uint8List.fromList(bytes),
      eccLevel: QrEccLevel.high,
    );
  }

  /// Encodes raw [data] bytes as a QR matrix using Byte mode.
  factory QrMatrix.encodeBytes(
    Uint8List data, {
    QrEccLevel eccLevel = QrEccLevel.medium,
  }) {
    final specs = eccLevel == QrEccLevel.high ? _versionSpecsH : _versionSpecs;
    final maxCap = specs.last.maxByteCapacity;
    if (data.length > maxCap) {
      throw ArgumentError.value(
        data.length,
        'data',
        'Payload exceeds Byte-mode capacity ($maxCap bytes)',
      );
    }
    final spec = _selectVersion(data.length, specs);
    final codewords = _buildInterleavedCodewords(spec, data);
    final size = 17 + 4 * spec.version;

    final baseModules = Uint8List(size * size);
    final isFunction = Uint8List(size * size);
    _placeFunctionPatterns(spec.version, size, baseModules, isFunction);
    _placeDataBits(size, codewords, baseModules, isFunction);

    Uint8List? bestModules;
    var bestMask = 0;
    var bestPenalty = 1 << 30;

    for (var mask = 0; mask < 8; mask++) {
      final candidate = Uint8List.fromList(baseModules);
      for (var row = 0; row < size; row++) {
        for (var col = 0; col < size; col++) {
          final index = row * size + col;
          if (isFunction[index] == 0 && _maskBit(mask, row, col)) {
            candidate[index] ^= 1;
          }
        }
      }
      _writeFormatInfo(size, mask, eccLevel, candidate);
      if (spec.version >= 7) {
        _writeVersionInfo(spec.version, size, candidate);
      }
      final penalty = _penaltyScore(size, candidate);
      if (penalty < bestPenalty) {
        bestPenalty = penalty;
        bestMask = mask;
        bestModules = candidate;
      }
    }

    return QrMatrix._(
      version: spec.version,
      size: size,
      maskPattern: bestMask,
      eccLevel: eccLevel,
      modules: bestModules!,
    );
  }
}

final class _VersionSpec {
  const _VersionSpec({
    required this.version,
    required this.ecPerBlock,
    required this.group1Blocks,
    required this.group1DataCodewords,
    this.group2Blocks = 0,
    this.group2DataCodewords = 0,
  });

  final int version;
  final int ecPerBlock;
  final int group1Blocks;
  final int group1DataCodewords;
  final int group2Blocks;
  final int group2DataCodewords;

  int get totalDataCodewords =>
      group1Blocks * group1DataCodewords + group2Blocks * group2DataCodewords;

  int get charCountBits => version <= 9 ? 8 : 16;

  int get maxByteCapacity =>
      ((totalDataCodewords * 8) - 4 - charCountBits) ~/ 8;
}

/// ISO/IEC 18004 Table 9 RS block parameters for ECC Level M, Versions 1–10.
const _versionSpecs = <_VersionSpec>[
  _VersionSpec(
    version: 1,
    ecPerBlock: 10,
    group1Blocks: 1,
    group1DataCodewords: 16,
  ),
  _VersionSpec(
    version: 2,
    ecPerBlock: 16,
    group1Blocks: 1,
    group1DataCodewords: 28,
  ),
  _VersionSpec(
    version: 3,
    ecPerBlock: 26,
    group1Blocks: 1,
    group1DataCodewords: 44,
  ),
  _VersionSpec(
    version: 4,
    ecPerBlock: 18,
    group1Blocks: 2,
    group1DataCodewords: 32,
  ),
  _VersionSpec(
    version: 5,
    ecPerBlock: 24,
    group1Blocks: 2,
    group1DataCodewords: 43,
  ),
  _VersionSpec(
    version: 6,
    ecPerBlock: 16,
    group1Blocks: 4,
    group1DataCodewords: 27,
  ),
  _VersionSpec(
    version: 7,
    ecPerBlock: 18,
    group1Blocks: 4,
    group1DataCodewords: 31,
  ),
  _VersionSpec(
    version: 8,
    ecPerBlock: 22,
    group1Blocks: 2,
    group1DataCodewords: 38,
    group2Blocks: 2,
    group2DataCodewords: 39,
  ),
  _VersionSpec(
    version: 9,
    ecPerBlock: 22,
    group1Blocks: 3,
    group1DataCodewords: 36,
    group2Blocks: 2,
    group2DataCodewords: 37,
  ),
  _VersionSpec(
    version: 10,
    ecPerBlock: 26,
    group1Blocks: 4,
    group1DataCodewords: 43,
    group2Blocks: 1,
    group2DataCodewords: 44,
  ),
];

/// ISO/IEC 18004 Table 9 RS block parameters for ECC Level H, Versions 1–12.
const _versionSpecsH = <_VersionSpec>[
  _VersionSpec(
    version: 1,
    ecPerBlock: 17,
    group1Blocks: 1,
    group1DataCodewords: 9,
  ),
  _VersionSpec(
    version: 2,
    ecPerBlock: 28,
    group1Blocks: 1,
    group1DataCodewords: 16,
  ),
  _VersionSpec(
    version: 3,
    ecPerBlock: 22,
    group1Blocks: 2,
    group1DataCodewords: 13,
  ),
  _VersionSpec(
    version: 4,
    ecPerBlock: 16,
    group1Blocks: 4,
    group1DataCodewords: 9,
  ),
  _VersionSpec(
    version: 5,
    ecPerBlock: 22,
    group1Blocks: 2,
    group1DataCodewords: 11,
    group2Blocks: 2,
    group2DataCodewords: 12,
  ),
  _VersionSpec(
    version: 6,
    ecPerBlock: 28,
    group1Blocks: 4,
    group1DataCodewords: 15,
  ),
  _VersionSpec(
    version: 7,
    ecPerBlock: 26,
    group1Blocks: 4,
    group1DataCodewords: 13,
    group2Blocks: 1,
    group2DataCodewords: 14,
  ),
  _VersionSpec(
    version: 8,
    ecPerBlock: 26,
    group1Blocks: 4,
    group1DataCodewords: 14,
    group2Blocks: 2,
    group2DataCodewords: 15,
  ),
  _VersionSpec(
    version: 9,
    ecPerBlock: 24,
    group1Blocks: 4,
    group1DataCodewords: 12,
    group2Blocks: 4,
    group2DataCodewords: 13,
  ),
  _VersionSpec(
    version: 10,
    ecPerBlock: 28,
    group1Blocks: 6,
    group1DataCodewords: 15,
    group2Blocks: 2,
    group2DataCodewords: 16,
  ),
  _VersionSpec(
    version: 11,
    ecPerBlock: 24,
    group1Blocks: 3,
    group1DataCodewords: 12,
    group2Blocks: 8,
    group2DataCodewords: 13,
  ),
  _VersionSpec(
    version: 12,
    ecPerBlock: 28,
    group1Blocks: 7,
    group1DataCodewords: 14,
    group2Blocks: 4,
    group2DataCodewords: 15,
  ),
];

/// ISO/IEC 18004 Annex E alignment pattern center coordinates for Versions 1–12.
const _alignmentCenters = <List<int>>[
  [], // Version 1
  [6, 18], // Version 2
  [6, 22], // Version 3
  [6, 26], // Version 4
  [6, 30], // Version 5
  [6, 34], // Version 6
  [6, 22, 38], // Version 7
  [6, 24, 42], // Version 8
  [6, 26, 46], // Version 9
  [6, 28, 50], // Version 10
  [6, 30, 54], // Version 11
  [6, 32, 58], // Version 12
];

_VersionSpec _selectVersion(int byteLength, List<_VersionSpec> specs) {
  for (final spec in specs) {
    if (byteLength <= spec.maxByteCapacity) {
      return spec;
    }
  }
  throw ArgumentError.value(byteLength, 'data', 'Payload too large');
}

Uint8List _buildInterleavedCodewords(_VersionSpec spec, Uint8List data) {
  final totalDataBits = spec.totalDataCodewords * 8;
  final bitStream = _BitBuffer();

  // Byte mode indicator: 0100.
  bitStream.appendBits(0x04, 4);
  bitStream.appendBits(data.length, spec.charCountBits);
  for (final byte in data) {
    bitStream.appendBits(byte, 8);
  }

  // Up to 4 zero terminator bits, then pad to byte boundary.
  final terminatorBits = (totalDataBits - bitStream.bitLength).clamp(0, 4);
  bitStream.appendBits(0, terminatorBits);
  final padBits = (8 - (bitStream.bitLength % 8)) % 8;
  bitStream.appendBits(0, padBits);

  final dataCodewords = bitStream.toBytes(spec.totalDataCodewords);
  var offset = bitStream.bitLength ~/ 8;
  var padToggle = false;
  while (offset < spec.totalDataCodewords) {
    dataCodewords[offset++] = padToggle ? 0x11 : 0xEC;
    padToggle = !padToggle;
  }

  // Split into RS blocks and compute error correction codewords.
  final dataBlocks = <Uint8List>[];
  final ecBlocks = <Uint8List>[];
  final generator = _rsGenerator(spec.ecPerBlock);

  var cursor = 0;
  for (var i = 0; i < spec.group1Blocks; i++) {
    final block = Uint8List.sublistView(
      dataCodewords,
      cursor,
      cursor + spec.group1DataCodewords,
    );
    cursor += spec.group1DataCodewords;
    dataBlocks.add(block);
    ecBlocks.add(_rsRemainder(block, generator));
  }
  for (var i = 0; i < spec.group2Blocks; i++) {
    final block = Uint8List.sublistView(
      dataCodewords,
      cursor,
      cursor + spec.group2DataCodewords,
    );
    cursor += spec.group2DataCodewords;
    dataBlocks.add(block);
    ecBlocks.add(_rsRemainder(block, generator));
  }

  final maxDataLen = spec.group2Blocks > 0
      ? spec.group2DataCodewords
      : spec.group1DataCodewords;
  final totalCodewords =
      spec.totalDataCodewords +
      (spec.group1Blocks + spec.group2Blocks) * spec.ecPerBlock;
  final interleaved = Uint8List(totalCodewords);
  var out = 0;

  for (var i = 0; i < maxDataLen; i++) {
    for (final block in dataBlocks) {
      if (i < block.length) {
        interleaved[out++] = block[i];
      }
    }
  }
  for (var i = 0; i < spec.ecPerBlock; i++) {
    for (final ec in ecBlocks) {
      interleaved[out++] = ec[i];
    }
  }
  return interleaved;
}

final class _BitBuffer {
  final _bytes = <int>[];
  var _bitLength = 0;

  int get bitLength => _bitLength;

  void appendBits(int value, int count) {
    for (var i = count - 1; i >= 0; i--) {
      final bit = (value >> i) & 1;
      if (_bitLength % 8 == 0) {
        _bytes.add(0);
      }
      if (bit != 0) {
        _bytes[_bytes.length - 1] |= 1 << (7 - (_bitLength % 8));
      }
      _bitLength++;
    }
  }

  Uint8List toBytes(int targetLength) {
    final out = Uint8List(targetLength);
    out.setRange(0, _bytes.length, _bytes);
    return out;
  }
}

final Uint8List _gfExp = _buildGfExp();
final Uint8List _gfLog = _buildGfLog(_gfExp);

Uint8List _buildGfExp() {
  final exp = Uint8List(512);
  var value = 1;
  for (var i = 0; i < 255; i++) {
    exp[i] = value;
    exp[i + 255] = value;
    value <<= 1;
    if (value >= 256) {
      value ^= 0x11D;
    }
  }
  exp[510] = exp[0];
  exp[511] = exp[1];
  return exp;
}

Uint8List _buildGfLog(Uint8List exp) {
  final log = Uint8List(256);
  for (var i = 0; i < 255; i++) {
    log[exp[i]] = i;
  }
  return log;
}

int _gfMul(int a, int b) {
  if (a == 0 || b == 0) return 0;
  return _gfExp[_gfLog[a] + _gfLog[b]];
}

Uint8List _rsGenerator(int degree) {
  var poly = Uint8List.fromList([1]);
  for (var i = 0; i < degree; i++) {
    final next = Uint8List(poly.length + 1);
    final root = _gfExp[i];
    for (var j = 0; j < poly.length; j++) {
      next[j] ^= poly[j];
      next[j + 1] ^= _gfMul(poly[j], root);
    }
    poly = next;
  }
  return poly;
}

Uint8List _rsRemainder(Uint8List data, Uint8List generator) {
  final degree = generator.length - 1;
  final rem = Uint8List(degree);
  for (final byte in data) {
    final factor = byte ^ rem[0];
    for (var j = 0; j < degree - 1; j++) {
      rem[j] = rem[j + 1];
    }
    rem[degree - 1] = 0;
    if (factor != 0) {
      for (var j = 0; j < degree; j++) {
        rem[j] ^= _gfMul(generator[j + 1], factor);
      }
    }
  }
  return rem;
}

void _setFunction(
  Uint8List modules,
  Uint8List isFunction,
  int size,
  int row,
  int col,
  bool dark,
) {
  if (row < 0 || row >= size || col < 0 || col >= size) return;
  final index = row * size + col;
  modules[index] = dark ? 1 : 0;
  isFunction[index] = 1;
}

void _placeFunctionPatterns(
  int version,
  int size,
  Uint8List modules,
  Uint8List isFunction,
) {
  // Three 7×7 finder patterns plus 1-module light separators.
  void drawFinder(int top, int left) {
    for (var dr = -1; dr <= 7; dr++) {
      for (var dc = -1; dc <= 7; dc++) {
        final r = top + dr;
        final c = left + dc;
        final inBounds = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6;
        final isBorder = dr == 0 || dr == 6 || dc == 0 || dc == 6;
        final isCenter = dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4;
        _setFunction(
          modules,
          isFunction,
          size,
          r,
          c,
          inBounds && (isBorder || isCenter),
        );
      }
    }
  }

  drawFinder(0, 0);
  drawFinder(0, size - 7);
  drawFinder(size - 7, 0);

  // Alignment patterns (5×5), skipping those overlapping the three finders.
  final centers = _alignmentCenters[version - 1];
  for (var i = 0; i < centers.length; i++) {
    for (var j = 0; j < centers.length; j++) {
      final isTopLeft = i == 0 && j == 0;
      final isTopRight = i == 0 && j == centers.length - 1;
      final isBottomLeft = i == centers.length - 1 && j == 0;
      if (isTopLeft || isTopRight || isBottomLeft) continue;
      final cr = centers[i];
      final cc = centers[j];
      for (var dr = -2; dr <= 2; dr++) {
        for (var dc = -2; dc <= 2; dc++) {
          final dist = dr.abs() > dc.abs() ? dr.abs() : dc.abs();
          _setFunction(modules, isFunction, size, cr + dr, cc + dc, dist != 1);
        }
      }
    }
  }

  // Timing patterns on row 6 and column 6.
  for (var i = 8; i < size - 8; i++) {
    final dark = i.isEven;
    if (isFunction[6 * size + i] == 0) {
      _setFunction(modules, isFunction, size, 6, i, dark);
    }
    if (isFunction[i * size + 6] == 0) {
      _setFunction(modules, isFunction, size, i, 6, dark);
    }
  }

  // Reserve format info strips (actual bits written per candidate mask).
  for (var i = 0; i <= 8; i++) {
    if (i != 6) {
      _setFunction(modules, isFunction, size, 8, i, false);
      _setFunction(modules, isFunction, size, i, 8, false);
    }
  }
  for (var i = 0; i < 8; i++) {
    _setFunction(modules, isFunction, size, 8, size - 1 - i, false);
    if (i < 7) {
      _setFunction(modules, isFunction, size, size - 1 - i, 8, false);
    }
  }

  // Always-dark module at (4*version + 9, 8).
  _setFunction(modules, isFunction, size, 4 * version + 9, 8, true);

  // Reserve version info areas for Versions 7–10.
  if (version >= 7) {
    for (var i = 0; i < 6; i++) {
      for (var j = 0; j < 3; j++) {
        _setFunction(modules, isFunction, size, size - 11 + j, i, false);
        _setFunction(modules, isFunction, size, i, size - 11 + j, false);
      }
    }
  }
}

void _placeDataBits(
  int size,
  Uint8List codewords,
  Uint8List modules,
  Uint8List isFunction,
) {
  final totalBits = codewords.length * 8;
  var bitIndex = 0;
  var upward = true;

  for (var right = size - 1; right >= 1; right -= 2) {
    if (right == 6) {
      right = 5;
    }
    for (var step = 0; step < size; step++) {
      final row = upward ? (size - 1 - step) : step;
      for (var delta = 0; delta < 2; delta++) {
        final col = right - delta;
        final cell = row * size + col;
        if (isFunction[cell] != 0) continue;
        var dark = 0;
        if (bitIndex < totalBits) {
          final byte = codewords[bitIndex >> 3];
          dark = (byte >> (7 - (bitIndex & 7))) & 1;
          bitIndex++;
        }
        modules[cell] = dark;
      }
    }
    upward = !upward;
  }
}

bool _maskBit(int mask, int r, int c) => switch (mask) {
  0 => (r + c) % 2 == 0,
  1 => r % 2 == 0,
  2 => c % 3 == 0,
  3 => (r + c) % 3 == 0,
  4 => ((r ~/ 2) + (c ~/ 3)) % 2 == 0,
  5 => ((r * c) % 2) + ((r * c) % 3) == 0,
  6 => (((r * c) % 2) + ((r * c) % 3)) % 2 == 0,
  7 => (((r + c) % 2) + ((r * c) % 3)) % 2 == 0,
  _ => false,
};

void _writeFormatInfo(
  int size,
  int mask,
  QrEccLevel eccLevel,
  Uint8List modules,
) {
  // ISO/IEC 18004 Table 12: ECC Level M = 00 (0), ECC Level H = 10 (2).
  final eccIndicator = eccLevel == QrEccLevel.high ? 0x02 : 0x00;
  final data = (eccIndicator << 3) | (mask & 0x07);
  var rem = data << 10;
  for (var bit = 14; bit >= 10; bit--) {
    if ((rem & (1 << bit)) != 0) {
      rem ^= 0x537 << (bit - 10);
    }
  }
  final bits = ((data << 10) | rem) ^ 0x5412;

  int bitAt(int pos) => (bits >> pos) & 1;

  // Copy 1: around top-left finder (bit 14 at (8,0) down to bit 0 at (0,8)).
  modules[8 * size + 0] = bitAt(14);
  modules[8 * size + 1] = bitAt(13);
  modules[8 * size + 2] = bitAt(12);
  modules[8 * size + 3] = bitAt(11);
  modules[8 * size + 4] = bitAt(10);
  modules[8 * size + 5] = bitAt(9);
  modules[8 * size + 7] = bitAt(8);
  modules[8 * size + 8] = bitAt(7);
  modules[7 * size + 8] = bitAt(6);
  modules[5 * size + 8] = bitAt(5);
  modules[4 * size + 8] = bitAt(4);
  modules[3 * size + 8] = bitAt(3);
  modules[2 * size + 8] = bitAt(2);
  modules[1 * size + 8] = bitAt(1);
  modules[0 * size + 8] = bitAt(0);

  // Copy 2: bottom-left column 8 (bits 14..8) and top-right row 8 (bits 7..0).
  for (var i = 0; i < 7; i++) {
    modules[(size - 1 - i) * size + 8] = bitAt(14 - i);
  }
  for (var i = 0; i < 8; i++) {
    modules[8 * size + (size - 8 + i)] = bitAt(7 - i);
  }
}

void _writeVersionInfo(int version, int size, Uint8List modules) {
  var rem = version << 12;
  for (var bit = 17; bit >= 12; bit--) {
    if ((rem & (1 << bit)) != 0) {
      rem ^= 0x1F25 << (bit - 12);
    }
  }
  final bits = (version << 12) | rem;
  for (var i = 0; i < 18; i++) {
    final bit = (bits >> i) & 1;
    final a = size - 11 + (i % 3);
    final b = i ~/ 3;
    modules[a * size + b] = bit;
    modules[b * size + a] = bit;
  }
}

int _penaltyScore(int size, Uint8List modules) {
  var penalty = 0;

  // Rule 1: 5+ consecutive modules of the same color in rows and columns.
  for (var r = 0; r < size; r++) {
    var rowColor = -1;
    var rowRun = 0;
    var colColor = -1;
    var colRun = 0;
    for (var c = 0; c < size; c++) {
      final rc = modules[r * size + c];
      if (rc == rowColor) {
        rowRun++;
      } else {
        if (rowRun >= 5) penalty += 3 + (rowRun - 5);
        rowColor = rc;
        rowRun = 1;
      }

      final cc = modules[c * size + r];
      if (cc == colColor) {
        colRun++;
      } else {
        if (colRun >= 5) penalty += 3 + (colRun - 5);
        colColor = cc;
        colRun = 1;
      }
    }
    if (rowRun >= 5) penalty += 3 + (rowRun - 5);
    if (colRun >= 5) penalty += 3 + (colRun - 5);
  }

  // Rule 2: 2×2 blocks of the same color.
  for (var r = 0; r < size - 1; r++) {
    for (var c = 0; c < size - 1; c++) {
      final color = modules[r * size + c];
      if (color == modules[r * size + c + 1] &&
          color == modules[(r + 1) * size + c] &&
          color == modules[(r + 1) * size + c + 1]) {
        penalty += 3;
      }
    }
  }

  // Rule 3: Finder-like 1:1:3:1:1 patterns bordered by four light modules.
  for (var r = 0; r < size; r++) {
    for (var c = 0; c <= size - 11; c++) {
      if (_matchesFinderLikeRow(modules, size, r, c)) penalty += 40;
      if (_matchesFinderLikeCol(modules, size, c, r)) penalty += 40;
    }
  }

  // Rule 4: Deviation from 50% dark modules in 5% increments.
  var darkCount = 0;
  final total = size * size;
  for (var i = 0; i < total; i++) {
    darkCount += modules[i];
  }
  final steps = ((darkCount * 20 - total * 10).abs()) ~/ total;
  penalty += steps * 10;

  return penalty;
}

bool _matchesFinderLikeRow(Uint8List m, int size, int r, int c) {
  final base = r * size + c;
  // 10111010000
  final left =
      m[base] == 1 &&
      m[base + 1] == 0 &&
      m[base + 2] == 1 &&
      m[base + 3] == 1 &&
      m[base + 4] == 1 &&
      m[base + 5] == 0 &&
      m[base + 6] == 1 &&
      m[base + 7] == 0 &&
      m[base + 8] == 0 &&
      m[base + 9] == 0 &&
      m[base + 10] == 0;
  if (left) return true;
  // 00001011101
  return m[base] == 0 &&
      m[base + 1] == 0 &&
      m[base + 2] == 0 &&
      m[base + 3] == 0 &&
      m[base + 4] == 1 &&
      m[base + 5] == 0 &&
      m[base + 6] == 1 &&
      m[base + 7] == 1 &&
      m[base + 8] == 1 &&
      m[base + 9] == 0 &&
      m[base + 10] == 1;
}

bool _matchesFinderLikeCol(Uint8List m, int size, int r, int c) {
  int at(int offset) => m[(r + offset) * size + c];
  final top =
      at(0) == 1 &&
      at(1) == 0 &&
      at(2) == 1 &&
      at(3) == 1 &&
      at(4) == 1 &&
      at(5) == 0 &&
      at(6) == 1 &&
      at(7) == 0 &&
      at(8) == 0 &&
      at(9) == 0 &&
      at(10) == 0;
  if (top) return true;
  return at(0) == 0 &&
      at(1) == 0 &&
      at(2) == 0 &&
      at(3) == 0 &&
      at(4) == 1 &&
      at(5) == 0 &&
      at(6) == 1 &&
      at(7) == 1 &&
      at(8) == 1 &&
      at(9) == 0 &&
      at(10) == 1;
}
