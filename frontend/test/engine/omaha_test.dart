import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/hand_evaluator.dart';
import 'package:monte/core/domain/engine/player.dart';

import '../_helpers.dart';

void main() {
  group('dealing', () {
    test('Omaha deals 4 hole cards; Hold\'em still deals 2', () {
      final holdem = PokerGame(
        players: [
          Player(id: 'p0', name: 'A', stack: 1000, isHuman: true),
          Player(id: 'p1', name: 'B', stack: 1000),
        ],
        smallBlind: 5,
        bigBlind: 10,
        deck: Deck(random: Random(1)),
      )..startHand();
      for (final p in holdem.players) {
        expect(p.hole, hasLength(2));
      }

      final plo = PokerGame(
        players: [
          Player(id: 'p0', name: 'A', stack: 1000, isHuman: true),
          Player(id: 'p1', name: 'B', stack: 1000),
        ],
        smallBlind: 5,
        bigBlind: 10,
        gameType: GameType.omahaHi,
        deck: Deck(random: Random(1)),
      )..startHand();
      for (final p in plo.players) {
        expect(p.hole, hasLength(4));
      }
    });
  });

  group('evaluateHole dispatches on gameType', () {
    test('an Omaha game scores showdown hands the Omaha way', () {
      final game = PokerGame(
        players: [
          Player(id: 'p0', name: 'A', stack: 1000, isHuman: true)
            ..hole.addAll(cards('Ah Kc Qd Jc')),
          Player(id: 'p1', name: 'B', stack: 1000)
            ..hole.addAll(cards('7c 2d 9h 4s')),
        ],
        smallBlind: 5,
        bigBlind: 10,
        gameType: GameType.omahaHi,
        deck: Deck.stacked(const []),
      );
      game.board.addAll(cards('2h 3h 4h 5h 6s'));
      // Only 1 heart in p0's hole (Ah) — can never complete a flush in Omaha
      // however many hearts sit on the board (see hand_evaluator_test.dart).
      expect(
        game.evaluateHole(game.players[0].hole).rank,
        isNot(HandRank.flush),
      );
    });
  });

  group('pot-limit betting cap', () {
    PokerGame plo({int smallBlind = 5, int bigBlind = 10, int stack = 1000}) =>
        PokerGame(
          players: [
            Player(id: 'p0', name: 'A', stack: stack, isHuman: true),
            Player(id: 'p1', name: 'B', stack: stack),
          ],
          smallBlind: smallBlind,
          bigBlind: bigBlind,
          gameType: GameType.omahaHi,
          deck: Deck(random: Random(3)),
        )..startHand();

    test('the opening raise is capped at the pot, not the whole stack', () {
      final game = plo();
      // Heads-up: button/SB acts first preflop. Pot before acting is
      // 5 + 10 = 15; to call is 10 - 5 = 5. Max raise-to = currentBet(10) +
      // pot(15) + toCall(5) = 30 — a long way short of the 1000-chip stack.
      final p = game.currentPlayer!;
      expect(game.maxRaiseTo(p), 30);
      expect(game.maxRaiseTo(p), lessThan(game.players[0].stack));
    });

    test(
      'a no-limit Hold\'em game at the same spot allows shoving instead',
      () {
        final game = PokerGame(
          players: [
            Player(id: 'p0', name: 'A', stack: 1000, isHuman: true),
            Player(id: 'p1', name: 'B', stack: 1000),
          ],
          smallBlind: 5,
          bigBlind: 10,
          deck: Deck(random: Random(3)),
        )..startHand();
        final p = game.currentPlayer!;
        expect(game.maxRaiseTo(p), p.currentBet + p.stack); // the whole stack
      },
    );

    test('raising beyond the pot-limit cap is silently clamped down', () {
      final game = plo();
      final p = game.currentPlayer!;
      final cap = game.maxRaiseTo(p);
      game.applyAction(GameAction.raise(cap + 500)); // tries to overshoot
      expect(p.currentBet, cap);
    });

    test('the cap grows as the pot grows on later streets', () {
      final game = plo(stack: 100000);
      // Call around to the flop without raising, so the cap reflects a
      // bigger, real pot rather than just the preflop blinds.
      while (game.round == BettingRound.preflop && !game.isHandOver) {
        final p = game.currentPlayer;
        if (p == null) break;
        game.applyAction(
          game.canCheck(p) ? const GameAction.check() : const GameAction.call(),
        );
      }
      expect(game.round, BettingRound.flop);
      final p = game.currentPlayer!;
      // Preflop pot was 20 (10+10 after the call); postflop, nobody has bet
      // yet, so the max *bet* (not raise) is exactly that pot.
      expect(game.maxRaiseTo(p), 20);
    });
  });

  group('busted seats', () {
    test(
      'a busted seat never reaches an Omaha showdown as a ghost contender',
      () {
        // A busted (0-stack) seat is never removed outright — cash tables keep
        // it seated (see `StandUpTracker`) — so it isn't among `startHand`'s
        // dealt-in `active` players and never gets hole cards. Before
        // `startHand` also folded it, it still read as `inHand` (not folded),
        // so a hand reaching showdown with it still seated tried to evaluate
        // its empty hole — harmless in Hold'em (an empty-hole evaluate just
        // scores the board), but `evaluateOmaha` asserts at least 2 hole
        // cards and crashed on it.
        final game = PokerGame(
          players: [
            Player(id: 'p0', name: 'A', stack: 1000, isHuman: true),
            Player(id: 'p1', name: 'B', stack: 1000),
            Player(id: 'ghost', name: 'Busted', stack: 0),
          ],
          smallBlind: 5,
          bigBlind: 10,
          gameType: GameType.omahaHi,
          deck: Deck(random: Random(7)),
        )..startHand();

        final ghost = game.players.firstWhere((p) => p.id == 'ghost');
        expect(ghost.inHand, isFalse);
        expect(ghost.hole, isEmpty);

        var guard = 0;
        while (!game.isHandOver && guard++ < 200) {
          final p = game.currentPlayer;
          if (p == null) break;
          game.applyAction(
            game.canCheck(p)
                ? const GameAction.check()
                : const GameAction.call(),
          );
        }
        expect(game.isHandOver, isTrue);
      },
    );
  });
}
