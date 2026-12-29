import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/features/tournament/data/tournament_controller.dart';
import 'package:monte/features/tournament/domain/pacing_log.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';

class _MemoryLog implements PacingLog {
  final rounds = <PacingRound>[];

  @override
  void add(PacingRound round) => rounds.add(round);

  @override
  List<PacingRound> roundsFor(String tournamentId) => rounds;
}

/// With timed levels, a level after the human busts must hold about as many
/// hands as their own did, not the handful a fixed clock step would give.
void main() {
  test(
    'levels after a bust last as many hands as the human averaged',
    () async {
      final log = _MemoryLog();
      final c = TournamentController.create(
        structure: TournamentStructure.turbo(
          clockMode: LevelClockMode.minutes,
        ).withLevelMinutes(3),
        entrants: 90,
        buyIn: 100,
        seed: 11,
        humanSeat: true,
      )..pacingLog = log;
      addTearDown(c.dispose);

      final done = Completer<void>();
      c.tableStream.listen((snap) {
        if (snap.currentPlayerId != 'e0' || snap.actionContext == null) return;
        // Twelve quiet hands to set a pace, then shove until gone.
        unawaited(
          c.submitLiveAction(
            c.humanHandsPlayed >= 12
                ? const GameAction.allIn()
                : snap.actionContext!.canCheck
                ? const GameAction.check()
                : const GameAction.fold(),
          ),
        );
      });
      c.tournamentStream.listen((s) {
        if (s.finished && !done.isCompleted) done.complete();
      });

      await c.startLive(
        botDelay: Duration.zero,
        nextHandDelay: const Duration(milliseconds: 250),
      );
      await done.future;

      // Twelve-odd hands of about a quarter second is a few seconds of a
      // three-minute level, so each level holds hundreds of hands: far more
      // than the two-minute step (two rounds a level) would ever give.
      final finishing = [
        for (final r in log.rounds)
          if (r.mode == PacingMode.finishSerial) r.level,
      ];
      final perLevel = <int, int>{};
      for (final level in finishing) {
        perLevel[level] = (perLevel[level] ?? 0) + 1;
      }
      expect(perLevel, isNotEmpty);
      expect(perLevel.values.first, greaterThan(50));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
