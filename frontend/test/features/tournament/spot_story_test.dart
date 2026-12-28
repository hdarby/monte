import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/hand_evaluator.dart';
import 'package:monte/features/tournament/domain/chronicle/hand_replay.dart';
import 'package:monte/features/tournament/domain/chronicle/spot_story.dart';

List<Card> _cards(List<String> codes) => [
  for (final c in codes) Card.fromCode(c),
];

ReplayAction _a(
  String id,
  ActionType type,
  BettingRound street, {
  int amount = 0,
  int potBefore = 0,
  TablePosition position = TablePosition.button,
}) => ReplayAction(
  playerId: id,
  name: id,
  position: position,
  type: type,
  street: street,
  amount: amount,
  potBefore: potBefore,
  toCall: 0,
  isAllIn: type == ActionType.allIn,
);

void main() {
  final holes = {
    'Al': _cards(['Ah', '5h']),
    'Bo': _cards(['Kd', '9c']),
  };
  final board = _cards(['Kh', '9h', '2s', '7h']);
  final codes = [for (final c in board) c.code];

  SpotStory story(List<ReplayAction> turn, {Set<String> visible = const {}}) =>
      SpotStory(
        visible: visible,
        streets: [
          ReplayStreet(
            name: 'Preflop',
            round: BettingRound.preflop,
            boardAfter: const [],
            potAfter: 500,
            actions: [
              _a(
                'Al',
                ActionType.raise,
                BettingRound.preflop,
                amount: 250,
                position: TablePosition.underTheGun,
              ),
              _a(
                'Bo',
                ActionType.call,
                BettingRound.preflop,
                amount: 150,
                position: TablePosition.bigBlind,
              ),
            ],
          ),
          ReplayStreet(
            name: 'Turn',
            round: BettingRound.turn,
            boardAfter: codes,
            potAfter: 2000,
            actions: turn,
          ),
        ],
        holes: holes,
        board: board,
        bigBlind: 100,
        nameOf: (id) => id,
        valueOf: (id, n) =>
            HandEvaluator.evaluate([...holes[id]!, ...board.take(n)]),
      );

  final overbet = [
    _a('Al', ActionType.allIn, BettingRound.turn, amount: 1500, potBefore: 500),
    _a('Bo', ActionType.fold, BettingRound.turn),
  ];

  test('a laydown carries the board, the size and whether it was right', () {
    final text = story(
      overbet,
      visible: {'Al'},
    ).laydown('Bo', BettingRound.turn);
    expect(text, contains('Bo had K♦9♣ (two pair)'));
    expect(text, contains('after calling a raise from under the gun'));
    expect(text, contains('K♥ 9♥ 2♠ 7♥ turn board (a flush possible)'));
    expect(text, contains('Al moved all-in for 15 BB (3x the pot)'));
    expect(text, contains('Good fold: Al had a flush'));
  });

  test('a hand that was never shown is not named', () {
    final text = story(overbet).laydown('Bo', BettingRound.turn)!;
    expect(text, contains('Al moved all-in'));
    expect(text, isNot(contains('flush.')));
    expect(text, isNot(contains('Good fold')));
  });

  test('a move says what it did, from where, and how it was answered', () {
    final spot = story(
      overbet,
    ).move('Leverage_Pressure', 'Al', BettingRound.turn)!;
    expect(spot.folded, isFalse);
    expect(spot.text, contains('after opening from under the gun'));
    expect(spot.text, contains('Bo folded'));
    expect(spot.text, isNot(contains('two pair, and')));
    expect(spot.text, isNot(contains('Bo folded two pair')));
    expect(spot.text, contains('whole stack'));
  });

  test('a folding move is marked as a fold and claims no purpose', () {
    final spot = story(
      overbet,
    ).move('Underbluff_Exploit', 'Bo', BettingRound.turn)!;
    expect(spot.folded, isTrue);
    expect(spot.text, contains('Bo folded after Al moved all-in'));
  });

  test('a street with no bet has no laydown to explain', () {
    expect(story(const []).laydown('Bo', BettingRound.turn), isNull);
  });

  test('board texture names the threats', () {
    expect(SpotStory.texture(_cards(['Ks', '7d', '2c'])), ['dry']);
    expect(SpotStory.texture(_cards(['Jh', 'Th', '9s'])), [
      'a flush draw',
      'a straight possible',
    ]);
    expect(SpotStory.texture(_cards(['Kh', 'Kd', '7c', '7s', '2d'])), [
      'double-paired',
    ]);
  });
}
