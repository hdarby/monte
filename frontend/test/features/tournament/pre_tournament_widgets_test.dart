import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/ai/player_profiles.dart';
import 'package:monte/features/tournament/domain/pre_tournament.dart';
import 'package:monte/features/tournament/domain/tournament_snapshot.dart';
import 'package:monte/features/tournament/presentation/favorites_controller.dart';
import 'package:monte/features/tournament/presentation/widgets/lobby_widgets.dart';
import 'package:monte/features/tournament/presentation/widgets/pre_tournament_briefing.dart';
import 'package:monte/features/tournament/presentation/widgets/standings_panel.dart';
import 'package:monte/features/tournament/presentation/widgets/table_seating_reveal.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

StandingRow _row(
  int place,
  String name, {
  bool busted = false,
  int prize = 0,
}) => StandingRow(
  place: place,
  name: name,
  isHuman: false,
  chips: busted ? 0 : 50000 - place * 100,
  busted: busted,
  prize: prize,
);

LedgerEntry _career(int rank, {int won = 1000, int net = 500, int wins = 0}) =>
    LedgerEntry(
      key: 'k$rank',
      name: 'n$rank',
      won: won,
      net: net,
      wins: wins,
      played: 3,
      rank: rank,
    );

SeatingEntry _entry(
  String name, {
  LedgerEntry? career,
  bool human = false,
  bool favorite = false,
}) => SeatingEntry(
  name: name,
  isHuman: human,
  isFavorite: favorite,
  career: career,
  ranked: 10,
);

void main() {
  group('FavoritesPanel', () {
    Future<double> listHeight(WidgetTester tester, int n) async {
      await tester.pumpWidget(
        _host(
          SingleChildScrollView(
            child: FavoritesPanel(
              rows: [for (var i = 1; i <= n; i++) _row(i, 'Player $i')],
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(StandingsList)).height;
    }

    testWidgets('shows nothing when no favorite is in the field', (t) async {
      await t.pumpWidget(_host(const FavoritesPanel(rows: [])));
      expect(find.textContaining('FAVORITES'), findsNothing);
    });

    testWidgets('is titled with how many favorites are entered', (t) async {
      await listHeight(t, 3);
      expect(find.text('FAVORITES · 3'), findsOneWidget);
    });

    testWidgets('grows with the list up to 8 rows', (t) async {
      expect(await listHeight(t, 1), StandingsList.rowExtent);
      expect(await listHeight(t, 5), 5 * StandingsList.rowExtent);
      expect(await listHeight(t, 8), 8 * StandingsList.rowExtent);
    });

    testWidgets('stops at 8 rows and scrolls beyond that', (t) async {
      expect(FavoritesPanel.maxVisibleRows, 8);
      expect(await listHeight(t, 12), 8 * StandingsList.rowExtent);
      // Places 1-8 are on screen; the list is lazy, so 12 isn't built yet.
      // (Matched by place number: long names are abbreviated in the rows.)
      expect(find.text('1'), findsOneWidget);
      expect(find.text('8'), findsOneWidget);
      expect(find.text('12'), findsNothing);
      await t.drag(find.byType(StandingsList), const Offset(0, -2000));
      await t.pump();
      expect(find.text('12'), findsOneWidget);
      expect(find.text('1'), findsNothing);
    });

    testWidgets('a busted favorite shows as out with their prize', (t) async {
      await t.pumpWidget(
        _host(
          FavoritesPanel(
            rows: [_row(40, 'Gone Guy', busted: true, prize: 900)],
          ),
        ),
      );
      expect(find.textContaining('out'), findsOneWidget);
    });
  });

  group('PreTournamentBriefing', () {
    Widget briefing({List<String> favs = const [], VoidCallback? onTap}) =>
        _host(
          PreTournamentBriefing(
            structureName: 'WSOP Main Event',
            buyIn: 10000,
            entrants: 300,
            favoritesInField: favs,
            onContinue: onTap ?? () {},
          ),
        );

    testWidgets('shows the buy-in and the total prize pool', (t) async {
      await t.pumpWidget(briefing());
      expect(find.text('WSOP MAIN EVENT'), findsOneWidget);
      expect(find.text('\$10,000'), findsOneWidget); // buy-in
      expect(find.text('\$3,000,000'), findsOneWidget); // 10,000 x 300
    });

    testWidgets('lists the favorites who are entered', (t) async {
      await t.pumpWidget(briefing(favs: ['Dan Smith', 'Ann Ace']));
      expect(find.text('Dan Smith'), findsOneWidget);
      expect(find.text('Ann Ace'), findsOneWidget);
      expect(find.textContaining('· 2'), findsOneWidget);
    });

    testWidgets('says so when none of them are in', (t) async {
      await t.pumpWidget(briefing());
      expect(find.text('None of your favorites are entered.'), findsOneWidget);
    });

    testWidgets('continuing is one tap', (t) async {
      var taps = 0;
      await t.pumpWidget(briefing(onTap: () => taps++));
      await t.tap(find.text('Take your seat'));
      expect(taps, 1);
    });
  });

  group('TableSeatingReveal', () {
    final entries = [
      _entry('Ann Ace', career: _career(1, wins: 2)),
      _entry('You', human: true, career: _career(2, net: -50)),
      _entry('Bob Bet', career: _career(3), favorite: true),
      _entry('Newcomer', career: null),
    ];

    Future<void> pumpReveal(
      WidgetTester t, {
      VoidCallback? onContinue,
      Duration? interval,
    }) => t.pumpWidget(
      _host(
        interval == null
            ? TableSeatingReveal(
                entries: entries,
                onContinue: onContinue ?? () {},
              )
            : TableSeatingReveal(
                entries: entries,
                onContinue: onContinue ?? () {},
                interval: interval,
              ),
      ),
    );

    testWidgets('seats the first player at once and the rest every 3 s', (
      t,
    ) async {
      await pumpReveal(t);
      expect(find.text('Ann Ace'), findsOneWidget);
      expect(find.text('You (you)'), findsNothing);
      expect(
        find.text('1 of 4 seated'),
        findsNothing,
      ); // shown as part of a line
      expect(find.textContaining('1 of 4 seated'), findsOneWidget);

      await t.pump(const Duration(milliseconds: 2900));
      expect(find.text('You (you)'), findsNothing); // not yet

      await t.pump(const Duration(milliseconds: 100)); // 3.0 s
      expect(find.text('You (you)'), findsOneWidget);
      expect(find.text('Bob Bet'), findsNothing);

      await t.pump(const Duration(seconds: 3));
      expect(find.text('Bob Bet'), findsOneWidget);
      expect(find.text('Newcomer'), findsNothing);

      await t.pump(const Duration(seconds: 3));
      expect(find.text('Newcomer'), findsOneWidget);
      expect(find.textContaining('4 of 4 seated'), findsOneWidget);
    });

    testWidgets('unseated places show as open seats', (t) async {
      await pumpReveal(t);
      expect(find.text('Seat 2 — open'), findsOneWidget);
      expect(find.text('Seat 4 — open'), findsOneWidget);
      expect(find.text('Seat 1 — open'), findsNothing);
    });

    testWidgets('Continue stays disabled until everyone is seated', (t) async {
      var continued = 0;
      await pumpReveal(t, onContinue: () => continued++);
      await t.tap(find.text('Continue'), warnIfMissed: false);
      expect(continued, 0);

      await t.pump(const Duration(seconds: 9));
      await t.pumpAndSettle();
      await t.tap(find.text('Continue'));
      expect(continued, 1);
    });

    testWidgets('Skip seats everyone immediately', (t) async {
      await pumpReveal(t);
      await t.tap(find.text('Skip'));
      await t.pump();
      expect(find.text('Newcomer'), findsOneWidget);
      expect(find.text('Skip'), findsNothing);
    });

    testWidgets('shows rank, winnings, net and wins when there are any', (
      t,
    ) async {
      await pumpReveal(t);
      await t.tap(find.text('Skip'));
      await t.pumpAndSettle();
      expect(find.text('#1'), findsOneWidget);
      expect(find.text('#2'), findsOneWidget);
      expect(find.text('won \$1,000'), findsNWidgets(3));
      expect(find.text('net +\$500'), findsNWidgets(2));
      expect(find.text('net -\$50'), findsOneWidget);
      // Only Ann has won anything: one trophy, ×2.
      expect(find.text('×2'), findsOneWidget);
      expect(find.byIcon(Icons.emoji_events), findsOneWidget);
      // The unranked player has no numbers, not zeros.
      expect(find.text('no results yet'), findsOneWidget);
      // A favorite carries a star.
      expect(find.byIcon(Icons.star), findsOneWidget);
    });

    testWidgets('an empty table does not stall waiting for a timer', (t) async {
      await t.pumpWidget(
        _host(TableSeatingReveal(entries: const [], onContinue: () {})),
      );
      expect(find.textContaining('0 of 0 seated'), findsOneWidget);
      final b = t.widget<FilledButton>(find.byType(FilledButton));
      expect(b.onPressed, isNotNull);
    });
  });

  group('LobbyPlayerTile favorite checkbox', () {
    final profile = builtInProfiles.first;

    testWidgets('toggling it favorites without changing the selection', (
      t,
    ) async {
      var selectedChanges = 0;
      bool? favorited;
      await t.pumpWidget(
        _host(
          LobbyPlayerTile(
            profile: profile,
            selected: true,
            onChanged: (_) => selectedChanges++,
            favorite: false,
            onFavoriteChanged: (v) => favorited = v,
          ),
        ),
      );
      await t.tap(find.byKey(ValueKey('favorite-${profile.id}')));
      expect(favorited, isTrue);
      expect(selectedChanges, 0);
    });

    testWidgets('shows a filled star for a favorite', (t) async {
      await t.pumpWidget(
        _host(
          LobbyPlayerTile(
            profile: profile,
            selected: false,
            onChanged: (_) {},
            favorite: true,
            onFavoriteChanged: (_) {},
          ),
        ),
      );
      expect(find.byIcon(Icons.star), findsOneWidget);
      expect(find.byIcon(Icons.star_border), findsNothing);
    });

    testWidgets('without a handler there is no favorite control', (t) async {
      await t.pumpWidget(
        _host(
          LobbyPlayerTile(profile: profile, selected: false, onChanged: (_) {}),
        ),
      );
      expect(find.byType(Checkbox), findsOneWidget); // only "add to field"
    });
  });

  group('FavoritesController', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('persists favorites and reloads them in a fresh container', () async {
      final a = ProviderContainer();
      addTearDown(a.dispose);
      await a.read(favoritesControllerProvider.future);
      await a
          .read(favoritesControllerProvider.notifier)
          .setFavorite('P1', true);
      await a
          .read(favoritesControllerProvider.notifier)
          .setFavorite('P2', true);
      await a
          .read(favoritesControllerProvider.notifier)
          .setFavorite('P1', false);
      expect(a.read(favoritesControllerProvider).value, {'P2'});

      final b = ProviderContainer();
      addTearDown(b.dispose);
      expect(await b.read(favoritesControllerProvider.future), {'P2'});
    });

    test('starts empty', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(await c.read(favoritesControllerProvider.future), isEmpty);
    });
  });
}
