import 'package:flutter_test/flutter_test.dart';
import 'package:monte/features/tournament/data/tournament_controller.dart';
import 'package:monte/features/tournament/domain/tournament_state.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';

/// A chip race is a physical event at one table, run with that table's own
/// rack — it must never look like chips evaporate from one table to fund a
/// stranger's at another. `_maybeColorUp` used to pool every table's odd
/// chips into one field-wide race, which conserved the grand total but left
/// any single table's own race looking badly unbalanced.
///
/// The one chip movement that's still allowed to cross a table line is the
/// sub-`newUnit` leftover a table's own race couldn't convert alone (its own
/// odd chips didn't happen to add up to a whole new chip) — necessary so
/// every stack stays an exact multiple of the new unit (`whole_chips_test`),
/// which strict per-table isolation can't always guarantee on its own. That
/// residual is capped at under one new-unit chip per table, a world away
/// from the old behaviour where the *entire* race crossed table lines.
void main() {
  test(
    'every color-up stays within one new-unit chip of zero-sum per table',
    () {
      for (final seed in [1, 2, 3, 4, 5]) {
        final c = TournamentController.create(
          structure: TournamentStructure.turbo(
            clockMode: LevelClockMode.hands,
          ),
          entrants: 60,
          buyIn: 1000,
          tableSize: 9,
          seed: seed,
        );
        addTearDown(c.dispose);

        var sawAColorUp = false;
        var guard = 0;
        // `lastColorUp` is only cleared by `_publishTournament` (the live-play
        // path) — plain background `step()` never calls it, so the same
        // event instance lingers on every subsequent round. Track identity
        // to process each one exactly once, against the table layout at the
        // moment it actually fired.
        Object? lastSeen;
        while (c.state.status != TournamentStatus.finished &&
            guard++ < 20000) {
          c.step();
          final event = c.lastColorUp;
          if (event == null || event.deltas.isEmpty || identical(event, lastSeen)) {
            continue;
          }
          lastSeen = event;
          sawAColorUp = true;

          // With no human seated, the event is the *whole field's* deltas,
          // unfiltered — group them by the table each player sits at right
          // now and check every table's own slice nets to zero.
          final tableOf = <String, int>{
            for (final t in c.state.tables)
              for (final id in t.playerIds) id: t.id,
          };
          final perTable = <int, int>{};
          event.deltas.forEach((id, delta) {
            final tableId = tableOf[id];
            if (tableId == null) return; // already busted/moved on
            perTable[tableId] = (perTable[tableId] ?? 0) + delta;
          });
          for (final entry in perTable.entries) {
            expect(
              entry.value.abs(),
              lessThan(event.newUnit),
              reason: 'seed $seed: table ${entry.key} crossed more than one '
                  'new-unit chip in its own race (${event.oldUnit} -> '
                  '${event.newUnit}) — that is far more than the tiny '
                  'uncreditable leftover is ever allowed to be',
            );
          }
        }
        expect(sawAColorUp, isTrue,
            reason: 'seed $seed: no color-up fired to actually test');
      }
    },
  );
}
