import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/ai/seven_deuce_aware_decider.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/decision_policy.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/player.dart';

import '../_helpers.dart';

/// Always folds to any bet, regardless of hand — isolates the wrapper's own
/// behavior from whatever the real inner policy would have done.
class _AlwaysFoldPolicy implements DecisionPolicy {
  @override
  GameAction decide(PokerGame game, Player player) => const GameAction.fold();
}

PokerGame _headsUpFacingABet({required List<Card> heroHole, int toCall = 20}) {
  final hero = Player(id: 'hero', name: 'Hero', stack: 1000, isHuman: true)
    ..hole.addAll(heroHole);
  final villain = Player(id: 'villain', name: 'Villain', stack: 1000)
    ..hole.addAll([card('Ah'), card('Kh')])
    ..currentBet = toCall;
  final game = PokerGame(
    players: [hero, villain],
    smallBlind: 5,
    bigBlind: 10,
    deck: Deck(random: Random(1)),
  );
  game.board.addAll([card('2h'), card('9c'), card('Jd')]);
  game.round = BettingRound.flop;
  game.currentBet = toCall;
  return game;
}

void main() {
  group('SevenDeuceAwareDecider', () {
    test('never overrides a fold once a flop is out', () {
      final game = _headsUpFacingABet(heroHole: [card('7c'), card('2d')]);
      game.board.addAll([card('Kd')]); // board already has cards -> not preflop
      final decider = SevenDeuceAwareDecider(
        _AlwaysFoldPolicy(),
        () => true,
        random: Random(1),
      );
      final action = decider.decide(game, game.players.first);
      expect(action.type, ActionType.fold);
    });

    test('leaves a non-7-2 fold alone even when the bounty is live', () {
      final game = PokerGame(
        players: [
          Player(id: 'hero', name: 'Hero', stack: 1000, isHuman: true)
            ..hole.addAll([card('Ac'), card('Kd')]),
          Player(id: 'villain', name: 'Villain', stack: 1000)
            ..hole.addAll([card('Qh'), card('Qs')])
            ..currentBet = 20,
        ],
        smallBlind: 5,
        bigBlind: 10,
        deck: Deck(random: Random(1)),
      )..currentBet = 20;
      final decider = SevenDeuceAwareDecider(
        _AlwaysFoldPolicy(),
        () => true,
        random: Random(1),
      );
      for (var i = 0; i < 50; i++) {
        expect(decider.decide(game, game.players.first).type, ActionType.fold);
      }
    });

    test('never plays on when the bounty is not live', () {
      final results = <ActionType>{};
      for (var seed = 0; seed < 200; seed++) {
        final game = PokerGame(
          players: [
            Player(id: 'hero', name: 'Hero', stack: 1000, isHuman: true)
              ..hole.addAll([card('7c'), card('2d')]),
            Player(id: 'villain', name: 'Villain', stack: 1000)
              ..hole.addAll([card('Ah'), card('Ad')])
              ..currentBet = 20,
          ],
          smallBlind: 5,
          bigBlind: 10,
          deck: Deck(random: Random(seed)),
        )..currentBet = 20;
        final decider = SevenDeuceAwareDecider(
          _AlwaysFoldPolicy(),
          () => false,
          random: Random(seed),
        );
        results.add(decider.decide(game, game.players.first).type);
      }
      expect(results, {ActionType.fold});
    });

    test(
      'sometimes plays on with 7-2 offsuit, cheaply priced, when the bounty is live',
      () {
        final results = <ActionType>{};
        for (var seed = 0; seed < 200; seed++) {
          final game = PokerGame(
            players: [
              Player(id: 'hero', name: 'Hero', stack: 1000, isHuman: true)
                ..hole.addAll([card('7c'), card('2d')])
                ..totalContributed = 100,
              Player(id: 'villain', name: 'Villain', stack: 1000)
                ..hole.addAll([card('Ah'), card('Ad')])
                ..currentBet = 20
                ..totalContributed = 120,
            ],
            smallBlind: 5,
            bigBlind: 10,
            deck: Deck(random: Random(seed)),
          )..currentBet = 20; // 20 to call into a 220 pot — very cheap
          final decider = SevenDeuceAwareDecider(
            _AlwaysFoldPolicy(),
            () => true,
            random: Random(seed),
          );
          results.add(decider.decide(game, game.players.first).type);
        }
        // Both outcomes should actually occur — it's a dice roll, not an
        // auto-call, and not a no-op either.
        expect(results, {ActionType.fold, ActionType.call});
      },
    );
  });
}
