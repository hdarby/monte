import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:monte/core/theme/app_theme.dart';

/// A procedural table surface: the rail and the felt fill, both drawn from
/// one shape so they can never show a seam between them, plus the texture a
/// flat `BoxDecoration` can't give — a woven weave, fine fabric speckle, a
/// soft directional sheen, and a vignette toward the rail. No image asset
/// involved, so it scales to any table size/aspect with no stretching.
///
/// Owns its own clipping rather than relying on a separate `ClipRRect`
/// around it: the rail (an outer/inner `RRect` pair) and the felt (the
/// inner `RRect` alone) are computed once from the same [size] and
/// [railWidth], so there is exactly one source of truth for where one ends
/// and the other begins — a widget-level clip computed independently was
/// what let a hairline of the scaffold behind show through at the corners.
class FeltTexture extends StatelessWidget {
  const FeltTexture({
    super.key,
    this.isFinalTable = false,
    this.seed = 1,
    this.railWidth = 10,
  });

  final bool isFinalTable;

  /// Varies the speckle/weave pattern without changing the look's
  /// character — two tables on screen at once (a feature-table cutaway,
  /// say) don't have to share the exact same fleck placement.
  final int seed;

  /// Must match whatever border width the old `BoxDecoration.border` used
  /// to draw, so the rail reads the same thickness as before.
  final double railWidth;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.infinite,
    painter: _FeltPainter(
      isFinalTable: isFinalTable,
      seed: seed,
      railWidth: railWidth,
    ),
  );
}

class _FeltPainter extends CustomPainter {
  _FeltPainter({
    required this.isFinalTable,
    required this.seed,
    required this.railWidth,
  });

  final bool isFinalTable;
  final int seed;
  final double railWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final outer = RRect.fromRectAndRadius(rect, const Radius.circular(180));
    final inner = outer.deflate(railWidth);

    canvas.save();
    canvas.clipRRect(outer);
    _paintRail(canvas, rect, outer, inner);
    canvas.save();
    canvas.clipRRect(inner);
    _paintFelt(canvas, inner);
    canvas.restore();
    canvas.restore();
  }

  /// The rail as a single ring (`outer` minus `inner`), lit from the same
  /// upper-left direction as the felt's own sheen (`AppTheme.railBevel*`) —
  /// a highlight near the upper-left edge and a shadow near the
  /// lower-right is the standard cheat for a beveled/rounded edge reading
  /// as 3D without actually modelling its curvature.
  void _paintRail(Canvas canvas, Rect rect, RRect outer, RRect inner) {
    final base = isFinalTable ? AppTheme.finalTableEdge : AppTheme.feltEdge;
    final railPaint = Paint()
      ..shader = LinearGradient(
        begin: AppTheme.railBevelBegin,
        end: AppTheme.railBevelEnd,
        colors: [
          Color.lerp(base, Colors.white, isFinalTable ? 0.14 : 0.18)!,
          base,
          Color.lerp(base, Colors.black, 0.30)!,
        ],
        stops: AppTheme.railBevelStops,
      ).createShader(rect);
    canvas.drawDRRect(outer, inner, railPaint);

    // Sells the rail as sitting *above* the felt, not just a differently
    // coloured ring flush with it: a soft shadow the rail casts down onto
    // the felt on the side away from the light, and a thin catch-light on
    // the felt's edge on the side facing it. A single hairline stroke read
    // as a seam/groove (recessed) rather than a lip with real height; a
    // wider gradient that fades out is what an actual cast shadow looks
    // like, and the opposing highlight is the other half of that same
    // physical story — a raised edge both blocks light on one side and
    // catches it on the other.
    final shadowWidth = inner.width * 0.05;
    canvas.drawRRect(
      inner.deflate(shadowWidth / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = shadowWidth
        ..shader = LinearGradient(
          begin: AppTheme.railBevelBegin,
          end: AppTheme.railBevelEnd,
          colors: [
            Colors.white.withValues(alpha: 0.08),
            Colors.transparent,
            Colors.black.withValues(alpha: 0.22),
          ],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(inner.outerRect),
    );
  }

  void _paintFelt(Canvas canvas, RRect innerShape) {
    final rect = innerShape.outerRect;
    final center = rect.center;

    // Base: the same two-tone radial read the flat gradient already gave,
    // kept as the foundation everything else layers on top of.
    final baseColors = isFinalTable
        ? const [AppTheme.finalTableFelt, AppTheme.finalTableFelt]
        : const [AppTheme.felt, AppTheme.feltDark];
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: baseColors,
          radius: 0.9,
        ).createShader(rect),
    );

    // Weave: a regular cross-hatch underneath the random speckle —
    // structure rather than noise, which is what actually reads as woven
    // cloth instead of dust. Bumped up from a near-invisible 0.05 — it was
    // *too* restrained to actually register as a pattern.
    final weave = Paint()
      ..strokeWidth = 1
      ..color = Colors.black.withValues(alpha: 0.09);
    const spacing = 7.0;
    final span = rect.width + rect.height;
    for (var o = -rect.height; o < span; o += spacing) {
      canvas.drawLine(
        Offset(rect.left + o, rect.top),
        Offset(rect.left + o - rect.height, rect.bottom),
        weave,
      );
      canvas.drawLine(
        Offset(rect.left + o, rect.top),
        Offset(rect.left + o + rect.height, rect.bottom),
        weave,
      );
    }

    // Speckle: short, low-opacity flecks at random angles — a woven fabric
    // reads as a direction-varying texture, never a flat tint, which a
    // uniform dot pattern would still look like from a normal viewing
    // distance.
    final rng = Random(seed);
    final speckle = Paint()
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    final fleckCount = (rect.width * rect.height / 900).round().clamp(
      200,
      3000,
    );
    for (var i = 0; i < fleckCount; i++) {
      final p = Offset(
        rect.left + rng.nextDouble() * rect.width,
        rect.top + rng.nextDouble() * rect.height,
      );
      final dx = (p.dx - center.dx) / (rect.width / 2);
      final dy = (p.dy - center.dy) / (rect.height / 2);
      if (dx * dx + dy * dy > 1.0) continue;
      final angle = rng.nextDouble() * pi;
      final len = 2.0 + rng.nextDouble() * 3.0;
      final offset = Offset(cos(angle), sin(angle)) * len;
      final lighter = rng.nextBool();
      speckle.color = (lighter ? Colors.white : Colors.black).withValues(
        alpha: 0.035 + rng.nextDouble() * 0.045,
      );
      canvas.drawLine(p - offset, p + offset, speckle);
    }

    // Sheen: a soft highlight near the top, just slightly off true vertical
    // — a light hung above the table, not glowing uniformly from the
    // surface itself, and not coming from a hard diagonal either. Same axis
    // as `AppTheme.railBevelBegin`, so the felt and the rail it sits inside
    // agree on where the light actually is.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0.0, -0.75),
          radius: 1.1,
          colors: [Colors.white.withValues(alpha: 0.10), Colors.transparent],
        ).createShader(rect),
    );

    // Vignette: darkens toward the rail so the centre (where the action and
    // the board sit) stays the visual focus.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          radius: 0.95,
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.35)],
          stops: const [0.7, 1.0],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _FeltPainter oldDelegate) =>
      oldDelegate.isFinalTable != isFinalTable ||
      oldDelegate.seed != seed ||
      oldDelegate.railWidth != railWidth;
}
