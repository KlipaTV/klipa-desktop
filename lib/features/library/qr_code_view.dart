import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/app_theme.dart';
import '../../core/qr_matrix.dart';

/// Renders a branded [QrMatrix] with rounded finder eyes, circular data dots,
/// a four-module white quiet zone, and (for ECC Level H codes) the official
/// Klipa `k.` mark centered inside a spotless cutout.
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
  Widget build(BuildContext context) {
    final showLogo = matrix.eccLevel == QrEccLevel.high;
    final logoSize = size * 0.21;
    return Semantics(
      label: semanticsLabel,
      image: true,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox.square(
              dimension: size,
              child: CustomPaint(
                painter: _QrCodePainter(matrix: matrix, clearCenter: showLogo),
                isComplex: true,
                willChange: false,
              ),
            ),
            if (showLogo)
              ExcludeSemantics(
                child: Container(
                  width: logoSize,
                  height: logoSize,
                  padding: EdgeInsets.all(logoSize * 0.08),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(logoSize * 0.28),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(logoSize * 0.22),
                    child: Image.asset(
                      'assets/branding/logo_mark.png',
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.medium,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

final class _QrCodePainter extends CustomPainter {
  const _QrCodePainter({required this.matrix, required this.clearCenter});

  final QrMatrix matrix;
  final bool clearCenter;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);

    final totalModules = matrix.size + QrCodeView.quietZoneModules * 2;
    final side = size.shortestSide;
    final offsetX = (size.width - side) / 2;
    final offsetY = (size.height - side) / 2;
    final m = side / totalModules;

    final darkPaint = Paint()
      ..color = KlipaColors.ink
      ..isAntiAlias = true;
    final lightPaint = Paint()
      ..color = Colors.white
      ..isAntiAlias = true;

    final holeModules = clearCenter
        ? (() {
            var h = math.max(7, (matrix.size * 0.21).floor());
            if (h.isEven) h += 1;
            return h;
          })()
        : 0;
    final holeStart = (matrix.size - holeModules) ~/ 2;
    final holeEnd = holeStart + holeModules - 1;

    bool inFinder(int r, int c) =>
        (r < 7 && c < 7) ||
        (r < 7 && c >= matrix.size - 7) ||
        (r >= matrix.size - 7 && c < 7);

    bool inHole(int r, int c) =>
        clearCenter &&
        r >= holeStart &&
        r <= holeEnd &&
        c >= holeStart &&
        c <= holeEnd;

    final dotRadius = m * 0.42;
    for (var row = 0; row < matrix.size; row++) {
      final cy = offsetY + (row + QrCodeView.quietZoneModules + 0.5) * m;
      for (var col = 0; col < matrix.size; col++) {
        if (!matrix.isDark(row, col)) continue;
        if (inFinder(row, col) || inHole(row, col)) continue;
        final cx = offsetX + (col + QrCodeView.quietZoneModules + 0.5) * m;
        canvas.drawCircle(Offset(cx, cy), dotRadius, darkPaint);
      }
    }

    // Three sleek rounded finder eyes matching Klipa's broadcast geometry.
    void drawFinder(int top, int left) {
      final x = offsetX + (left + QrCodeView.quietZoneModules) * m;
      final y = offsetY + (top + QrCodeView.quietZoneModules) * m;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, 7 * m, 7 * m),
          Radius.circular(1.65 * m),
        ),
        darkPaint,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x + m, y + m, 5 * m, 5 * m),
          Radius.circular(1.0 * m),
        ),
        lightPaint,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x + 2 * m, y + 2 * m, 3 * m, 3 * m),
          Radius.circular(0.75 * m),
        ),
        darkPaint,
      );
    }

    drawFinder(0, 0);
    drawFinder(0, matrix.size - 7);
    drawFinder(matrix.size - 7, 0);
  }

  @override
  bool shouldRepaint(covariant _QrCodePainter oldDelegate) =>
      !identical(oldDelegate.matrix, matrix) ||
      oldDelegate.clearCenter != clearCenter;
}
