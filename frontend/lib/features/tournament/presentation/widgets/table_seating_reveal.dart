import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:monte/core/theme/app_theme.dart';
import 'package:monte/core/util/format.dart';
import 'package:monte/features/tournament/domain/pre_tournament.dart';

/// "Your table": the player and their opponents, best career net first, seated
/// one at a time — a new player every [interval] — so the room is read as it
/// fills, not as a wall of text.
class TableSeatingReveal extends StatefulWidget {
  const TableSeatingReveal({
    super.key,
    required this.entries,
    required this.onContinue,
    this.interval = const Duration(seconds: 3),
  });

  /// In reveal order (already sorted best to worst).
  final List<SeatingEntry> entries;
  final VoidCallback onContinue;

  /// The pause before each next player is seated.
  final Duration interval;

  @override
  State<TableSeatingReveal> createState() => _TableSeatingRevealState();
}

class _TableSeatingRevealState extends State<TableSeatingReveal> {
  late int _seated = widget.entries.isEmpty ? 0 : 1; // first is immediate
  Timer? _timer;

  bool get _done => _seated >= widget.entries.length;

  @override
  void initState() {
    super.initState();
    if (!_done) {
      _timer = Timer.periodic(widget.interval, (t) {
        if (!mounted) return;
        setState(() => _seated++);
        if (_done) t.cancel();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _skip() {
    _timer?.cancel();
    setState(() => _seated = widget.entries.length);
  }

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.black.withValues(alpha: 0.88),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Container(
          margin: const EdgeInsets.all(16),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF0a0a0a),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.gold, width: 1.5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'YOUR TABLE',
                style: TextStyle(
                  color: AppTheme.gold,
                  fontSize: 12,
                  letterSpacing: 2,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Ranked by career net · '
                '${_seated.clamp(0, widget.entries.length)} of '
                '${widget.entries.length} seated',
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (var i = 0; i < widget.entries.length; i++)
                      i < _seated
                          ? _SeatRow(
                              key: ValueKey('seat-$i'),
                              entry: widget.entries[i],
                            )
                          : _EmptySeat(key: ValueKey('empty-$i'), seat: i + 1),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (!_done)
                    TextButton(onPressed: _skip, child: const Text('Skip')),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _done ? widget.onContinue : null,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: Text('Continue'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String _money(int v, {bool signed = false}) {
  if (v < 0) return '-\$${formatChips(-v)}';
  return '${signed && v > 0 ? '+' : ''}\$${formatChips(v)}';
}

class _EmptySeat extends StatelessWidget {
  const _EmptySeat({super.key, required this.seat});
  final int seat;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: Align(
      alignment: Alignment.centerLeft,
      child: Text(
        'Seat $seat — open',
        style: const TextStyle(color: Colors.white24, fontSize: 13),
      ),
    ),
  );
}

/// One seated player. Slides and fades in once, when it first appears.
class _SeatRow extends StatelessWidget {
  const _SeatRow({super.key, required this.entry});
  final SeatingEntry entry;

  @override
  Widget build(BuildContext context) {
    final c = entry.career;
    final nameColor = entry.isHuman ? AppTheme.gold : Colors.white;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - t)),
          child: child,
        ),
      ),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(
                c == null ? '—' : '#${c.rank}',
                style: TextStyle(
                  color: c == null ? Colors.white30 : AppTheme.gold,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (entry.isFavorite)
              const Padding(
                padding: EdgeInsets.only(right: 4),
                child: Icon(Icons.star, size: 14, color: AppTheme.gold),
              ),
            Expanded(
              child: Text(
                entry.isHuman ? '${entry.name} (you)' : entry.name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: nameColor,
                  fontSize: 14,
                  fontWeight: entry.isHuman ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ),
            if (c != null && c.wins > 0) ...[
              const Icon(Icons.emoji_events, size: 15, color: AppTheme.gold),
              const SizedBox(width: 2),
              Text(
                '×${c.wins}',
                style: const TextStyle(
                  color: AppTheme.gold,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 12),
            ],
            if (c == null)
              const Text(
                'no results yet',
                style: TextStyle(color: Colors.white30, fontSize: 12),
              )
            else
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    'won ${_money(c.won)}',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  Text(
                    'net ${_money(c.net, signed: true)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.net < 0
                          ? const Color(0xFFE57373)
                          : c.net > 0
                          ? const Color(0xFF81C784)
                          : Colors.white70,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
