import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/util/format.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';
import 'package:monte/features/tournament/domain/field_builder.dart';
import 'package:monte/features/tournament/domain/tournament_preset.dart';

/// The lobby's field composition, extracted out of the widget so it can be
/// tested directly. A seeded [Random] makes every case reproducible.
void main() {
  FieldBuilder builderFor(String humanName, {int seed = 7}) =>
      FieldBuilder(humanName: humanName, rng: Random(seed));

  group('pools', () {
    test('are alphabetical by last name', () {
      final b = builderFor('You');
      final names = b.recreational.map((p) => p.name).toList();
      final sorted = [...names]..sort(compareByLastName);
      expect(names, sorted);
    });

    test("drop the human's own namesake so you never face yourself", () {
      final all = builderFor('You').all;
      expect(all, isNotEmpty);
      final victim = all.first.name;

      final b = builderFor(victim);
      expect(
        b.all.where((p) => p.name.toLowerCase() == victim.toLowerCase()),
        isEmpty,
      );
    });
  });

  group('entrantsFor', () {
    test('is exactly the chosen field size', () {
      final b = builderFor('You');
      expect(b.entrantsFor(fieldSize: 180), 180);
      expect(b.entrantsFor(fieldSize: 9), 9);
    });
  });

  group('tableSizeFor', () {
    test('seats the whole field at one table when it fits', () {
      final b = builderFor('You');
      expect(b.tableSizeFor(6), 6);
      expect(b.tableSizeFor(9), 9);
    });

    test('caps at 9-max for a multi-table field', () {
      final b = builderFor('You');
      expect(b.tableSizeFor(10), 9);
      expect(b.tableSizeFor(8000), 9);
    });

    test('never goes below heads-up', () {
      expect(builderFor('You').tableSizeFor(2), 2);
    });
  });

  group('build', () {
    test('returns exactly one profile per non-human seat', () {
      final b = builderFor('You');
      expect(b.build(selectedIds: const {}, entrants: 180), hasLength(179));
    });

    test('includes every selected personality under its real name', () {
      final b = builderFor('You');
      final picked = b.all.take(3).toList();

      final field = b.build(
        selectedIds: {for (final p in picked) p.id},
        entrants: 80,
      );

      for (final p in picked) {
        expect(
          field.where((f) => f.name == p.name && !f.generated),
          hasLength(1),
          reason: '${p.name} should appear once, un-renamed',
        );
      }
    });

    test('auto-filled seats are marked generated', () {
      final b = builderFor('You');
      final picked = b.all.take(2).toList();
      final field = b.build(
        selectedIds: {for (final p in picked) p.id},
        entrants: 50,
      );
      expect(field.where((f) => f.generated), hasLength(47));
    });

    test('never repeats a name, even in a huge field', () {
      final b = builderFor('You');
      final field = b.build(selectedIds: const {}, entrants: 1000);
      final names = field.map((p) => p.name).toSet();
      expect(names, hasLength(field.length));
    });

    test('the largest lobby field (10,000) is full-size with unique names', () {
      final b = builderFor('You');
      final field = b.build(selectedIds: const {}, entrants: 10000);
      expect(field, hasLength(9999));
      expect(field.map((p) => p.name).toSet(), hasLength(9999));
      expect(b.tableSizeFor(10000), 9);
    });

    test("never hands a bot the human's name", () {
      final b = builderFor('You');
      final field = b.build(selectedIds: const {}, entrants: 500);
      expect(field.where((p) => p.name == 'You'), isEmpty);
    });

    test('is reproducible for a given seed', () {
      final a = builderFor(
        'You',
        seed: 42,
      ).build(selectedIds: const {}, entrants: 60).map((p) => p.name).toList();
      final c = builderFor(
        'You',
        seed: 42,
      ).build(selectedIds: const {}, entrants: 60).map((p) => p.name).toList();
      expect(a, c);
    });

    test('mixes both pools when nothing is selected', () {
      final b = builderFor('You');
      final field = b.build(selectedIds: const {}, entrants: 200);
      final ids = field.map((p) => p.id).toSet();
      final recIds = b.recreational.map((p) => p.id).toSet();
      final proIds = b.pros.map((p) => p.id).toSet();
      expect(ids.intersection(recIds), isNotEmpty);
      expect(ids.intersection(proIds), isNotEmpty);
    });
  });

  group('amateur share', () {
    int amateursIn(FieldBuilder b, List field) {
      final rec = b.recreational.map((p) => p.id).toSet();
      return field.where((p) => rec.contains(p.id)).length;
    }

    test(
      'Auto keeps the previous buy-in curve: 75% at \$100, 52% at the Main',
      () {
        expect(FieldBuilder.autoAmateurShare(100), closeTo(0.75, 1e-9));
        expect(FieldBuilder.autoAmateurShare(10000), closeTo(0.52, 1e-9));
        // Re-entry draws the casual crowd: 8 points more amateurs...
        expect(
          FieldBuilder.autoAmateurShare(10000, allowsRebuys: true),
          closeTo(0.60, 1e-9),
        );
        // ...but pros never fall below their 20% floor, so \$100 stops at 80%.
        expect(
          FieldBuilder.autoAmateurShare(100, allowsRebuys: true),
          closeTo(0.80, 1e-9),
        );
      },
    );

    test('Auto thins amateurs as the price climbs, never the other way', () {
      var last = 1.0;
      for (final buyIn in [11, 100, 1000, 10000, 25000, 100000]) {
        final s = FieldBuilder.autoAmateurShare(buyIn);
        expect(s, lessThanOrEqualTo(last), reason: '\$$buyIn');
        last = s;
      }
    });

    test('buy-ins below \$100 default to no pros at all', () {
      for (final buyIn in [1, 11, 55, 99]) {
        expect(FieldBuilder.autoAmateurShare(buyIn), 1.0, reason: '\$$buyIn');
        // Re-entry can't push past an already-total share.
        expect(
          FieldBuilder.autoAmateurShare(buyIn, allowsRebuys: true),
          1.0,
          reason: '\$$buyIn with re-entry',
        );
      }
      // \$100 is the first priced event with pros in it.
      expect(FieldBuilder.autoAmateurShare(100), lessThan(1.0));
    });

    test('a sub-\$100 field built on Auto contains no pros', () {
      final b = builderFor('You');
      final proIds = b.pros.map((p) => p.id).toSet();
      for (final buyIn in [11, 55]) {
        final field = b.build(
          selectedIds: const {},
          entrants: 301,
          buyIn: buyIn,
        );
        expect(field, hasLength(300));
        expect(
          field.where((p) => proIds.contains(p.id)),
          isEmpty,
          reason: '\$$buyIn',
        );
      }
    });

    test('an explicit share still overrides the sub-\$100 default', () {
      final b = builderFor('You');
      final recIds = b.recreational.map((p) => p.id).toSet();
      final field = b.build(
        selectedIds: const {},
        entrants: 101,
        buyIn: 11,
        amateurShare: 0.5,
      );
      expect(field.where((p) => recIds.contains(p.id)), hasLength(50));
    });

    test(
      'with no buy-in given (0), the ordinary curve applies, not 0% pros',
      () {
        expect(FieldBuilder.autoAmateurShare(0), closeTo(0.75, 1e-9));
      },
    );

    test('with no choice, the built field lands on the Auto share exactly', () {
      final b = builderFor('You');
      final field = b.build(selectedIds: const {}, entrants: 401, buyIn: 100);
      expect(amateursIn(b, field), (0.75 * 400).round());
    });

    test('0% amateurs is all pros; 100% is all amateurs', () {
      final b = builderFor('You');
      final none = b.build(
        selectedIds: const {},
        entrants: 201,
        buyIn: 100,
        amateurShare: 0,
      );
      final all = b.build(
        selectedIds: const {},
        entrants: 201,
        buyIn: 100,
        amateurShare: 1,
      );
      expect(amateursIn(b, none), 0);
      expect(amateursIn(b, all), 200);
    });

    test(
      'an explicit share is honoured exactly, whatever the buy-in implies',
      () {
        final b = builderFor('You');
        for (final buyIn in [100, 10000]) {
          final field = b.build(
            selectedIds: const {},
            entrants: 101,
            buyIn: buyIn,
            amateurShare: 0.5,
          );
          expect(amateursIn(b, field), 50, reason: '\$$buyIn');
          expect(field, hasLength(100));
        }
      },
    );

    test('selected recreationals count toward the share', () {
      final b = builderFor('You');
      final picked = b.recreational.take(10).map((p) => p.id).toSet();
      final field = b.build(
        selectedIds: picked,
        entrants: 101,
        buyIn: 100,
        amateurShare: 0.5,
      );
      // 10 chosen + 40 drawn = 50, not 10 + 50.
      expect(amateursIn(b, field), 50);
    });

    group('a selection the mix cannot support', () {
      List<String> keptNames(List<PlayerProfile> field) => [
        for (final p in field)
          if (!p.generated) p.name,
      ];

      test('too many amateurs: random ones are dropped down to the share', () {
        final b = builderFor('You');
        final picked = b.recreational.take(20).toList();
        final field = b.build(
          selectedIds: {for (final p in picked) p.id},
          entrants: 101,
          buyIn: 100,
          amateurShare: 0.1,
        );
        expect(amateursIn(b, field), 10);
        expect(field, hasLength(100));
        // The survivors are real picks, not renamed replacements.
        final kept = keptNames(field);
        expect(kept, hasLength(10));
        expect(
          kept.toSet().difference({for (final p in picked) p.name}),
          isEmpty,
        );
      });

      test('too many pros: random ones are dropped down to the share', () {
        final b = builderFor('You');
        final picked = b.pros.take(60).toList();
        // 75% amateurs of 100 bots leaves room for 25 pros.
        final field = b.build(
          selectedIds: {for (final p in picked) p.id},
          entrants: 101,
          buyIn: 100,
          amateurShare: 0.75,
        );
        expect(amateursIn(b, field), 75);
        expect(field.length - amateursIn(b, field), 25);
        final kept = keptNames(field);
        expect(kept, hasLength(25));
        expect(
          kept.toSet().difference({for (final p in picked) p.name}),
          isEmpty,
        );
      });

      test('only the side that is over is trimmed', () {
        final b = builderFor('You');
        final recs = b.recreational.take(5).toList();
        final pros = b.pros.take(60).toList();
        final field = b.build(
          selectedIds: {
            for (final p in [...recs, ...pros]) p.id,
          },
          entrants: 101,
          buyIn: 100,
          amateurShare: 0.75,
        );
        // All 5 chosen amateurs survive; only the pros were over their 25.
        final kept = keptNames(field).toSet();
        expect(kept.containsAll(recs.map((p) => p.name)), isTrue);
        expect(kept, hasLength(5 + 25));
      });

      test('the drop is random: different seeds keep different players', () {
        final survivors = <String>{};
        for (var seed = 1; seed <= 6; seed++) {
          final b = builderFor('You', seed: seed);
          final picked = b.recreational.take(20).map((p) => p.id).toSet();
          final field = b.build(
            selectedIds: picked,
            entrants: 101,
            buyIn: 100,
            amateurShare: 0.1,
          );
          survivors.add((keptNames(field)..sort()).join(','));
        }
        expect(survivors.length, greaterThan(1));
      });

      test('the same seed drops the same players', () {
        List<String> run() {
          final b = builderFor('You', seed: 9);
          final picked = b.recreational.take(20).map((p) => p.id).toSet();
          return keptNames(
            b.build(
              selectedIds: picked,
              entrants: 101,
              buyIn: 100,
              amateurShare: 0.1,
            ),
          );
        }

        expect(run(), run());
      });

      test('selecting everyone still lands the field on the share', () {
        // The lobby's default: every personality ticked, field size honoured.
        final b = builderFor('You');
        final all = {for (final p in b.all) p.id};
        final entrants = b.entrantsFor(fieldSize: 180);
        final field = b.build(selectedIds: all, entrants: entrants, buyIn: 100);
        expect(field, hasLength(entrants - 1));
        expect(amateursIn(b, field), ((entrants - 1) * 0.75).round());
      });

      test('every personality ticked at field size 9 gives 8 bots, picked at '
          'random', () {
        final b = builderFor('You');
        final all = {for (final p in b.all) p.id};
        expect(b.entrantsFor(fieldSize: 9), 9);
        final seen = <String>{};
        for (var seed = 0; seed < 12; seed++) {
          final builder = FieldBuilder(humanName: 'You', rng: Random(seed));
          final field = builder.build(
            selectedIds: all,
            entrants: 9,
            buyIn: 100,
          );
          expect(field, hasLength(8));
          expect(field.every((p) => !p.generated), isTrue);
          seen.addAll(field.map((p) => p.id));
        }
        // Different seeds pick different players, not the first eight.
        expect(seen.length, greaterThan(8));
      });

      test('nothing is dropped when the other pool is empty', () {
        final b = FieldBuilder(
          humanName: 'You',
          recreational: const [],
          rng: Random(3),
        );
        final picked = b.pros.take(30).map((p) => p.id).toSet();
        final field = b.build(selectedIds: picked, entrants: 31, buyIn: 100);
        expect(field.where((p) => !p.generated), hasLength(30));
      });
    });

    group('WSOP Super High Roller', () {
      const shr = FieldBuilder.superHighRollerBuyIn;

      test('is capped at 10% amateurs by default', () {
        final b = builderFor('You');
        final field = b.build(selectedIds: const {}, entrants: 201, buyIn: shr);
        expect(amateursIn(b, field), lessThanOrEqualTo(20));
        expect(amateursIn(b, field), greaterThan(0));
      });

      test('the cap holds even when 100% amateurs is requested', () {
        final b = builderFor('You');
        final field = b.build(
          selectedIds: const {},
          entrants: 201,
          buyIn: shr,
          amateurShare: 1,
        );
        expect(amateursIn(b, field), lessThanOrEqualTo(20));
      });

      test('the cap holds with re-entry, which otherwise adds amateurs', () {
        final b = builderFor('You');
        final field = b.build(
          selectedIds: const {},
          entrants: 201,
          buyIn: shr,
          allowsRebuys: true,
        );
        expect(amateursIn(b, field), lessThanOrEqualTo(20));
      });

      test('a short-handed table rounds the cap down, never up', () {
        // 8 bots at 10% is 0.8 seats: zero amateurs, not one (12.5%).
        final b = builderFor('You');
        final field = b.build(selectedIds: const {}, entrants: 9, buyIn: shr);
        expect(amateursIn(b, field), 0);
      });

      test('a lower explicit share is respected', () {
        final b = builderFor('You');
        final field = b.build(
          selectedIds: const {},
          entrants: 201,
          buyIn: shr,
          amateurShare: 0,
        );
        expect(amateursIn(b, field), 0);
      });

      test(
        'only the Super High Roller is capped, not the buy-ins below it',
        () {
          expect(FieldBuilder.maxAmateurShare(shr), 0.10);
          expect(FieldBuilder.maxAmateurShare(shr - 1), 1.0);
          expect(FieldBuilder.maxAmateurShare(10000), 1.0);
        },
      );
    });

    test('is reproducible for a given seed and share', () {
      List<String> names(int seed) => builderFor('You', seed: seed)
          .build(selectedIds: const {}, entrants: 60, amateurShare: 0.3)
          .map((p) => p.name)
          .toList();
      expect(names(5), names(5));
    });
  });

  group('uniqueName', () {
    test('adds the name it returns to the used set', () {
      final b = builderFor('You');
      final used = <String>{};
      final name = b.uniqueName(used);
      expect(used, contains(name));
    });

    test('never collides across many draws', () {
      final b = builderFor('You');
      final used = <String>{};
      for (var i = 0; i < 2000; i++) {
        b.uniqueName(used);
      }
      expect(used, hasLength(2000));
    });
  });

  group('TournamentPreset', () {
    test('saves can name every preset, so none loads as another', () {
      final ids = {
        for (final id in TournamentStructure.presetIds)
          TournamentStructure.presetByName(id)!.name,
      };
      for (final p in TournamentPreset.values) {
        expect(ids, contains(p.structure.name));
      }
    });

    test('re-entry runs through level five wherever it is allowed', () {
      for (final p in TournamentPreset.values) {
        final s = p.structure;
        if (s.allowsRebuys) expect(s.reentryLevelCutoff, 5, reason: p.name);
      }
      expect(TournamentPreset.wsopMain.structure.allowsRebuys, isFalse);
    });

    test('every titled event has a fixed price the lobby can offer', () {
      expect(
        {for (final p in TournamentPreset.values) p: p.buyIn},
        {
          TournamentPreset.turbo: null,
          TournamentPreset.standard: null,
          TournamentPreset.deep: null,
          TournamentPreset.circuit: 1700,
          TournamentPreset.circuitOneDay: 400,
          TournamentPreset.circuitSeniors: 300,
          TournamentPreset.circuitMonsterStack: 400,
          TournamentPreset.circuitMiniMain: 1100,
          TournamentPreset.wsopMain: 10000,
          TournamentPreset.superHighRoller: 100000,
        },
      );
      for (final p in TournamentPreset.values) {
        if (p.buyIn != null) {
          expect(FieldBuilder.lobbyBuyIns, contains(p.buyIn));
        }
      }
    });

    test('a fixed price overrides the free choice, which others keep', () {
      expect(TournamentPreset.wsopMain.buyInFor(11), 10000);
      expect(TournamentPreset.turbo.buyInFor(11), 11);
    });

    test('every preset builds a hand-clocked structure with levels', () {
      for (final p in TournamentPreset.values) {
        final s = p.structure;
        expect(s.levels, isNotEmpty, reason: '${p.name} has no levels');
        expect(s.startingStack, greaterThan(0));
        expect(p.label, isNotEmpty);
      }
    });

    test('blinds never decrease as levels advance', () {
      for (final p in TournamentPreset.values) {
        final levels = p.structure.levels;
        for (var i = 1; i < levels.length; i++) {
          expect(
            levels[i].bigBlind,
            greaterThanOrEqualTo(levels[i - 1].bigBlind),
            reason: '${p.name} level ${i + 1} big blind went down',
          );
        }
      }
    });
  });

  test('favorites are seated, ticked or not', () {
    for (var seed = 0; seed < 20; seed++) {
      final b = FieldBuilder(humanName: 'Me', rng: Random(seed));
      final favorites = {
        ...b.pros.take(6).map((p) => p.id),
        ...b.recreational.take(4).map((p) => p.id),
      };
      for (final selected in [
        <String>{},
        {for (final p in b.all) p.id},
      ]) {
        final field = b.build(
          selectedIds: selected,
          entrants: 100,
          buyIn: 400,
          favoriteIds: favorites,
        );
        final real = {
          for (final p in field)
            if (!p.generated) p.id,
        };
        expect(field.length, 99);
        expect(real, containsAll(favorites));
      }
    }
  });

  test('favorites never grow the field or break the mix', () {
    final b = FieldBuilder(humanName: 'Me', rng: Random(1));
    final favorites = {
      ...b.pros.take(12).map((p) => p.id),
      ...b.recreational.take(12).map((p) => p.id),
    };
    final field = b.build(
      selectedIds: const {},
      entrants: 9,
      amateurShare: 0.25,
      favoriteIds: favorites,
    );
    final recIds = {for (final p in b.recreational) p.id};
    expect(field.length, 8);
    expect(field.where((p) => recIds.contains(p.id)).length, 2);
    expect(field.every((p) => favorites.contains(p.id)), isTrue);
  });
}
