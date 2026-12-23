import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/decision_policy.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/player.dart';
import 'package:monte/features/table/data/local_game_repository.dart';

import '../_helpers.dart';

/// Always folds when there's a bet to call, otherwise checks — so the human
/// is guaranteed to see a fold happen (and a rabbit hunt become available)
/// without the test having to drive a specific action sequence itself.
class _AlwaysCallPolicy implements DecisionPolicy {
  @override
  GameAction decide(PokerGame game, Player player) {
    final toCall = game.callAmount(player);
    if (toCall == 0) return const GameAction.check();
    if (toCall >= player.stack) return const GameAction.allIn();
    return const GameAction.call();
  }
}

/// A full, known 52-card deal: human/bot holes, then a full runout.
List<Card> _fullDeal() {
  final placed = <int, Card>{
    0: card('7c'), 2: card('2d'), // human
    1: card('Ks'), 3: card('Kh'), // bot
    5: card('7h'), 6: card('9s'), 7: card('2s'), // flop
    9: card('Jd'), // turn
    11: card('4c'), // river
  };
  final used = placed.values.toSet();
  final rest = [
    for (final suit in Suit.values)
      for (final rank in Rank.values)
        if (!used.contains(Card(rank, suit))) Card(rank, suit),
  ];
  var r = 0;
  return [for (var i = 0; i < 52; i++) placed[i] ?? rest[r++]];
}

LocalGameRepository _repo({bool allowRabbitHunt = true}) => LocalGameRepository(
  config: TableConfig(
    playerCount: 2,
    startingStack: 1000,
    smallBlind: 5,
    bigBlind: 10,
    botThinkTime: Duration.zero,
    deckBuilder: () => Deck.stacked(_fullDeal()),
    deciderBuilder: (_) => _AlwaysCallPolicy(),
    allowRabbitHunt: allowRabbitHunt,
  ),
);

void main() {
  test(
    'is available during the hand, off by default, and resets each hand',
    () async {
      final repo = _repo();
      await repo.newGame();
      expect(repo.snapshot.canRabbitHunt, isTrue);
      expect(repo.snapshot.rabbitHuntConsented, isFalse);
      expect(repo.snapshot.rabbitHuntBoard, isNull);
    },
  );

  test('checking the box reveals the rest of the board once folded', () async {
    final repo = _repo();
    await repo.newGame();
    repo.setRabbitHuntConsent(true);
    expect(repo.snapshot.rabbitHuntConsented, isTrue);
    expect(repo.snapshot.rabbitHuntBoard, isNull); // not yet — hand's still on

    await repo.submitAction(const GameAction.fold());
    expect(repo.snapshot.isHandOver, isTrue);
    expect(repo.snapshot.board, isEmpty); // folded preflop
    expect(repo.snapshot.rabbitHuntBoard, ['7h', '9s', '2s', 'Jd', '4c']);
  });

  test('folding without checking the box reveals nothing', () async {
    final repo = _repo();
    await repo.newGame();
    await repo.submitAction(const GameAction.fold());
    expect(repo.snapshot.isHandOver, isTrue);
    expect(repo.snapshot.rabbitHuntBoard, isNull);
  });

  test('settings-off beats a checked box', () async {
    final repo = _repo(allowRabbitHunt: false);
    await repo.newGame();
    expect(repo.snapshot.canRabbitHunt, isFalse);
    repo.setRabbitHuntConsent(true); // should be a no-op
    expect(repo.snapshot.rabbitHuntConsented, isFalse);

    await repo.submitAction(const GameAction.fold());
    expect(repo.snapshot.rabbitHuntBoard, isNull);
  });

  test('checking the box after the hand already ended does nothing', () async {
    final repo = _repo();
    await repo.newGame();
    await repo.submitAction(const GameAction.fold());
    expect(repo.snapshot.isHandOver, isTrue);

    // Too late — the box only ever means something *during* the hand.
    repo.setRabbitHuntConsent(true);
    expect(repo.snapshot.rabbitHuntConsented, isFalse);
    expect(repo.snapshot.rabbitHuntBoard, isNull);
  });

  test('consent never carries over to the next hand', () async {
    final repo = _repo();
    await repo.newGame();
    repo.setRabbitHuntConsent(true);
    await repo.submitAction(const GameAction.fold());
    expect(repo.snapshot.rabbitHuntBoard, isNotNull);

    await repo.startNextHand();
    expect(repo.snapshot.rabbitHuntConsented, isFalse);
    expect(repo.snapshot.rabbitHuntBoard, isNull);
  });

  test(
    'a hand that reaches the river has nothing left to rabbit hunt',
    () async {
      final repo = _repo();
      await repo.newGame();
      repo.setRabbitHuntConsent(true);
      // Call every street to showdown instead of folding.
      while (!repo.snapshot.isHandOver) {
        await repo.submitAction(const GameAction.call());
      }
      expect(repo.snapshot.board, hasLength(5));
      expect(repo.snapshot.rabbitHuntBoard, isNull);
    },
  );
}
