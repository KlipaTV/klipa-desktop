import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:klipa_player_windows/core/qr_matrix.dart';

int _expectedFormatBits(int mask) {
  final data = mask & 0x07; // ECC Level M = 00
  var rem = data << 10;
  for (var bit = 14; bit >= 10; bit--) {
    if ((rem & (1 << bit)) != 0) {
      rem ^= 0x537 << (bit - 10);
    }
  }
  return ((data << 10) | rem) ^ 0x5412;
}

void main() {
  group('QrMatrix', () {
    test('selects exact Byte-mode ECC-M version boundaries 1..10', () {
      const boundaries = <(int, int)>[
        (0, 1),
        (14, 1),
        (15, 2),
        (26, 2),
        (27, 3),
        (42, 3),
        (43, 4),
        (62, 4),
        (63, 5),
        (84, 5),
        (85, 6),
        (106, 6),
        (107, 7),
        (122, 7),
        (123, 8),
        (152, 8),
        (153, 9),
        (180, 9),
        (181, 10),
        (213, 10),
      ];
      for (final (len, expectedVersion) in boundaries) {
        final matrix = QrMatrix.encode('a' * len);
        expect(matrix.version, expectedVersion, reason: 'len=$len');
        expect(matrix.size, 17 + 4 * expectedVersion);
      }
      expect(() => QrMatrix.encodeBytes(Uint8List(214)), throwsArgumentError);
    });

    test('encodes Klipa Connect 84-byte pairing URL into Version 5 (37x37)', () {
      const sample =
          'https://klipa.tv/p/sync#code=123-456&key=_-0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcde';
      expect(utf8.encode(sample).length, 84);

      final matrix = QrMatrix.encode(sample);
      expect(matrix.version, 5);
      expect(matrix.size, 37);
      expect(matrix.maskPattern, inInclusiveRange(0, 7));

      // Finder patterns at all three corners.
      void expectFinder(int top, int left) {
        for (var dr = 0; dr < 7; dr++) {
          for (var dc = 0; dc < 7; dc++) {
            final isBorder = dr == 0 || dr == 6 || dc == 0 || dc == 6;
            final isCenter = dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4;
            expect(matrix.isDark(top + dr, left + dc), isBorder || isCenter);
          }
        }
      }

      expectFinder(0, 0);
      expectFinder(0, matrix.size - 7);
      expectFinder(matrix.size - 7, 0);

      // Timing patterns on row 6 and column 6.
      for (var i = 8; i < matrix.size - 8; i++) {
        expect(matrix.isDark(6, i), i.isEven);
        expect(matrix.isDark(i, 6), i.isEven);
      }

      // Always-dark module at (4*version + 9, 8).
      expect(matrix.isDark(4 * matrix.version + 9, 8), isTrue);

      // Both format-info copies match ISO/IEC 18004 ECC-M BCH(15,5) XOR 0x5412.
      final expectedFormat = _expectedFormatBits(matrix.maskPattern);
      int readBit(int r, int c) => matrix.isDark(r, c) ? 1 : 0;
      final copy1Coords = <(int, int)>[
        (8, 0),
        (8, 1),
        (8, 2),
        (8, 3),
        (8, 4),
        (8, 5),
        (8, 7),
        (8, 8),
        (7, 8),
        (5, 8),
        (4, 8),
        (3, 8),
        (2, 8),
        (1, 8),
        (0, 8),
      ];
      var copy1 = 0;
      for (final (r, c) in copy1Coords) {
        copy1 = (copy1 << 1) | readBit(r, c);
      }
      expect(copy1, expectedFormat);

      var copy2 = 0;
      for (var i = 0; i < 7; i++) {
        copy2 = (copy2 << 1) | readBit(matrix.size - 1 - i, 8);
      }
      for (var i = 0; i < 8; i++) {
        copy2 = (copy2 << 1) | readBit(8, matrix.size - 8 + i);
      }
      expect(copy2, expectedFormat);
    });

    test(
      'writes Version 7 ISO version-info codeword 0x07C94 in both blocks',
      () {
        final matrix = QrMatrix.encode('v' * 120);
        expect(matrix.version, 7);
        expect(matrix.size, 45);

        var bottomLeft = 0;
        var topRight = 0;
        for (var i = 0; i < 18; i++) {
          final a = matrix.size - 11 + (i % 3);
          final b = i ~/ 3;
          if (matrix.isDark(a, b)) bottomLeft |= 1 << i;
          if (matrix.isDark(b, a)) topRight |= 1 << i;
        }
        expect(bottomLeft, 0x07C94);
        expect(topRight, 0x07C94);
      },
    );

    test('counts UTF-8 byte length and guards coordinate bounds', () {
      // Five 3-byte UTF-8 chars = 15 bytes -> Version 2, not Version 1.
      final matrix = QrMatrix.encode('€€€€€');
      expect(matrix.version, 2);
      expect(() => matrix.isDark(-1, 0), throwsRangeError);
      expect(() => matrix.isDark(0, matrix.size), throwsRangeError);
    });
  });
}
