import 'package:flutter/material.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/util/format.dart';
import 'package:monte/features/tournament/domain/tournament_chronicle.dart';

/// Renders a replayed hand factually: a roster of who saw the flop (position,
/// cards, stack in big blinds), each street's board and action, and who won
/// what at the end. No commentary or analysis — just what happened.
class FeatureHandView extends StatelessWidget {
  const FeatureHandView({
    super.key,
    required this.hand,
    required this.bigBlind,
  });

  final HandReplay hand;
  final int bigBlind;

  int get _bb => hand.bigBlind > 0 ? hand.bigBlind : bigBlind;

  @override
  Widget build(BuildContext context) {
    final gold = Theme.of(context).colorScheme.primary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PotHeader(pot: hand.pot, bigBlind: _bb, gold: gold),
        const SizedBox(height: 6),

        // Who saw the flop.
        for (final seat in hand.seats)
          _RosterRow(seat: seat, bigBlind: _bb, gold: gold),

        // Street by street: what happened, nothing more.
        for (final street in hand.streets)
          _StreetBlock(street: street, bigBlind: _bb, gold: gold),

        // Who won what.
        const SizedBox(height: 10),
        _ResultLine(hand: hand, gold: gold),
      ],
    );
  }
}

/// The plain result: who won, and how much. A multiway pot can have more than
/// one real winner (a side pot taken outright by whoever put in more money),
/// so every winning seat is listed, not just the single biggest one.
class _ResultLine extends StatelessWidget {
  const _ResultLine({required this.hand, required this.gold});

  final HandReplay hand;
  final Color gold;

  @override
  Widget build(BuildContext context) {
    final winners = hand.seats.where((s) => s.won).toList();
    if (winners.isEmpty) return const SizedBox.shrink();
    final text = winners
        .map((s) {
          final rank = s.finalRank?.label;
          return '${s.name} wins ${formatChips(s.net)}'
              '${rank != null ? ' ($rank)' : ''}';
        })
        .join('  ·  ');
    return Text(
      text,
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: gold),
    );
  }
}

/// The pot the hand was played for, in chips and big blinds.
class _PotHeader extends StatelessWidget {
  const _PotHeader({
    required this.pot,
    required this.bigBlind,
    required this.gold,
  });

  final int pot;
  final int bigBlind;
  final Color gold;

  @override
  Widget build(BuildContext context) => Text(
    '${formatChipsWithBb(pot, bigBlind)} pot',
    style: TextStyle(color: gold, fontSize: 12, fontWeight: FontWeight.bold),
  );
}

/// One player in the roster: position badge, name, cards, stack in BB.
class _RosterRow extends StatelessWidget {
  const _RosterRow({
    required this.seat,
    required this.bigBlind,
    required this.gold,
  });

  final ReplaySeat seat;
  final int bigBlind;
  final Color gold;

  @override
  Widget build(BuildContext context) {
    final stack = seat.stackBb(bigBlind);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        children: [
          _PositionBadge(label: seat.position.label),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              seat.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: seat.won ? FontWeight.bold : FontWeight.normal,
                color: seat.won ? gold : Colors.white,
              ),
            ),
          ),
          for (final c in seat.cards) MiniCard(code: c),
          const SizedBox(width: 8),
          SizedBox(
            width: 46,
            child: Text(
              '${stack.round()}bb',
              textAlign: TextAlign.right,
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}

/// The short position badge (BTN, CO, BB…).
class _PositionBadge extends StatelessWidget {
  const _PositionBadge({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    width: 34,
    padding: const EdgeInsets.symmetric(vertical: 1),
    decoration: BoxDecoration(
      color: Colors.white10,
      borderRadius: BorderRadius.circular(3),
    ),
    child: Text(
      label,
      textAlign: TextAlign.center,
      style: const TextStyle(
        color: Colors.white70,
        fontSize: 9,
        fontWeight: FontWeight.bold,
        letterSpacing: 0.5,
      ),
    ),
  );
}

/// One street: the board as it stood, the action in a single line, then Bart.
class _StreetBlock extends StatelessWidget {
  const _StreetBlock({
    required this.street,
    required this.bigBlind,
    required this.gold,
  });

  final ReplayStreet street;
  final int bigBlind;
  final Color gold;

  @override
  Widget build(BuildContext context) {
    final action = _actionLine(street, bigBlind);

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                street.name.toUpperCase(),
                style: TextStyle(
                  color: gold.withValues(alpha: 0.75),
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(width: 6),
              for (final c in street.boardAfter) MiniCard(code: c),
              const Spacer(),
              Text(
                'pot ${_bb(street.potAfter, bigBlind)}',
                style: const TextStyle(color: Colors.white38, fontSize: 10),
              ),
            ],
          ),
          if (action != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                action,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.25,
                  color: Colors.white70,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Condenses the street's action into one readable sentence, with sizes in
  /// big blinds: "Ann raises to 2.5bb, Chen calls, Bob folds".
  static String? _actionLine(ReplayStreet street, int bigBlind) {
    if (street.actions.isEmpty) return null;
    final parts = [
      for (final a in street.actions) _describe(a, bigBlind),
    ];
    return parts.join(', ');
  }

  static String _describe(ReplayAction a, int bigBlind) => switch (a.type) {
    ActionType.fold => '${a.name} folds',
    ActionType.check => '${a.name} checks',
    ActionType.call => '${a.name} calls',
    ActionType.bet => '${a.name} bets ${_chipsAndPot(a)}',
    ActionType.raise => '${a.name} raises to ${_chipsAndPot(a)}',
    ActionType.allIn => '${a.name} is all in for ${_chipsAndPot(a)}',
  };

  /// Actual chips wagered, with the pot-relative size in parentheses — a raw
  /// bb count reads fine on the flop, where the pot is still close to the
  /// blinds, but by the turn or river the pot has grown well past what a bb
  /// count alone conveys, so what a size *meant* (half pot, pot-sized, an
  /// overbet) has to be stated rather than left for the reader to compute.
  static String _chipsAndPot(ReplayAction a) =>
      '${formatChips(a.amount)} (${_potSizeWord(a.potFraction)})';

  static String _potSizeWord(double potFraction) {
    if (potFraction <= 0) return 'a token amount';
    if (potFraction < 0.34) return 'about a third pot';
    if (potFraction < 0.55) return 'about half pot';
    if (potFraction < 0.8) return 'about two-thirds pot';
    if (potFraction <= 1.1) return 'pot-sized';
    return 'an overbet';
  }

  static String _bb(int chips, int bigBlind) {
    if (bigBlind <= 0) return formatChips(chips);
    final v = chips / bigBlind;
    return v >= 10
        ? '${v.round()}bb'
        : '${v.toStringAsFixed(1).replaceAll('.0', '')}bb';
  }
}

/// A small suit-coloured card chip, e.g. A♥, for inline use in recap text.
class MiniCard extends StatelessWidget {
  const MiniCard({super.key, required this.code});

  /// A card code such as `"Ah"` or `"Ts"`.
  final String code;

  @override
  Widget build(BuildContext context) {
    if (code.length < 2) return const SizedBox.shrink();
    final rank = code.substring(0, code.length - 1);
    final (sym, red) = switch (code[code.length - 1].toLowerCase()) {
      'h' => ('♥', true),
      'd' => ('♦', true),
      's' => ('♠', false),
      _ => ('♣', false),
    };
    return Container(
      margin: const EdgeInsets.only(left: 3),
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        '$rank$sym',
        style: TextStyle(
          color: red ? Colors.red.shade700 : Colors.black,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
