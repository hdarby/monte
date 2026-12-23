import 'package:flutter_test/flutter_test.dart';
import 'dart:math';

import 'package:monte/core/domain/ai/trigger_observer.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/player.dart';
import 'package:monte/core/domain/hand_history.dart';
import 'package:monte/features/tournament/data/replay_builder.dart';
import 'package:monte/features/tournament/domain/chronicle/hand_narrator.dart';

/// Proves the `ReplayBuilder`/`HandNarrator` commentary pipeline works on a
/// hand the *engine* actually dealt, not on hand-built fixtures: real
/// positions, real action, real board. `HandNarrator` is unit-tested against
/// constructed replays; this covers the `ReplayBuilder` reconstruction in
/// between, which is where the fiddly bits (positions from the button,
/// per-street pots, fold streets) live.
void main() {
  test('a signature move survives the replay rebuild into recap text', () {
    final players = [
      Player(id: 'p0', name: 'Ana', stack: 10000),
      Player(id: 'p1', name: 'Ben', stack: 10000),
    ];
    final game = PokerGame(
      players: players,
      smallBlind: 50,
      bigBlind: 100,
      deck: Deck(random: Random(9)),
    )..startHand();

    final actions = <ActionRecord>[];
    void act(GameAction a) {
      final p = game.currentPlayer!;
      actions.add(
        ActionRecord(
          playerId: p.id,
          street: game.round,
          type: a.type,
          amount: a.amount,
          potAfter: game.pot,
        ),
      );
      game.applyAction(a);
    }

    var guard = 0;
    while (!game.isHandOver && guard++ < 60) {
      final p = game.currentPlayer;
      if (p == null) break;
      act(
        game.canCheck(p) ? const GameAction.check() : const GameAction.call(),
      );
    }

    final replay = ReplayBuilder.build(
      game: game,
      actions: actions,
      preChips: {'p0': 10000, 'p1': 10000},
      bigBlind: 100,
      firedTriggers: const [
        FiredTrigger('Slow_Play_Trap', 'p0', BettingRound.flop),
      ],
    );
    expect(replay, isNotNull, reason: 'both players saw the flop');

    // Attached to the street it happened on, and nowhere else.
    final flop = replay!.streets.firstWhere(
      (s) => s.round == BettingRound.flop,
    );
    expect(flop.triggers, hasLength(1));
    for (final s in replay.streets.where((s) => s.round != BettingRound.flop)) {
      expect(s.triggers, isEmpty, reason: '${s.name} picked up a stray move');
    }

    // And it comes out as words naming the move, on that street.
    final narrated = HandNarrator.narrate(replay);
    final text = narrated.streets
        .firstWhere((s) => s.round == BettingRound.flop)
        .commentary
        .join(' ')
        .toLowerCase();
    expect(text, contains('trap'));
    expect(text, contains('ana'));
  });
}
