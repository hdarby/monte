import 'package:material_ui/material_ui.dart';

/// A small triangular marker for a seat still "on the hook" in the stand-up
/// side game — the same casino-button visual language as the round dealer
/// button (ivory face, dark rim, gold inner accent), but triangular so it's
/// never mistaken for the dealer button at a glance, even at the same size.
class StandUpBadge extends StatelessWidget {
  const StandUpBadge({super.key, this.size = 26});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: CustomPaint(painter: _TrianglePainter()),
  );
}

class _TrianglePainter extends CustomPainter {
  static const _ivory = Color(0xFFF5EEDC);
  static const _ivoryShade = Color(0xFFD9CFB4);
  static const _rim = Color(0xFF20140A);
  static const _gold = Color(0xFFC79A3B);

  Path _triangle(Size size, double inset) => Path()
    ..moveTo(size.width / 2, inset)
    ..lineTo(size.width - inset, size.height - inset)
    ..lineTo(inset, size.height - inset)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final outer = _triangle(size, size.width * 0.04);

    canvas.drawShadow(outer, Colors.black54, 2, false);

    final fill = Paint()
      ..shader = const RadialGradient(
        center: Alignment(0.0, -0.5),
        radius: 1.1,
        colors: [Colors.white, _ivory, _ivoryShade],
        stops: [0.0, 0.55, 1.0],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(outer, fill);

    canvas.drawPath(
      outer,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * 0.09
        ..strokeJoin = StrokeJoin.round
        ..color = _rim,
    );

    // Inner gold accent triangle, echoing the dealer button's inner ring.
    final inner = _triangle(size, size.width * 0.3);
    canvas.drawPath(
      inner,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * 0.05
        ..strokeJoin = StrokeJoin.round
        ..color = _gold,
    );
  }

  @override
  bool shouldRepaint(covariant _TrianglePainter oldDelegate) => false;
}
