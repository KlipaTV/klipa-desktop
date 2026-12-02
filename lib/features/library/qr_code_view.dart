import 'package:flutter/material.dart';

import '../../core/qr_matrix.dart';

/// Renders a [QrMatrix] with a standard four-module white quiet zone and
/// pixel-crisp dark modules for reliable scanning from desktop screens.
class QrCodeView extends StatelessWidget {
  const QrCodeView({
    required this.matrix,
    required this.semanticsLabel,
    this.size = 196,
    super.key,
  });

  static const int quietZoneModules = 4;

  final QrMatrix matrix;
  final String semanticsLabel;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticsLabel,
    image: true,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _QrCodePainter(matrix: matrix),
          isComplex: true,
          willChange: false,
        ),
      ),
    ),
  );
}

final class _QrCodePainter extends CustomPainter {
  const _QrCodePainter({required this.matrix});

  final QrMatrix matrix;

  @override
  void paint(Canvas canvas, Size size) {
    final backgroundPaint = Paint()..color = Colors.white;
    canvas.drawRect(Offset.zero & size, backgroundPaint);

    final totalModules = matrix.size + QrCodeView.quietZoneModules * 2;
    final side = size.shortestSide;
    final offsetX = (size.width - side) / 2;
    final offsetY = (size.height - side) / 2;
    final moduleSize = side / totalModules;

    final darkPaint = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;

    for (var row = 0; row < matrix.size; row++) {
      final top = offsetY + (row + QrCodeView.quietZoneModules) * moduleSize;
      final bottom =
          offsetY + (row + QrCodeView.quietZoneModules + 1) * moduleSize;
      for (var col = 0; col < matrix.size; col++) {
        if (!matrix.isDark(row, col)) continue;
        final left = offsetX + (col + QrCodeView.quietZoneModules) * moduleSize;
        final right =
            offsetX + (col + QrCodeView.quietZoneModules + 1) * moduleSize;
        canvas.drawRect(Rect.fromLTRB(left, top, right, bottom), darkPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrCodePainter oldDelegate) =>
      !identical(oldDelegate.matrix, matrix);
}
