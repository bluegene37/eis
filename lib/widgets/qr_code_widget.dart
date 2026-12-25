// Gene - Dec, 25, 2026: pure-Flutter CustomPainter QR code widget backed by qr_matrix_encoder.dart
import 'package:material_ui/material_ui.dart';
import '../core/bir/qr_matrix_encoder.dart';

class QrCodeWidget extends StatelessWidget {
  final String data;
  final double size;
  final Color foregroundColor;
  final Color backgroundColor;
  final String semanticLabel;

  const QrCodeWidget({
    super.key,
    required this.data,
    this.size = 148,
    this.foregroundColor = const Color(0xFF0F172A),
    this.backgroundColor = Colors.white,
    this.semanticLabel = 'BIR EIS verification QR code',
  });

  @override
  Widget build(BuildContext context) {
    final matrix = encodeQrCode(data);
    return Semantics(
      image: true,
      label: semanticLabel,
      child: Container(
        width: size,
        height: size,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFCBD5E1)),
        ),
        child: CustomPaint(
          painter: _QrCodePainter(
            matrix: matrix,
            foregroundColor: foregroundColor,
            backgroundColor: backgroundColor,
          ),
        ),
      ),
    );
  }
}

class _QrCodePainter extends CustomPainter {
  final QrMatrix matrix;
  final Color foregroundColor;
  final Color backgroundColor;

  const _QrCodePainter({
    required this.matrix,
    required this.foregroundColor,
    required this.backgroundColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = backgroundColor;
    canvas.drawRect(Offset.zero & size, bgPaint);

    const quiet = 2;
    final total = matrix.size + quiet * 2;
    final moduleSize = size.shortestSide / total;
    final fgPaint = Paint()
      ..color = foregroundColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = false;

    for (var r = 0; r < matrix.size; r++) {
      for (var c = 0; c < matrix.size; c++) {
        if (!matrix.modules[r][c]) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            (c + quiet) * moduleSize,
            (r + quiet) * moduleSize,
            moduleSize + 0.15,
            moduleSize + 0.15,
          ),
          fgPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrCodePainter oldDelegate) =>
      oldDelegate.matrix.version != matrix.version ||
      oldDelegate.matrix.size != matrix.size ||
      oldDelegate.foregroundColor != foregroundColor ||
      oldDelegate.backgroundColor != backgroundColor;
}
