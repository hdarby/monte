import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/ai/player_profiles.dart';
import 'package:monte/features/eval_history/presentation/eval_history_provider.dart';
import 'package:monte/features/tournament/data/tournament_result_store.dart';
import 'package:monte/features/tournament/domain/favorites_repository.dart';
import 'package:monte/features/tournament/domain/tournament_result.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';
import 'package:monte/features/tournament/presentation/favorites_controller.dart';
import 'package:monte/features/tournament/presentation/tournament_screen.dart';
import 'package:monte/features/tournament/presentation/widgets/pre_tournament_briefing.dart';
import 'package:monte/features/tournament/presentation/widgets/shuffle_up_banner.dart';
import 'package:monte/features/tournament/presentation/widgets/standings_panel.dart';
import 'package:monte/features/tournament/presentation/widgets/table_seating_reveal.dart';

class _MemoryFavorites implements FavoritesRepository {
  _MemoryFavorites(this.ids);
  Set<String> ids;
  @override
  Future<Set<String>> load() async => ids;
  @override
  Future<void> save(Set<String> profileIds) async => ids = profileIds;
}

class _MemoryResults implements TournamentResultStore {
  _MemoryResults(this.results);
  final List<TournamentResult> results;
  @override
  void record(TournamentResult result) => results.add(result);
  @override
  Future<List<TournamentResult>> loadAll() async => results;
  @override
  Future<void> wipe() async => results.clear();
}

void main() {
  // Five runners (the human + four), one table, so everyone is seated together.
  final field = <PlayerProfile>[
    isaacHaxton,
    danielNegreanu,
    michaelAddamo,
    bradOwen,
  ];

  // Haxton has won a tournament; Negreanu has only lost money.
  final results = [
    TournamentResult(
      timestampMs: 0,
      structureName: 'Turbo',
      buyIn: 100,
      entrants: 3,
      finishes: [
        TournamentFinish(
          profileId: isaacHaxton.id,
          name: isaacHaxton.name,
          place: 1,
          prize: 900,
        ),
        TournamentFinish(
          profileId: danielNegreanu.id,
          name: danielNegreanu.name,
          place: 3,
          prize: 0,
        ),
      ],
    ),
  ];

  late ProviderContainer container;

  Future<void> pumpScreen(
    WidgetTester t, {
    Set<String> favorites = const {},
  }) async {
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    container = ProviderContainer(
      overrides: [
        favoritesRepositoryProvider.overrideWithValue(
          _MemoryFavorites(favorites),
        ),
        tournamentResultStoreProvider.overrideWithValue(
          _MemoryResults([...results]),
        ),
      ],
    );
    // main.dart awaits this before runApp; the screen reads it synchronously.
    await t.runAsync(() => container.read(favoritesControllerProvider.future));
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: TournamentScreen(
            structure: TournamentStructure.turbo(
              clockMode: LevelClockMode.hands,
              startingStack: 5000,
            ),
            field: field,
            buyIn: 100,
            tableSize: 6,
            humanName: 'Hal',
          ),
        ),
      ),
    );
    // Let the favorites + controller streams deliver their first values.
    // The controller deals the first hand on real async work; wait for it.
    for (
      var i = 0;
      i < 200 && find.byType(PreTournamentBriefing).evaluate().isEmpty;
      i++
    ) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> leave(WidgetTester t) async {
    // Dispose the screen so the controller cancels its timers.
    await t.pumpWidget(const SizedBox());
    container.dispose();
    // The loading view's message cycler is an uncancellable Future.delayed.
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(seconds: 1));
  }

  testWidgets('opens with the briefing: buy-in, pool and favorites', (t) async {
    await pumpScreen(t, favorites: {isaacHaxton.id, 'not-entered'});
    expect(find.byType(PreTournamentBriefing), findsOneWidget);
    expect(find.text('\$100'), findsOneWidget);
    expect(find.text('\$500'), findsWidgets); // 100 x 5 runners
    expect(find.text(isaacHaxton.name), findsWidgets);
    expect(find.byType(TableSeatingReveal), findsNothing);
    expect(find.byType(ShuffleUpBanner), findsNothing);
    await leave(t);
  });

  testWidgets('briefing -> seating (3 s apart, best net first) -> shuffle up', (
    t,
  ) async {
    await pumpScreen(t, favorites: {isaacHaxton.id});

    await t.tap(find.text('Take your seat'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byType(TableSeatingReveal), findsOneWidget);
    expect(find.byType(PreTournamentBriefing), findsNothing);

    // Five at the table. Haxton (the only winner) is ranked #1 and seated first.
    expect(find.textContaining('1 of 5 seated'), findsOneWidget);
    expect(find.text(isaacHaxton.name), findsWidgets);
    expect(find.text('#1'), findsOneWidget);
    expect(find.byIcon(Icons.emoji_events), findsWidgets); // his one win

    await t.pump(const Duration(seconds: 3));
    expect(find.textContaining('2 of 5 seated'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    expect(find.textContaining('3 of 5 seated'), findsOneWidget);

    await t.tap(find.text('Skip'));
    await t.pump();
    expect(find.textContaining('5 of 5 seated'), findsOneWidget);

    await t.tap(find.text('Continue'));
    await t.pump();
    expect(find.byType(TableSeatingReveal), findsNothing);
    expect(find.byType(ShuffleUpBanner), findsOneWidget);

    await t.tap(find.text('OK'));
    await t.pump();
    expect(find.byType(ShuffleUpBanner), findsNothing);
    await leave(t);
  });

  testWidgets('favorites get a box under the standings once play is on', (
    t,
  ) async {
    await pumpScreen(t, favorites: {isaacHaxton.id, danielNegreanu.id});
    await t.tap(find.text('Take your seat'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('Skip'));
    await t.pump();
    await t.tap(find.text('Continue'));
    await t.pump();
    await t.tap(find.text('OK'));
    await t.pump(const Duration(milliseconds: 200));

    expect(find.textContaining('STANDINGS'), findsOneWidget);
    expect(find.text('FAVORITES · 2'), findsOneWidget);
    // Directly beneath the standings, same column.
    final standings = t.getRect(find.textContaining('STANDINGS'));
    final favorites = t.getRect(find.text('FAVORITES · 2'));
    expect(favorites.top, greaterThan(standings.bottom));
    expect((favorites.left - standings.left).abs(), lessThan(1));
    expect(find.byType(FavoritesPanel), findsOneWidget);
    await leave(t);
  });

  testWidgets('no favorites entered: no favorites box', (t) async {
    await pumpScreen(t, favorites: {'someone-not-here'});
    await t.tap(find.text('Take your seat'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('Skip'));
    await t.pump();
    await t.tap(find.text('Continue'));
    await t.pump();
    await t.tap(find.text('OK'));
    await t.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('FAVORITES'), findsNothing);
    await leave(t);
  });
}
