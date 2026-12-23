import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/features/tournament/data/tournament_controller.dart';
import 'package:monte/features/tournament/domain/tournament_snapshot.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';

/// `LevelRecap.debugHumanHands`/`debugAvgHandsPerTable` must describe *this
/// level's* pacing, not a lifetime-cumulative total — a cumulative total only
/// ever grows (and a broken table's frozen count never moves again), so it
/// used to drift further from reality the longer the tournament ran even while
/// pacing itself was healthy. See `TournamentController._buildRecap`.
void main() {
  test(
    'the debug hand counts reset each level instead of accumulating',
    () async {
      final c = TournamentController.create(
        structure: TournamentStructure.deep(clockMode: LevelClockMode.hands),
        entrants: 9,
        buyIn: 100,
        tableSize: 9,
        seed: 3,
        humanSeat: true,
      );
      addTearDown(c.dispose);

      final humanHandsPerLevel = <int>[];
      var lastLevel = c.state.currentLevel.level;
      final gotTwo = Completer<void>();

      void maybeDone() {
        if (humanHandsPerLevel.length >= 2 && !gotTwo.isCompleted) {
          gotTwo.complete();
        }
      }

      // Call rather than fold so the human (deep-stacked) survives long
      // enough to compare several levels, rather than busting out in level 1.
      c.tableStream.listen((snap) {
        if (snap.currentPlayerId == 'e0' && snap.actionContext != null) {
          final ctx = snap.actionContext!;
          c.submitLiveAction(
            ctx.canCheck ? const GameAction.check() : const GameAction.call(),
          );
        }
      });
      c.tournamentStream.listen((TournamentSnapshot s) {
        if (s.level != lastLevel) {
          lastLevel = s.level;
          // `recap` is delivered one-shot on the snapshot that carries the
          // level change — by the next tick `TournamentController.lastRecap`
          // has already been nulled out (see `_publishTournament`).
          final recap = s.recap;
          if (recap != null) humanHandsPerLevel.add(recap.debugHumanHands);
          maybeDone();
        }
        if (s.finished && !gotTwo.isCompleted) gotTwo.complete();
      });

      await c.startLive(botDelay: Duration.zero, nextHandDelay: Duration.zero);
      await gotTwo.future.timeout(const Duration(seconds: 30));

      expect(
        humanHandsPerLevel.length,
        greaterThanOrEqualTo(2),
        reason: 'tournament did not survive long enough to compare levels',
      );
      // Cumulative totals climb roughly linearly with level number (level 3's
      // figure would be roughly 3x level 1's); per-level deltas stay flat,
      // since a hands-mode level always needs the same number of hands to
      // close. Catches a regression back to the cumulative total directly,
      // rather than merely re-asserting the hands-per-level constant.
      final first = humanHandsPerLevel.first;
      for (final n in humanHandsPerLevel) {
        expect(
          n,
          lessThan(first * 2 + 2),
          reason:
              'debugHumanHands grew across levels: $humanHandsPerLevel '
              '— looks cumulative again',
        );
      }
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
