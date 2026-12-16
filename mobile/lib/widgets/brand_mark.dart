import 'package:flutter/material.dart';

/// Marque AngeValencia : monogramme AV dans un médaillon orange.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 56});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFF9A52), Color(0xFFE85F17)],
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFE85F17).withValues(alpha: 0.22),
            blurRadius: size * 0.22,
            offset: Offset(0, size * 0.07),
          ),
        ],
      ),
      child: CustomPaint(painter: _MonogramPainter()),
    ),
  );
}

class _MonogramPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final border =
        Paint()
          ..color = const Color(0xFFFFF7F0).withValues(alpha: 0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.width * 0.025;
    canvas.drawCircle(size.center(Offset.zero), size.width * 0.405, border);

    final painter = TextPainter(
      text: TextSpan(
        text: 'AV',
        style: TextStyle(
          color: const Color(0xFFFFFAF5),
          fontFamily: 'serif',
          fontSize: size.width * 0.37,
          fontWeight: FontWeight.w700,
          letterSpacing: -size.width * 0.035,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: size.width * 0.78);
    painter.paint(
      canvas,
      Offset(
        (size.width - painter.width) / 2,
        (size.height - painter.height) / 2 + size.height * 0.015,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
