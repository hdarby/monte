import 'package:material_ui/material_ui.dart';
import 'package:monte/core/theme/app_theme.dart';
import 'package:monte/core/util/format.dart';

/// Shown from a seat's stack-history button — a player's own chip count,
/// level by level, against the field's average stack over the same stretch.
///
/// The bars (average stack) and the line (this seat) share one y-axis: both
/// are the same unit (chips), so this is one measure for two series, not the
/// two-different-scales case a dual-axis chart would wrongly suggest.
class StackHistoryDialog extends StatelessWidget {
  const StackHistoryDialog({
    super.key,
    required this.seatName,
    required this.levels,
    required this.seatStacks,
    required this.averageStacks,
  });

  final String seatName;

  /// The level number behind each point (index-aligned with the two series).
  final List<int> levels;
  final List<int> seatStacks;
  final List<int> averageStacks;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('$seatName\'s stack vs. average'),
      content: SizedBox(
        width: 360,
        height: 280,
        child: levels.length < 2
            ? const Center(
                child: Text(
                  'Not enough history yet — more hands needed.',
                  textAlign: TextAlign.center,
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const _Legend(),
                  const SizedBox(height: 12),
                  Expanded(
                    child: CustomPaint(
                      size: Size.infinite,
                      painter: _StackHistoryPainter(
                        levels: levels,
                        seatStacks: seatStacks,
                        averageStacks: averageStacks,
                      ),
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// Two swatches naming the series — a legend is mandatory at 2+ series so
/// identity never rests on color alone for anyone who can't distinguish gold
/// from gray.
class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: const [
      _LegendEntry(color: AppTheme.gold, label: 'This player', isLine: true),
      SizedBox(width: 18),
      _LegendEntry(
        color: _StackHistoryPainter.barColor,
        label: 'Field average',
      ),
    ],
  );
}

class _LegendEntry extends StatelessWidget {
  const _LegendEntry({
    required this.color,
    required this.label,
    this.isLine = false,
  });
  final Color color;
  final String label;
  final bool isLine;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      SizedBox(
        width: 14,
        height: 14,
        child: isLine
            ? CustomPaint(painter: _LegendLinePainter(color))
            : DecoratedBox(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
      ),
      const SizedBox(width: 6),
      Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
    ],
  );
}

class _LegendLinePainter extends CustomPainter {
  _LegendLinePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Bars for the field average, a line for this seat, on one shared y-scale.
class _StackHistoryPainter extends CustomPainter {
  _StackHistoryPainter({
    required this.levels,
    required this.seatStacks,
    required this.averageStacks,
  });

  final List<int> levels;
  final List<int> seatStacks;
  final List<int> averageStacks;

  static const barColor = Color(0xFF5B7A68); // muted sage, off the felt green
  static const gridColor = Colors.white24;
  static const labelStyle = TextStyle(color: Colors.white54, fontSize: 9);

  @override
  void paint(Canvas canvas, Size size) {
    final n = levels.length;
    const leftAxisWidth = 44.0;
    const bottomAxisHeight = 16.0;
    final plotWidth = size.width - leftAxisWidth;
    final plotHeight = size.height - bottomAxisHeight;
    if (plotWidth <= 0 || plotHeight <= 0) return;

    final maxValue = [
      ...seatStacks,
      ...averageStacks,
    ].fold<int>(0, (m, v) => v > m ? v : m).clamp(1, 1 << 62);

    double yFor(int value) => plotHeight - (value / maxValue) * plotHeight;

    // Gridlines + y labels at 0/half/max — recessive, never competing with
    // the data marks for attention.
    for (final frac in [0.0, 0.5, 1.0]) {
      final y = plotHeight - plotHeight * frac;
      canvas.drawLine(
        Offset(leftAxisWidth, y),
        Offset(size.width, y),
        Paint()
          ..color = gridColor
          ..strokeWidth = 1,
      );
      final label = formatChips((maxValue * frac).round());
      final tp = TextPainter(
        text: TextSpan(text: label, style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(leftAxisWidth - 6 - tp.width, y - tp.height / 2));
    }

    // Bars: the field average, one per level, with a 2px surface gap between
    // adjacent bars so they read as discrete values, not a filled area.
    final slot = plotWidth / n;
    final barWidth = (slot - 2).clamp(1.0, slot);
    final barPaint = Paint()..color = barColor;
    for (var i = 0; i < n; i++) {
      final x = leftAxisWidth + i * slot + (slot - barWidth) / 2;
      final y = yFor(averageStacks[i]);
      final rect = Rect.fromLTRB(x, y, x + barWidth, plotHeight);
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          rect,
          topLeft: const Radius.circular(2),
          topRight: const Radius.circular(2),
        ),
        barPaint,
      );
    }

    // Line: this seat's own stack, centred in each level's slot — a thin,
    // rounded-cap line kept visually dominant (gold, the app's one accent
    // colour) over the neutral bars underneath it.
    final linePaint = Paint()
      ..color = AppTheme.gold
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    for (var i = 0; i < n; i++) {
      final x = leftAxisWidth + i * slot + slot / 2;
      final y = yFor(seatStacks[i]);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, linePaint);
    // A 2px surface ring around each point where the line crosses a bar, so
    // the mark stays legible instead of blending into the fill under it.
    final dotFill = Paint()..color = AppTheme.gold;
    final dotRing = Paint()
      ..color = AppTheme.surface
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (var i = 0; i < n; i++) {
      final x = leftAxisWidth + i * slot + slot / 2;
      final y = yFor(seatStacks[i]);
      canvas.drawCircle(Offset(x, y), 3, dotFill);
      canvas.drawCircle(Offset(x, y), 3, dotRing);
    }

    // X labels: level numbers, thinned out so they never overlap.
    final maxLabels = (plotWidth / 36).floor().clamp(2, n);
    final step = (n / maxLabels).ceil().clamp(1, n);
    for (var i = 0; i < n; i += step) {
      final x = leftAxisWidth + i * slot + slot / 2;
      final tp = TextPainter(
        text: TextSpan(text: 'L${levels[i]}', style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x - tp.width / 2, plotHeight + 2));
    }
  }

  @override
  bool shouldRepaint(covariant _StackHistoryPainter oldDelegate) =>
      oldDelegate.levels != levels ||
      oldDelegate.seatStacks != seatStacks ||
      oldDelegate.averageStacks != averageStacks;
}
