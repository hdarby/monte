import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:monte/core/theme/app_theme.dart';
import 'package:monte/features/table/presentation/widgets/playing_card_widget.dart';

/// A full-screen scrim shown once at the start of a fresh tournament, over
/// an already-dealt-and-waiting first hand, until the player taps through.
/// The banner zooms in with an elastic overshoot and reveals letter by
/// letter, with a shuffling deck of cards animating above it.
class ShuffleUpBanner extends StatefulWidget {
  const ShuffleUpBanner({super.key, required this.onOk});
  final VoidCallback onOk;

  @override
  State<ShuffleUpBanner> createState() => _ShuffleUpBannerState();
}

class _ShuffleUpBannerState extends State<ShuffleUpBanner>
    with TickerProviderStateMixin {
  static const _text = 'Shuffle Up and Deal!';

  // One-shot: drives the zoom-in pop and the letter-by-letter reveal.
  late final AnimationController _entrance = AnimationController(
    duration: const Duration(milliseconds: 1400),
    vsync: this,
  )..forward();

  late final Animation<double> _zoom = CurvedAnimation(
    parent: _entrance,
    curve: const Interval(0.0, 0.55, curve: Curves.elasticOut),
  );

  @override
  void dispose() {
    _entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.black.withValues(alpha: 0.88),
    child: Center(
      child: AnimatedBuilder(
        animation: _zoom,
        builder: (context, child) =>
            Transform.scale(scale: 0.4 + 0.6 * _zoom.value, child: child),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _ShufflingDeck(),
            const SizedBox(height: 24),
            AnimatedBuilder(
              animation: _entrance,
              builder: (context, _) => Wrap(
                alignment: WrapAlignment.center,
                children: [for (var i = 0; i < _text.length; i++) _letter(i)],
              ),
            ),
            const SizedBox(height: 28),
            FilledButton(
              onPressed: widget.onOk,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 24, vertical: 4),
                child: Text('OK'),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// One character of the banner: revealed (fade + slight rise) on its own
  /// slice of [_entrance]'s timeline, staggered across all the letters.
  Widget _letter(int i) {
    final n = _text.length;
    final start = 0.15 + 0.75 * (i / n);
    final end = (start + 0.25).clamp(0.0, 1.0);
    final reveal = Interval(
      start,
      end,
      curve: Curves.easeOut,
    ).transform(_entrance.value);
    final ch = _text[i];
    return Opacity(
      opacity: reveal,
      child: Transform.translate(
        offset: Offset(0, (1 - reveal) * 10),
        child: Text(
          ch == ' ' ? ' ' : ch,
          style: const TextStyle(
            color: AppTheme.gold,
            fontSize: 28,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

/// A small deck of face-down cards riffling back and forth, in place of the
/// text's old continuous color-cycling — a shuffle reads as a shuffle
/// whether or not the player is looking right at it, which a flashing hue
/// on the words themselves never quite did.
class _ShufflingDeck extends StatefulWidget {
  const _ShufflingDeck();

  @override
  State<_ShufflingDeck> createState() => _ShufflingDeckState();
}

class _ShufflingDeckState extends State<_ShufflingDeck>
    with SingleTickerProviderStateMixin {
  static const _cardWidth = 44.0;
  static const _count = 7;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _cardWidth * 2.6,
      height: _cardWidth * 1.4 * 1.3,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => Stack(
          alignment: Alignment.center,
          children: [
            for (var i = 0; i < _count; i++) _card(i, _controller.value),
          ],
        ),
      ),
    );
  }

  /// Two interleaved packets riffling into each other: even-indexed cards
  /// arc out from the left, odd-indexed from the right, each looping on its
  /// own phase offset so the deck never looks like it has fully settled.
  Widget _card(int i, double t) {
    final fromLeft = i.isEven;
    final phase = (t + i * 0.09) % 1.0;
    final arc = math.sin(phase * math.pi * 2);
    final dx = (fromLeft ? -1 : 1) * (16 + 12 * arc);
    final dy = -8 * arc.abs();
    final angle = (fromLeft ? -1 : 1) * 0.12 * arc;
    return Transform.translate(
      offset: Offset(dx, dy),
      child: Transform.rotate(
        angle: angle,
        child: const PlayingCardWidget(faceDown: true, width: _cardWidth),
      ),
    );
  }
}
