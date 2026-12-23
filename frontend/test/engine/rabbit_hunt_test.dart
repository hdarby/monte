import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/player.dart';

import '../_helpers.dart';

void main() {
  group('Deck.peekRemaining', () {
    test('reports the cards in deal order without dealing them', () {
      final deck = Deck.stacked(cards('Ah Kd Qc Js Th'));
      expect(deck.peekRemaining(), cards('Ah Kd Qc Js Th'));
      expect(deck.remaining, 5); // nothing was actually dealt
      expect(deck.deal(), card('Ah')); // the real deal order is untouched
    });
  });

  group('PokerGame.rabbitHunt', () {
    // 4 hole cards (heads-up, 2 each), then burn+flop, burn+turn, burn+river.
    PokerGame headsUp() => PokerGame(
      players: [
        Player(id: 'p0', name: 'A', stack: 1000, isHuman: true),
        Player(id: 'p1', name: 'B', stack: 1000),
      ],
      smallBlind: 5,
      bigBlind: 10,
      deck: Deck.stacked(
        cards(
          '7c 2d Qh Jd ' // holes: A gets 7c Qh, B gets 2d Jd (dealing alternates)
          '2c ' // burn
          '3d 4h 5s ' // flop
          '6c ' // burn
          '7d ' // turn
          '8h ' // burn
          '9s', // river
        ),
      ),
    )..startHand();

    void checkItAround(PokerGame game) {
      // Button/small blind acts first preflop and must call, not check.
      game.applyAction(const GameAction.call());
      while (!game.isHandOver) {
        final p = game.currentPlayer;
        if (p == null) break;
        if (!game.canCheck(p)) break;
        game.applyAction(const GameAction.check());
      }
    }

    test('a preflop fold reveals the burns-skipped flop, turn and river', () {
      final game = headsUp();
      // Button (small blind) folds immediately instead of calling.
      game.applyAction(const GameAction.fold());
      expect(game.isHandOver, isTrue);
      expect(game.board, isEmpty); // nobody ever saw a flop

      expect(game.rabbitHunt(), cards('3d 4h 5s 7d 9s'));
    });

    test('folding on the turn only reveals the river', () {
      final game = headsUp();
      game.applyAction(const GameAction.call());
      while (game.round != BettingRound.turn && !game.isHandOver) {
        final p = game.currentPlayer;
        if (p == null) break;
        game.applyAction(const GameAction.check());
      }
      game.applyAction(const GameAction.fold());
      expect(game.isHandOver, isTrue);
      expect(game.board, cards('3d 4h 5s 7d')); // flop + turn were dealt

      expect(game.rabbitHunt(), cards('9s'));
    });

    test('a hand that actually reached the river has nothing left to hunt', () {
      final game = headsUp();
      checkItAround(game);
      expect(game.board, hasLength(5));
      expect(game.rabbitHunt(), isNull);
    });

    test('asserts against being called before the hand is over', () {
      final game = headsUp();
      expect(() => game.rabbitHunt(), throwsA(isA<AssertionError>()));
    });
  });
}
