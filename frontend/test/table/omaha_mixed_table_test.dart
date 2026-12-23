import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/game_type.dart';
import 'package:monte/features/table/data/local_game_repository.dart';

/// End-to-end coverage for `GameFormat` at the repository level — real bots
/// (not hand-built fixtures) playing real PLO/mixed hands through the same
/// `simulate()` path the cash table's batch evaluation uses, catching
/// anything the unit-level engine/HandStrength tests couldn't (a decider
/// crashing on a 4-card hand, the orbit scheduler not actually reaching the
/// repository, etc.).
void main() {
  test(
    'a full PLO hand with real bots plays to completion without crashing',
    () async {
      final repo = LocalGameRepository(
        config: const TableConfig(
          playerCount: 4,
          startingStack: 2000,
          smallBlind: 10,
          bigBlind: 20,
          botThinkTime: Duration.zero,
          gameFormat: GameFormat.omahaHi,
        ),
      );
      addTearDown(repo.dispose);
      await repo.simulate(10);
      expect(repo.history.length, 10);
      var sawExposedHand = false;
      for (final h in repo.history) {
        for (final p in h.players) {
          if (p.holeCards.isEmpty) continue; // folded/mucked, correctly masked
          sawExposedHand = true;
          expect(p.holeCards, hasLength(4));
        }
      }
      expect(
        sawExposedHand,
        isTrue,
        reason: 'nobody ever showed a hand across 10 hands — test is weak',
      );
    },
  );

  test('mixed format alternates variant by orbit', () async {
    final repo = LocalGameRepository(
      config: const TableConfig(
        playerCount: 3,
        startingStack: 2000,
        smallBlind: 10,
        bigBlind: 20,
        botThinkTime: Duration.zero,
        gameFormat: GameFormat.mixed,
      ),
    );
    addTearDown(repo.dispose);
    await repo.simulate(9); // 3 orbits of 3
    // The human seat is always exposed regardless of showdown, so its hole
    // count is a reliable signal for which variant each hand actually was.
    final counts = [
      for (final h in repo.history)
        h.players.firstWhere((p) => p.id == 'human').holeCards.length,
    ];
    expect(
      counts.take(3).every((c) => c == 2),
      isTrue,
      reason: 'first orbit: Hold\'em',
    );
    expect(
      counts.skip(3).take(3).every((c) => c == 4),
      isTrue,
      reason: 'second orbit: PLO',
    );
    expect(
      counts.skip(6).take(3).every((c) => c == 2),
      isTrue,
      reason: 'third orbit: back to Hold\'em',
    );
  });
}
