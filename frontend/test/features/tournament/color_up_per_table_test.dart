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
/// No chip crosses a table line at all. A table's own odd chips rarely add up
/// to a whole number of new chips, so the sub-chip leftover is rounded to the
/// nearest chip at that table (up for the biggest remainder when at least half
/// a chip, else down) — which keeps every stack an exact multiple of the new
/// unit (`whole_chips_test`). Each table therefore nets at most half a new
/// chip from zero; `TournamentController.colorUpDrift` tallies the total.
void main() {
  test(
    'every color-up stays within half a new-unit chip of zero-sum per table',
    () {
      for (final seed in [1, 2, 3, 4, 5]) {
        final c = TournamentController.create(
          structure: TournamentStructure.turbo(clockMode: LevelClockMode.hands),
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
        while (c.state.status != TournamentStatus.finished && guard++ < 20000) {
          c.step();
          final event = c.lastColorUp;
          if (event == null ||
              event.deltas.isEmpty ||
              identical(event, lastSeen)) {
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
              lessThanOrEqualTo(event.newUnit ~/ 2),
              reason:
                  'seed $seed: table ${entry.key} crossed more than one '
                  'new-unit chip in its own race (${event.oldUnit} -> '
                  '${event.newUnit}) — that is far more than the tiny '
                  'uncreditable leftover is ever allowed to be',
            );
          }
        }
        expect(
          sawAColorUp,
          isTrue,
          reason: 'seed $seed: no color-up fired to actually test',
        );
      }
    },
  );
}
