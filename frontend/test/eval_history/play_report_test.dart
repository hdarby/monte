import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/hand_history.dart';
import 'package:monte/features/eval_history/domain/eval_hand.dart';
import 'package:monte/features/eval_history/domain/human_profile.dart';
import 'package:monte/features/eval_history/domain/play_report.dart';
import 'package:monte/features/eval_history/presentation/session_review_screen.dart';

/// Heads-up to the flop, where the human bets with nothing and wins.
EvalHand _bluff(int number, String event) {
  EvalHandPlayer seat(int offset, String model, List<String> cards) =>
      EvalHandPlayer(
        id: 'e$offset',
        name: model,
        modelId: model,
        modelLabel: model,
        position: positionLabel(offset, 2),
        seatsFromButton: offset,
        holeCards: cards,
        startingStack: 1000,
        finalStack: offset == 0 ? 1010 : 990,
        folded: offset != 0,
      );
  ActionRecord act(int who, BettingRound street, ActionType type, int pot) =>
      ActionRecord(
        playerId: 'e$who',
        street: street,
        type: type,
        amount: 10,
        potAfter: pot,
      );
  return EvalHand(
    handNumber: number,
    sessionId: event,
    smallBlind: 5,
    bigBlind: 10,
    players: [
      seat(0, 'human', ['As', 'Kd']),
      seat(1, 'AM', ['7c', '7d']),
    ],
    actions: [
      act(0, BettingRound.preflop, ActionType.call, 20),
      act(1, BettingRound.preflop, ActionType.check, 20),
      act(1, BettingRound.flop, ActionType.check, 20),
      act(0, BettingRound.flop, ActionType.bet, 30),
      act(1, BettingRound.flop, ActionType.fold, 30),
    ],
    board: const ['2h', '5s', '9c'],
    results: const [HandResultRecord(playerId: 'e0', amountWon: 30)],
  );
}

void main() {
  final hands = [for (var i = 0; i < 10; i++) _bluff(i, i < 4 ? 'old' : 'new')];

  test('has the three sections, before and after', () {
    final md = PlayReport.markdown(
      hands,
      eventId: 'new',
      amateurIds: {'AM'},
      proIds: {'PRO'},
    );
    expect(md, contains('## Your numbers'));
    expect(md, contains('## You, the pros and the amateurs'));
    expect(md, contains('## Your leaks'));
    expect(md, contains('6 hands this event'));
    expect(md, contains('10 recorded in all'));
    expect(md, contains('### Bluffing too often (early read)'));
    expect(md, contains('10 of 10 with an amateur in'));
  });

  test('adds result, goal, position, depth and costly hands', () {
    final longer = [
      for (var i = 0; i < 16; i++) _bluff(i, i < 10 ? 'old' : 'new'),
    ];
    final md = PlayReport.markdown(
      longer,
      eventId: 'new',
      amateurIds: {'AM'},
      proIds: {'PRO'},
      place: 3,
      entrants: 9,
    );
    expect(md, contains('**Finished 3rd of 9.**'));
    // Every old hand was a bluff, so that was the goal, and it was missed.
    expect(md, contains('Last goal: No more than 25% of your bets'));
    expect(md, contains('**not met**'));
    expect(md, contains('## By position'));
    expect(md, contains('| 60 bb and up | 16 |'));
  });

  test('writes a costly hand out with the cards that stayed in', () {
    final out = StringBuffer();
    PlayReport.writeHand(out, _bluff(1, 'x'));
    expect('$out', contains('### As Kd from'));
    expect('$out', contains('- **Flop** (2h 5s 9c): AM check, you bet 1 bb'));
  });

  testWidgets('renders on the report screen', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SessionReviewScreen(
          title: 'How you played',
          markdown: PlayReport.markdown(
            hands,
            eventId: 'new',
            amateurIds: {'AM'},
            proIds: {'PRO'},
          ),
        ),
      ),
    );
    expect(find.text('How you played'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('says so when nothing stands out', () {
    final none = HumanProfile.of(const []);
    expect(PlayReport.leaks(none, none), isEmpty);
  });
}
