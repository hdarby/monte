import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/ai/home_game_profiles.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/ai/player_profiles.dart';
import 'package:monte/features/tournament/data/tournament_controller.dart';
import 'package:monte/features/tournament/domain/tournament_state.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';

TournamentController _controller(
  List<PlayerProfile> field, {
  int tableSize = 9,
  bool humanSeat = true,
  int startingStack = 400,
}) => TournamentController.create(
  structure: TournamentStructure.turbo(
    clockMode: LevelClockMode.hands,
    startingStack: startingStack,
  ),
  entrants: field.length + (humanSeat ? 1 : 0),
  buyIn: 100,
  tableSize: tableSize,
  seed: 4,
  humanSeat: humanSeat,
  names: [if (humanSeat) 'Hal', ...field.map((p) => p.name)],
  botProfiles: field,
);

void main() {
  final rec = homeGameProfiles;
  final twin = danielNegreanu.renamed('Random Reg', generated: true);

  group('humanTableRoster', () {
    test('lists everyone at the human\'s table, keyed by career identity', () {
      final c = _controller([isaacHaxton, danielNegreanu, rec[0], twin]);
      final roster = c.humanTableRoster();
      expect(roster, hasLength(5)); // one table: 4 bots + the human
      final byName = {for (final r in roster) r.name: r};
      expect(byName['Hal']!.isHuman, isTrue);
      expect(byName['Hal']!.identity, 'human');
      expect(byName[isaacHaxton.name]!.identity, isaacHaxton.id);
      expect(byName[isaacHaxton.name]!.generated, isFalse);
      // Filler is flagged, and never carries its template's identity.
      expect(byName['Random Reg']!.generated, isTrue);
      expect(byName['Random Reg']!.identity, isNot(danielNegreanu.id));
    });

    test('only the human\'s own table, not the whole field', () {
      final field = [
        isaacHaxton,
        danielNegreanu,
        rec[0],
        rec[1],
        rec[2],
        rec[3],
        rec[4],
        rec[5],
        rec[6],
        rec[7],
        rec[8],
      ];
      final c = _controller(field, tableSize: 4); // 12 players -> 3 tables of 4
      final roster = c.humanTableRoster();
      expect(roster, hasLength(4));
      expect(roster.where((r) => r.isHuman), hasLength(1));
      expect({for (final r in roster) r.seatId}.length, 4);
    });

    test('is empty for an all-bots event', () {
      final c = _controller([isaacHaxton, danielNegreanu], humanSeat: false);
      expect(c.humanTableRoster(), isEmpty);
    });
  });

  group('favoriteStandings', () {
    test('returns only the favorites who are real entrants', () {
      final c = _controller([isaacHaxton, danielNegreanu, rec[0], twin]);
      final rows = c.favoriteStandings({
        danielNegreanu.id,
        rec[0].id,
        'not-in-this-field',
      });
      expect(rows.map((r) => r.name).toSet(), {
        danielNegreanu.name,
        rec[0].name,
      });
      // The anonymous twin wears Negreanu's template id and is not him.
      expect(rows.any((r) => r.name == 'Random Reg'), isFalse);
      expect(rows.every((r) => !r.isHuman), isTrue);
    });

    test('is empty with no favorites, and never lists the human', () {
      final c = _controller([isaacHaxton, danielNegreanu]);
      expect(c.favoriteStandings(const {}), isEmpty);
      expect(c.favoriteStandings({'human'}), isEmpty);
    });

    test('places match the main standings: more chips, better place', () {
      final c = _controller([isaacHaxton, danielNegreanu, rec[0]]);
      // Make Haxton (e1) the chip leader and Negreanu (e2) the shortest.
      c.state.players['e1']!.chips += 5000;
      c.state.players['e2']!.chips -= 300;
      final rows = c.favoriteStandings({isaacHaxton.id, danielNegreanu.id});
      expect(rows.map((r) => r.name), [isaacHaxton.name, danielNegreanu.name]);
      final overall = c.standings();
      for (final r in rows) {
        expect(
          overall.firstWhere((o) => o.name == r.name).place,
          r.place,
          reason: r.name,
        );
      }
    });

    test('after the field plays out: survivors first, then by finish', () {
      final field = [isaacHaxton, danielNegreanu, rec[0], rec[1], rec[2]];
      final c = _controller(field, tableSize: 6);
      c.runToCompletion();
      final rows = c.favoriteStandings({for (final p in field) p.id});
      expect(rows, hasLength(field.length));
      // At most one is still alive (the champion), listed first.
      final alive = rows.where((r) => !r.busted).toList();
      expect(alive.length, lessThanOrEqualTo(1));
      expect(rows.take(alive.length).every((r) => !r.busted), isTrue);
      final busted = rows.where((r) => r.busted).map((r) => r.place).toList();
      expect(busted, [...busted]..sort());
      // Busted players show no chips.
      expect(rows.where((r) => r.busted).every((r) => r.chips == 0), isTrue);
    });
  });

  group('level recap favorites', () {
    test('a built recap reports the favorites who are entered', () {
      final field = [isaacHaxton, danielNegreanu, rec[0], rec[1], rec[2], twin];
      final c = _controller(field, tableSize: 6, startingStack: 20000);
      c.favoriteIds = {isaacHaxton.id, danielNegreanu.id};
      var guard = 0;
      while (c.lastRecap == null &&
          c.state.status != TournamentStatus.finished &&
          guard++ < 5000) {
        c.step();
      }
      final recap = c.lastRecap;
      expect(recap, isNotNull, reason: 'no level completed');
      // e1/e2 are Haxton and Negreanu; e6 is the anonymous Negreanu twin and
      // must not appear. (Names read as seat ids here only because a headless
      // run never takes the level-1 snapshot `startLive` does; the name path
      // is covered in chronicle_test.)
      expect(recap!.favorites.map((f) => f.name).toSet(), {'e1', 'e2'});
    });

    test('with no favorites chosen the recap has no favorites section', () {
      final field = [isaacHaxton, danielNegreanu, rec[0], rec[1], rec[2], twin];
      final c = _controller(field, tableSize: 6, startingStack: 20000);
      var guard = 0;
      while (c.lastRecap == null &&
          c.state.status != TournamentStatus.finished &&
          guard++ < 5000) {
        c.step();
      }
      expect(c.lastRecap, isNotNull, reason: 'no level completed');
      expect(c.lastRecap!.favorites, isEmpty);
    });
  });
}
