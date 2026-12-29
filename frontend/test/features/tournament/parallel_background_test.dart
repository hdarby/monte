import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/features/tournament/data/tournament_controller.dart';
import 'package:monte/features/tournament/domain/field_builder.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';

/// A large live field plays its background tables on worker isolates. Two
/// things must hold: the tables keep up with the player, and no chip is made or
/// lost — including when tables break while a batch is out at the workers.
void main() {
  test('background tables keep pace on workers and conserve chips', () async {
    const entrants = 900;
    final structure = TournamentStructure.turbo(
      clockMode: LevelClockMode.hands,
    );
    final c = TournamentController.create(
      structure: structure,
      entrants: entrants,
      buyIn: 1000,
      seed: 7,
      humanSeat: true,
      botProfiles: FieldBuilder(
        humanName: 'You',
        rng: Random(7),
      ).build(selectedIds: {}, entrants: entrants, buyIn: 1000),
    );
    addTearDown(c.dispose);

    int drift() =>
        c.state.players.values.fold<int>(0, (a, p) => a + p.chips) -
        (entrants * structure.startingStack + c.colorUpDrift);

    const target = 30;
    final done = Completer<void>();
    c.tableStream.listen((snap) {
      if (snap.currentPlayerId == 'e0' && snap.actionContext != null) {
        if (c.humanHandsPlayed >= target && !done.isCompleted) {
          done.complete();
        }
        if (done.isCompleted) return;
        unawaited(
          c.submitLiveAction(
            snap.actionContext!.canCheck
                ? const GameAction.check()
                : const GameAction.fold(),
          ),
        );
      }
    });

    await c.startLive(
      botDelay: Duration.zero,
      nextHandDelay: const Duration(milliseconds: 700),
    );
    await done.future;
    // Let the rounds still owed finish.
    await Future<void>.delayed(const Duration(seconds: 3));

    final played = c.humanHandsPlayed;
    printOnFailure(
      'human $played, background ${c.averageBackgroundHands}, '
      'applied ${c.parallelHandsApplied}',
    );
    expect(c.parallelHandsApplied, greaterThan(1000));
    expect(
      c.averageBackgroundHands,
      inInclusiveRange(played * 0.8, played * 1.15),
    );
    expect(c.state.playersRemaining, lessThan(entrants));
    expect(drift(), 0);
    for (final t in c.state.tables) {
      for (final id in t.playerIds) {
        expect(c.state.players[id]!.isActive, isTrue);
      }
    }
    final seated = [for (final t in c.state.tables) ...t.playerIds];
    expect(seated.toSet().length, seated.length);
    expect(seated.length, c.state.playersRemaining);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
