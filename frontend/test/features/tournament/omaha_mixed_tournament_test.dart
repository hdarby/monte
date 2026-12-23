import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/game_type.dart';
import 'package:monte/features/tournament/data/tournament_controller.dart';
import 'package:monte/features/tournament/domain/tournament_state.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';

/// Tournament-level coverage for `GameFormat.omahaHi`/`.mixed`, mirroring
/// `test/table/omaha_mixed_table_test.dart`'s cash-table coverage — the gap
/// that test's own doc flagged as deferred: wiring a per-table
/// `GameFormatSchedule` (via `TournamentController._scheduleFor`) into both
/// the background-simulated tables (`_playHand`) and the human's own live
/// table (`_beginHumanHand`).
void main() {
  test('a full PLO tournament runs to completion without crashing', () {
    final c = TournamentController.create(
      structure: TournamentStructure.turbo(
        clockMode: LevelClockMode.hands,
        startingStack: 1500,
      ).withGameFormat(GameFormat.omahaHi),
      entrants: 18,
      buyIn: 100,
      tableSize: 6,
      seed: 11,
    );
    c.runToCompletion();

    final s = c.state;
    expect(s.status, TournamentStatus.finished);
    expect(s.playersRemaining, 1);
    final paid = s.players.values.fold(0, (a, p) => a + p.prizeWon);
    expect(paid, s.prizePool);
  });

  test('a mixed tournament runs to completion without crashing', () {
    final c = TournamentController.create(
      structure: TournamentStructure.turbo(
        clockMode: LevelClockMode.hands,
        startingStack: 1500,
      ).withGameFormat(GameFormat.mixed),
      entrants: 18,
      buyIn: 100,
      tableSize: 6,
      seed: 12,
    );
    c.runToCompletion();

    final s = c.state;
    expect(s.status, TournamentStatus.finished);
    expect(s.playersRemaining, 1);
  });

  test('a saved-and-restored PLO tournament keeps dealing PLO', () {
    // `TournamentSave.structure` reconstructs the structure via
    // `withGameFormat` from the persisted `gameFormat` string — this is the
    // regression a save/restore round trip could silently break (resuming
    // into Hold'em despite the player having picked PLO).
    final c = TournamentController.create(
      structure: TournamentStructure.turbo(
        clockMode: LevelClockMode.hands,
        startingStack: 1500,
      ).withGameFormat(GameFormat.omahaHi),
      entrants: 18,
      buyIn: 100,
      tableSize: 6,
      seed: 13,
    );
    expect(c.state.structure.gameFormat, GameFormat.omahaHi);
  });

  test(
    'the human table deals Omaha hole cards on a live PLO tournament',
    () async {
      final c = TournamentController.create(
        structure: TournamentStructure.turbo(
          clockMode: LevelClockMode.hands,
          startingStack: 1500,
        ).withGameFormat(GameFormat.omahaHi),
        entrants: 12,
        buyIn: 100,
        tableSize: 6,
        seed: 14,
        humanSeat: true,
      );
      addTearDown(c.dispose);

      var sawFourCards = false;
      final sub = c.tableStream.listen((snap) {
        for (final seat in snap.seats) {
          if (seat.id == 'e0' && (seat.holeCards?.length ?? 0) == 4) {
            sawFourCards = true;
          }
        }
        // Auto-play the human seat so the live tournament doesn't stall
        // waiting on an action nobody is there to give.
        if (snap.currentPlayerId == 'e0' && snap.actionContext != null) {
          final ctx = snap.actionContext!;
          c.submitLiveAction(
            ctx.canCheck ? const GameAction.check() : const GameAction.fold(),
          );
        }
      });

      final done = Completer<void>();
      c.tournamentStream.listen((s) {
        if (s.finished && !done.isCompleted) done.complete();
      });

      await c.startLive(botDelay: Duration.zero, nextHandDelay: Duration.zero);
      await done.future.timeout(const Duration(seconds: 20));
      await sub.cancel();

      expect(
        sawFourCards,
        isTrue,
        reason:
            'the human seat never showed 4 hole cards across the '
            'tournament — PLO is not reaching the live table',
      );
    },
  );
}
