import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/presentation/money_format.dart';
import 'package:monte/core/theme/app_theme.dart';
import 'package:monte/features/table/domain/table_snapshot.dart';

/// The bottom control strip: betting actions on the human's turn, otherwise a
/// status line or the "next hand" controls. Reports intents via callbacks.
class ActionBar extends StatefulWidget {
  const ActionBar({
    super.key,
    required this.snapshot,
    required this.onAction,
    required this.onNewGame,
    required this.onNextHand,
    this.onShowPreviousHand,
    this.showEndOfHandButtons = true,
    this.scale = 1.0,
  });

  final TableSnapshot snapshot;

  /// Shrinks the bar's controls a little as the table fills up — the same
  /// idea as `TableScreen._seatScale`, just gentler: seats are read-only and
  /// can shrink aggressively, but these are tap targets, so this stays much
  /// closer to 1.0 than the seats do. Lets the bar track the felt's own
  /// crowding instead of staying the one fixed-size thing on a screen where
  /// everything else adapts.
  final double scale;
  final ValueChanged<GameAction> onAction;
  final VoidCallback onNewGame;
  final VoidCallback onNextHand;

  /// Whether "New Game"/"Deal Next Hand" appear once a hand ends. Off for a
  /// tournament table, which auto-advances to the next hand on its own —
  /// both buttons were wired to a no-op there, but still showed up and
  /// invited a tap that did nothing.
  final bool showEndOfHandButtons;

  /// Shows the previous hand's replay. Null hides the button.
  final VoidCallback? onShowPreviousHand;

  @override
  State<ActionBar> createState() => _ActionBarState();
}

class _ActionBarState extends State<ActionBar> {
  double? _raiseTo;
  double get scale => widget.scale;

  @override
  Widget build(BuildContext context) {
    final snap = widget.snapshot;

    final content = snap.isHandOver
        ? _endOfHandControls()
        : (snap.actionContext == null
              ? _waiting()
              : _actions(snap.actionContext!));

    final deadline = snap.actionContext?.turnDeadline;
    if (widget.onShowPreviousHand == null && deadline == null) return content;
    // Pinned to the bar's own top edge rather than sitting in the button
    // row — deliberately away from Fold/Check/Raise so neither can ever be
    // mis-tapped mid-decision.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        content,
        if (widget.onShowPreviousHand != null)
          Positioned(
            left: 12,
            top: -14,
            child: _PreviousHandButton(onTap: widget.onShowPreviousHand!),
          ),
        if (deadline != null)
          Positioned(
            right: 12,
            top: -14,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _TimeBankBadge(
                  remaining:
                      snap.actionContext!.timeBankRemaining ?? Duration.zero,
                ),
                const SizedBox(width: 6),
                _ShotClockBadge(
                  deadline: deadline,
                  turnDuration:
                      snap.actionContext!.turnDuration ??
                      const Duration(seconds: 18),
                  paused: snap.actionContext!.turnClockPaused,
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _actions(ActionContext ctx) {
    final money = MoneyScope.of(context);
    final canRaise = ctx.canRaise;
    final min = ctx.minRaiseTo.toDouble();
    final max = ctx.maxRaiseTo.toDouble();
    // Every displayed amount is chip-aligned: at a 100/100 level you can bet
    // 100, never 33. Snapping here (not just in the engine) means the number on
    // screen is the number that gets wagered.
    final raiseTo = canRaise ? ctx.snapRaise(_raiseTo ?? min).toDouble() : min;
    final isBet = ctx.currentBet == 0;

    return _bar(
      children: [
        // Always the same raise-controls layout, whether or not raising is
        // actually legal right now (e.g. facing an all-in with nothing left
        // to raise) — dimmed and inert rather than swapped for a single
        // short "Your move" line, which used to change this bar's height
        // depending on the spot and resize the whole table with it.
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    canRaise
                        ? '${isBet ? 'Bet' : 'Raise to'}: '
                              '${money.format(raiseTo.round())}'
                        : 'No raise available',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: canRaise ? AppTheme.gold : Colors.white38,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Pot ${money.format(widget.snapshot.pot)}',
                    style: const TextStyle(fontSize: 13, color: Colors.white54),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  _PresetChip(
                    scale: scale,
                    enabled: canRaise,
                    label: '¼ Pot',
                    onTap: () => _setFraction(ctx, 0.25),
                  ),
                  _PresetChip(
                    scale: scale,
                    enabled: canRaise,
                    label: '⅓ Pot',
                    onTap: () => _setFraction(ctx, 1.0 / 3.0),
                  ),
                  _PresetChip(
                    scale: scale,
                    enabled: canRaise,
                    label: '½ Pot',
                    onTap: () => _setFraction(ctx, 0.5),
                  ),
                  _PresetChip(
                    scale: scale,
                    enabled: canRaise,
                    label: '¾ Pot',
                    onTap: () => _setFraction(ctx, 0.75),
                  ),
                  _PresetChip(
                    scale: scale,
                    enabled: canRaise,
                    label: 'Pot',
                    onTap: () => _setFraction(ctx, 1.0),
                  ),
                  _PresetChip(
                    scale: scale,
                    enabled: canRaise,
                    label: '1.5x Pot',
                    onTap: () => _setFraction(ctx, 1.5),
                  ),
                  _PresetChip(
                    scale: scale,
                    enabled: canRaise,
                    label: '2x Pot',
                    onTap: () => _setFraction(ctx, 2.0),
                  ),
                  _PresetChip(
                    scale: scale,
                    enabled: canRaise,
                    label: 'All-In',
                    accent: true,
                    onTap: () => _setRaiseTo(ctx, max),
                  ),
                ],
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: AppTheme.gold,
                  overlayColor: AppTheme.gold.withValues(alpha: 0.2),
                  // A glossy orb rather than the flat default disc — same
                  // top-lit-surface language as the buttons and chips, just
                  // spherical instead of beveled.
                  thumbShape: const _GlossyThumbShape(),
                ),
                child: Slider(
                  value: raiseTo.toDouble(),
                  min: min,
                  max: max,
                  // Discrete stops so dragging can only land on a legal,
                  // chip-aligned amount.
                  divisions: ctx.raiseSteps,
                  onChanged: canRaise && max > min
                      ? (v) => setState(
                          () => _raiseTo = ctx.snapRaise(v).toDouble(),
                        )
                      : null,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        _ActionButton(
          scale: scale,
          label: 'Fold',
          color: const Color(0xFFC0392B),
          // Folding when checking is free gives away nothing but information
          // — there's no bet to get away from, so it's never the right move.
          enabled: !ctx.canCheck,
          onPressed: ctx.canCheck ? null : () => _send(const GameAction.fold()),
        ),
        const SizedBox(width: 12),
        _ActionButton(
          scale: scale,
          label: ctx.canCheck
              ? 'Check'
              : 'Call ${money.format(ctx.callAmount)}',
          color: const Color(0xFF27AE60),
          enabled: true,
          onPressed: () => _send(
            ctx.canCheck ? const GameAction.check() : const GameAction.call(),
          ),
        ),
        const SizedBox(width: 12),
        _ActionButton(
          scale: scale,
          // Reflect the selected amount on the button itself.
          label: canRaise
              ? '${isBet ? 'Bet' : 'Raise to'} ${money.format(raiseTo.round())}'
              : (isBet ? 'Bet' : 'Raise'),
          color: AppTheme.gold,
          foreground: Colors.black,
          enabled: canRaise,
          onPressed: canRaise
              ? () {
                  final amount = raiseTo.round();
                  _send(
                    isBet ? GameAction.bet(amount) : GameAction.raise(amount),
                  );
                }
              : null,
        ),
      ],
    );
  }

  Widget _endOfHandControls() {
    return _bar(
      children: [
        const Expanded(
          child: Text(
            'Hand complete',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
        if (widget.showEndOfHandButtons) ...[
          _ActionButton(
            scale: scale,
            label: 'New Game',
            color: const Color(0xFF4A6572),
            enabled: true,
            onPressed: widget.onNewGame,
          ),
          const SizedBox(width: 12),
          _ActionButton(
            scale: scale,
            label: 'Deal Next Hand',
            color: AppTheme.gold,
            foreground: Colors.black,
            enabled: true,
            onPressed: widget.onNextHand,
          ),
        ],
      ],
    );
  }

  /// Keeps the same Fold/Check/Raise button row on screen — disabled, not
  /// gone — while it's not the human's turn. This used to drop straight to
  /// a single short status line with no buttons at all, which shrank the
  /// bar back down to a fraction of its height on every fold/check; since
  /// the felt above it is `Expanded` and this bar isn't, that bar-height
  /// change was exactly what made the whole table visibly resize between
  /// hands instead of holding one fixed size.
  Widget _waiting() => _bar(
    children: [
      const Expanded(
        child: Row(
          children: [
            _WaitingChip(),
            SizedBox(width: 12),
            Text('Waiting for opponents…', style: TextStyle(fontSize: 15)),
          ],
        ),
      ),
      const SizedBox(width: 16),
      _ActionButton(
        scale: scale,
        label: 'Fold',
        color: const Color(0xFFC0392B),
        enabled: false,
        onPressed: null,
      ),
      const SizedBox(width: 12),
      _ActionButton(
        scale: scale,
        label: 'Check',
        color: const Color(0xFF27AE60),
        enabled: false,
        onPressed: null,
      ),
      const SizedBox(width: 12),
      _ActionButton(
        scale: scale,
        label: 'Raise',
        color: AppTheme.gold,
        foreground: Colors.black,
        enabled: false,
        onPressed: null,
      ),
    ],
  );

  Widget _bar({required List<Widget> children}) => Container(
    padding: EdgeInsets.symmetric(horizontal: 20 * scale, vertical: 8 * scale),
    decoration: BoxDecoration(
      // A pure value gradient — lighter toward the top, darker toward the
      // bottom — rather than blending in the rail's warm brown. Mixing
      // `surface` (a cool green-based dark) with `feltEdge` (warm brown)
      // produced a muddy, undefined hue that was neither a clean dark panel
      // nor a convincing wood tone. Staying in `surface`'s own family keeps
      // it neutral and lets the gold top border carry all the warmth.
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.lerp(AppTheme.surface, Colors.white, 0.06)!,
          AppTheme.surface,
          Color.lerp(AppTheme.surface, Colors.black, 0.35)!,
        ],
        stops: const [0.0, 0.5, 1.0],
      ),
      border: Border(
        top: BorderSide(color: AppTheme.gold.withValues(alpha: 0.22)),
      ),
      boxShadow: const [
        BoxShadow(color: Colors.black45, blurRadius: 10, offset: Offset(0, -3)),
      ],
    ),
    // A shared floor under every state's content height — `_actions` (the
    // tallest, with its raise controls), `_waiting`, and
    // `_endOfHandControls` all go through this one `_bar`, and a Row alone
    // sizes itself to whatever's shortest. Forcing a minimum here, rather
    // than matching the tallest content in each shorter state by hand, is
    // what actually guarantees this bar — and therefore the felt above it,
    // which absorbs whatever this bar doesn't take — never changes size
    // between one state and another.
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: 122 * scale),
      child: Row(children: children),
    ),
  );

  /// Sets the raise target to a fraction of the pot above the current bet,
  /// clamped to the legal range.
  void _setFraction(ActionContext ctx, double fraction) {
    final target = ctx.currentBet + widget.snapshot.pot * fraction;
    _setRaiseTo(ctx, target);
  }

  void _setRaiseTo(ActionContext ctx, double target) {
    setState(() => _raiseTo = ctx.snapRaise(target).toDouble());
  }

  void _send(GameAction action) {
    setState(() => _raiseTo = null);
    widget.onAction(action);
  }
}

/// A compact bet-sizing preset (¼/½/¾/full pot, All-in).
/// A glossy gold orb for the raise slider's thumb, replacing the default
/// flat disc — a small radial highlight offset toward the upper-left reads
/// as a lit sphere, the same "lit surface" treatment the buttons and chips
/// use, just applied to a circular mark instead of a beveled rectangle.
class _GlossyThumbShape extends SliderComponentShape {
  const _GlossyThumbShape();
  final double radius = 10;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size.fromRadius(radius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    canvas.drawCircle(
      center + const Offset(0, 1.5),
      radius,
      Paint()..color = Colors.black.withValues(alpha: 0.35),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          // Same near-overhead, slight-angle-from-north light as the rail
          // and felt (`AppTheme.railBevelBegin`).
          center: const Alignment(0.0, -0.6),
          radius: 1.0,
          colors: [
            Color.lerp(AppTheme.gold, Colors.white, 0.55)!,
            AppTheme.gold,
            Color.lerp(AppTheme.gold, Colors.black, 0.25)!,
          ],
          stops: const [0.0, 0.5, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.label,
    required this.onTap,
    this.accent = false,
    this.scale = 1.0,
    this.enabled = true,
  });

  final String label;
  final VoidCallback onTap;
  final bool accent;
  final double scale;

  /// False when no raise is legal right now (e.g. facing an all-in with
  /// nothing left to raise) — the chip stays on screen, dimmed and inert,
  /// rather than disappearing and changing the bar's height.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(8));
    // The accent chip gets the same shared bevel as the rail and the main
    // buttons — the plain chip has no solid base colour to bevel (it's a
    // translucent frosted surface, a deliberately different material, not
    // another lit one), so only its highlight/shadow *positions* are
    // unified via the shared stops, not its intensity.
    final base = accent ? AppTheme.chip.withValues(alpha: 0.85) : null;
    final gradientColors = base != null
        ? AppTheme.railBevel(base)
        : [
            Colors.white.withValues(alpha: 0.12),
            Colors.white.withValues(alpha: 0.08),
            Colors.white.withValues(alpha: 0.05),
          ];

    return Opacity(
      opacity: enabled ? 1.0 : 0.4,
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: enabled ? onTap : null,
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: AppTheme.railBevelBegin,
                end: AppTheme.railBevelEnd,
                colors: gradientColors,
                stops: AppTheme.railBevelStops,
              ),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 14 * scale,
                vertical: 5 * scale,
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13 * scale,
                  fontWeight: FontWeight.w700,
                  color: accent ? Colors.white : Colors.white70,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A betting button with a vivid enabled state and an obviously-greyed disabled
/// state, so the player can always tell what's available.
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.color,
    required this.enabled,
    required this.onPressed,
    this.foreground = Colors.white,
    this.scale = 1.0,
  });

  final String label;
  final Color color;
  final bool enabled;
  final VoidCallback? onPressed;
  final Color foreground;
  final double scale;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(10));
    final disabledColor = const Color(0xFF2A332C);
    // The same bevel the rail uses (`AppTheme.railBevel`), not its own
    // lighten/darken amounts — every "top-lit" surface agreeing on exactly
    // how strong that light is, is what was missing before. Disabled stays
    // genuinely flat: the greyed-out state has to read as inert, not as
    // another lit surface.
    final fillColor = enabled ? color : disabledColor;
    final gradientColors = enabled
        ? AppTheme.railBevel(fillColor)
        : [fillColor, fillColor, fillColor];

    return SizedBox(
      height: 44 * scale,
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: enabled ? onPressed : null,
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: AppTheme.railBevelBegin,
                end: AppTheme.railBevelEnd,
                colors: gradientColors,
                stops: AppTheme.railBevelStops,
              ),
              boxShadow: enabled
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.35),
                        blurRadius: 4,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 26 * scale),
              alignment: Alignment.center,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 16 * scale,
                  fontWeight: FontWeight.w700,
                  color: enabled ? foreground : Colors.white24,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small "show me the last hand" affordance, tucked into the action bar's
/// own top-left corner so it reads as a permanent utility rather than one of
/// the in-hand decision buttons.
class _PreviousHandButton extends StatelessWidget {
  const _PreviousHandButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF2A332C),
      shape: const CircleBorder(side: BorderSide(color: Colors.white24)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: const Padding(
          padding: EdgeInsets.all(6),
          child: Icon(Icons.history, size: 16, color: Colors.white70),
        ),
      ),
    );
  }
}

/// A separate, static readout of the session's remaining time-bank seconds
/// (see `DecisionClock`) — kept apart from the countdown ring rather than
/// stacked on top of it, so the "how much time do I have left to draw on if
/// I go over" number doesn't compete with the "how much time is left on this
/// decision" ring for the same small piece of visual space. Only draws when
/// there's a shot clock to show it next to at all; empty once the bank is
/// spent (a bank of zero has nothing left to communicate).
class _TimeBankBadge extends StatelessWidget {
  const _TimeBankBadge({required this.remaining});
  final Duration remaining;

  @override
  Widget build(BuildContext context) {
    if (remaining <= Duration.zero) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '+${remaining.inSeconds}s bank',
        style: const TextStyle(
          color: Colors.white54,
          fontSize: 9,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// The per-decision shot clock: a ring that empties from full toward
/// [deadline] (see `DecisionClock`), turning red for the final five seconds.
/// [deadline] is an absolute time, so this extrapolates directly from
/// `DateTime.now()` — no "received at" baseline needed the way
/// `LevelClockBadge` needs one for its relative value.
///
/// While the table is paused, the controller also republishes [deadline]
/// shifted forward in lockstep with paused wall-clock time (see
/// `TournamentController._tickTurnClock`), but that alone still lets this
/// widget's own once-a-second ticker repaint against a live `DateTime.now()`
/// in between publishes — visibly (if briefly) counting down before the next
/// shift lands. [paused] stops that outright: the ticker itself pauses, and
/// the ring freezes at whatever it showed the instant pause began.
///
/// Auto-acting on expiry is the repository/controller's job, not this
/// widget's — it only ever displays.
class _ShotClockBadge extends StatefulWidget {
  const _ShotClockBadge({
    required this.deadline,
    required this.turnDuration,
    this.paused = false,
  });

  final DateTime deadline;
  final Duration turnDuration;
  final bool paused;

  @override
  State<_ShotClockBadge> createState() => _ShotClockBadgeState();
}

class _ShotClockBadgeState extends State<_ShotClockBadge> {
  Timer? _ticker;
  Duration? _frozenRemaining;

  @override
  void initState() {
    super.initState();
    _startTicker();
  }

  @override
  void didUpdateWidget(_ShotClockBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.paused && !oldWidget.paused) {
      _frozenRemaining = _liveRemaining();
      _ticker?.cancel();
      _ticker = null;
    } else if (!widget.paused && oldWidget.paused) {
      _frozenRemaining = null;
      _startTicker();
    }
  }

  void _startTicker() {
    if (widget.paused) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Duration _liveRemaining() {
    final remaining = widget.deadline.difference(DateTime.now());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  @override
  Widget build(BuildContext context) {
    final clamped = widget.paused
        ? (_frozenRemaining ?? _liveRemaining())
        : _liveRemaining();
    final totalMs = widget.turnDuration.inMilliseconds <= 0
        ? 1
        : widget.turnDuration.inMilliseconds;
    final value = (clamped.inMilliseconds / totalMs).clamp(0.0, 1.0);
    final lowTime = clamped.inSeconds < 5;
    final ringColor = lowTime ? Colors.red.shade400 : AppTheme.gold;

    return SizedBox(
      width: 40,
      height: 40,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.black.withValues(alpha: 0.55),
            ),
          ),
          SizedBox(
            width: 32,
            height: 32,
            child: CircularProgressIndicator(
              value: value,
              strokeWidth: 3.5,
              backgroundColor: Colors.white24,
              valueColor: AlwaysStoppedAnimation(ringColor),
            ),
          ),
        ],
      ),
    );
  }
}

/// A small poker chip that gently rocks and pulses in place of a generic
/// spinner — shown in the action bar whenever it isn't the human's turn, so
/// even the "nothing to do yet" state carries the table's own visual language.
class _WaitingChip extends StatefulWidget {
  const _WaitingChip();

  @override
  State<_WaitingChip> createState() => _WaitingChipState();
}

class _WaitingChipState extends State<_WaitingChip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;
        return Transform.rotate(
          angle: (t - 0.5) * 0.5,
          child: Transform.scale(scale: 0.85 + t * 0.25, child: child),
        );
      },
      child: Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: AppTheme.chip,
          border: Border.all(color: Colors.white, width: 2),
        ),
      ),
    );
  }
}
