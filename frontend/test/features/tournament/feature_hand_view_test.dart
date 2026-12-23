import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/game.dart' show BettingRound;
import 'package:monte/core/domain/engine/hand_evaluator.dart';
import 'package:monte/features/tournament/domain/chronicle/hand_replay.dart';
import 'package:monte/features/tournament/presentation/widgets/feature_hand_view.dart';

/// The "previous hand" dialog must show only the facts (roster, street-by-
/// street action, who won what) — no narrated analysis/commentary, which used
/// to appear here under a "BART'S TAKE" section.
void main() {
  testWidgets('shows street action and the result, never commentary', (
    tester,
  ) async {
    final winner = ReplaySeat(
      playerId: 'a',
      name: 'Ann',
      cards: const ['Ah', 'Kh'],
      position: TablePosition.button,
      startingStack: 5000,
      won: true,
      net: 400,
      styleLabel: null,
      foldedOn: null,
      finalRank: HandRank.pair,
    );
    final loser = ReplaySeat(
      playerId: 'b',
      name: 'Bob',
      cards: const ['Qd', 'Qs'],
      position: TablePosition.bigBlind,
      startingStack: 5000,
      won: false,
      net: -400,
      styleLabel: null,
      foldedOn: null,
      finalRank: HandRank.highCard,
    );
    final hand = HandReplay(
      pot: 800,
      bigBlind: 100,
      board: const ['Kd', '7s', '2c', '9h', '3d'],
      seats: [winner, loser],
      streets: [
        ReplayStreet(
          name: 'Preflop',
          round: BettingRound.preflop,
          boardAfter: const [],
          actions: [
            ReplayAction(
              playerId: 'a',
              name: 'Ann',
              position: TablePosition.button,
              type: ActionType.raise,
              street: BettingRound.preflop,
              amount: 300,
              potBefore: 150,
              toCall: 0,
              isAllIn: false,
            ),
          ],
          potAfter: 300,
          // Commentary is populated only by HandNarrator — ReplayBuilder's
          // output (what the dialog actually gets) leaves this empty, but set
          // it here anyway to prove the view itself never renders it even if
          // it were present.
          commentary: const ['Bart would have said something here.'],
        ),
      ],
      winnerName: 'Ann',
      winnerHand: 'Pair',
      loserName: 'Bob',
      loserHand: 'High Card',
      winnerRank: HandRank.pair,
      loserRank: HandRank.highCard,
      allIn: false,
      suckout: false,
      reachedRiver: false,
      headline: 'A strategic headline Bart would narrate',
      commentary: const ["This is Bart's closing take."],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FeatureHandView(hand: hand, bigBlind: 100)),
      ),
    );

    // The facts are shown.
    expect(find.text('Ann'), findsOneWidget);
    expect(find.text('Bob'), findsOneWidget);
    expect(find.textContaining('wins'), findsOneWidget);
    expect(find.textContaining('400'), findsWidgets);

    // Nothing resembling narrated analysis is rendered.
    expect(find.textContaining('Bart'), findsNothing);
    expect(find.text('A strategic headline Bart would narrate'), findsNothing);
  });
}
