import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monte/core/domain/ai/player_profiles.dart';
import 'package:monte/features/tournament/domain/player_search.dart';
import 'package:monte/features/tournament/presentation/lobby_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('matchesPlayerSearch', () {
    final negreanu = builtInProfiles.firstWhere(
      (p) => p.name == 'Daniel Negreanu',
    );

    test('takes partial words in any order, ignoring case', () {
      expect(matchesPlayerSearch(negreanu, 'NEG dan'), isTrue);
      expect(matchesPlayerSearch(negreanu, '  '), isTrue);
      expect(matchesPlayerSearch(negreanu, 'daniel ivey'), isFalse);
    });

    test('searches the style as well as the name', () {
      final style = negreanu.archetype.replaceAll('_', ' ');
      expect(matchesPlayerSearch(negreanu, style), isTrue);
    });
  });

  group('lobby', () {
    Future<void> openLobby(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: LobbyScreen())),
      );
      await tester.pumpAndSettle();
    }

    final page = find.byType(CustomScrollView);

    testWidgets('search narrows the list and can be cleared', (t) async {
      await openLobby(t);
      await t.drag(page, const Offset(0, -600));
      await t.pumpAndSettle();

      await t.enterText(find.byType(TextField), 'negreanu');
      await t.pumpAndSettle();
      expect(find.text('Daniel Negreanu'), findsOneWidget);
      expect(find.textContaining('Recreational ('), findsNothing);

      await t.tap(find.byTooltip('Clear search'));
      await t.pumpAndSettle();
      expect(find.textContaining('Recreational ('), findsOneWidget);
    });

    testWidgets('says so when nobody matches', (t) async {
      await openLobby(t);
      await t.drag(page, const Offset(0, -600));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'zzzz');
      await t.pumpAndSettle();
      expect(find.text('No players match "zzzz".'), findsOneWidget);
    });

    testWidgets('the whole page scrolls and the search bar stays', (t) async {
      await openLobby(t);
      await t.drag(page, const Offset(0, -3000));
      await t.pumpAndSettle();
      expect(find.text('Structure'), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Register & play'), findsOneWidget);
    });
  });
}
