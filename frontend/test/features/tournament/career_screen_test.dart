import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monte/features/eval_history/presentation/eval_history_provider.dart';
import 'package:monte/features/tournament/data/tournament_result_store.dart';
import 'package:monte/features/tournament/domain/tournament_result.dart';
import 'package:monte/features/tournament/presentation/career_screen.dart';

/// An in-memory store, so the screen can be tested without touching disk.
class _FakeStore implements TournamentResultStore {
  _FakeStore(this.results);
  final List<TournamentResult> results;

  @override
  void record(TournamentResult result) => results.add(result);
  @override
  Future<List<TournamentResult>> loadAll() async => results;
  @override
  Future<void> wipe() async => results.clear();
}

TournamentResult _event(List<(String, String, int, int, bool)> f) =>
    TournamentResult(
      timestampMs: 1,
      structureName: 'Turbo',
      buyIn: 100,
      entrants: f.length,
      finishes: [
        for (final (id, name, place, prize, isHuman) in f)
          TournamentFinish(
            profileId: id,
            name: name,
            place: place,
            prize: prize,
            isHuman: isHuman,
          ),
      ],
    );

Future<void> _pump(WidgetTester tester, List<TournamentResult> results) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tournamentResultStoreProvider.overrideWithValue(_FakeStore(results)),
      ],
      child: const MaterialApp(home: CareerScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows a message when no tournament has finished yet',
      (tester) async {
    await _pump(tester, []);
    expect(find.textContaining('No tournaments finished'), findsOneWidget);
  });

  testWidgets('lists the player and every personality who has played',
      (tester) async {
    await _pump(tester, [
      _event([
        ('human', 'You', 2, 300, true),
        ('P1', 'Al Pro', 1, 900, false),
      ]),
    ]);
    expect(find.text('You'), findsOneWidget);
    expect(find.text('Al Pro'), findsOneWidget);
  });

  testWidgets('the player is listed first regardless of ROI', (tester) async {
    await _pump(tester, [
      _event([
        ('human', 'You', 5, 0, true), // a losing event for the player
        ('P1', 'Al Pro', 1, 900, false), // the best ROI in the field
      ]),
    ]);
    final you = tester.getCenter(find.text('You'));
    final al = tester.getCenter(find.text('Al Pro'));
    expect(you.dy, lessThan(al.dy));
  });

  testWidgets('tapping a column header sorts by it, ignoring the default '
      '"you first" order', (tester) async {
    // Wide enough that every column is on-screen and tappable — the table
    // scrolls horizontally at a normal test surface size, which put "Net"
    // off-screen and made the tap silently miss.
    await tester.binding.setSurfaceSize(const Size(1400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pump(tester, [
      _event([
        ('human', 'You', 5, 0, true), // a losing event for the player
        ('P1', 'Al Pro', 1, 900, false), // the best ROI in the field
      ]),
    ]);
    // Sorted descending by default direction for a money column ("Net").
    await tester.tap(find.text('Net'));
    await tester.pumpAndSettle();
    final al = tester.getCenter(find.text('Al Pro'));
    final you = tester.getCenter(find.text('You'));
    expect(al.dy, lessThan(you.dy));

    // Tapping the same header again reverses the order.
    await tester.tap(find.text('Net'));
    await tester.pumpAndSettle();
    final al2 = tester.getCenter(find.text('Al Pro'));
    final you2 = tester.getCenter(find.text('You'));
    expect(you2.dy, lessThan(al2.dy));
  });

  testWidgets(
    'sorting by a column with a tie breaks alphabetically by last name',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _pump(tester, [
        // All three finish for the same net (+800): a tie on every money
        // column.
        _event([
          ('human', 'You', 1, 0, true),
          ('a', 'Bo Reg', 1, 900, false),
          ('b', 'Al Pro', 1, 900, false),
          ('c', 'Ann Reg', 1, 900, false),
        ]),
      ]);
      await tester.tap(find.text('Net'));
      await tester.pumpAndSettle();
      final positions = {
        for (final name in ['Al Pro', 'Ann Reg', 'Bo Reg'])
          name: tester.getCenter(find.text(name)).dy,
      };
      // Al Pro (Pro) < Ann Reg / Bo Reg (both Reg, Ann before Bo).
      expect(positions['Al Pro'], lessThan(positions['Ann Reg']!));
      expect(positions['Ann Reg'], lessThan(positions['Bo Reg']!));
    },
  );
}
