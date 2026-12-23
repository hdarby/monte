import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/bot.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/player.dart';

import '../_helpers.dart';

void main() {
  group('straddle', () {
    PokerGame fourHanded() => PokerGame(
      players: [
        Player(id: 'p0', name: 'Button', stack: 1000, isHuman: true),
        Player(id: 'p1', name: 'SB', stack: 1000),
        Player(id: 'p2', name: 'BB', stack: 1000),
        Player(id: 'p3', name: 'UTG', stack: 1000),
      ],
      smallBlind: 5,
      bigBlind: 10,
      deck: Deck(random: Random(7)),
    );

    test('posts from the seat left of the big blind and raises the bet', () {
      final game = fourHanded()
        ..startHand(straddlePlayerId: 'p3', straddleAmount: 20);

      final straddler = game.players.firstWhere((p) => p.id == 'p3');
      expect(straddler.currentBet, 20);
      expect(game.currentBet, 20);
      expect(game.minRaise, 20);
      // Button is left of the straddler, so action opens there.
      expect(game.currentPlayer?.id, 'p0');
    });

    test('the straddler, not the big blind, closes the action', () {
      final game = fourHanded()
        ..startHand(straddlePlayerId: 'p3', straddleAmount: 20);

      // Everyone just calls the straddle around.
      while (game.round == BettingRound.preflop && !game.isHandOver) {
        final current = game.currentPlayer;
        if (current == null) break;
        if (current.id == 'p3') {
          // The straddler's turn arrives last, once everyone else has
          // called — checking is illegal (they're not the only forced bet
          // left unmatched elsewhere), so call their own amount closes it.
          expect(game.canCheck(current), isTrue);
          game.applyAction(const GameAction.check());
          break;
        }
        game.applyAction(const GameAction.call());
      }

      expect(game.round, isNot(BettingRound.preflop));
    });

    test('no straddle: the big blind still closes the action as normal', () {
      final game = fourHanded()..startHand();
      expect(game.currentBet, 10);
      // First action is left of the big blind, as always.
      expect(game.currentPlayer?.id, 'p3');
    });

    test('an unnamed/busted straddle seat is silently ignored', () {
      final game = fourHanded()
        ..startHand(straddlePlayerId: 'does_not_exist', straddleAmount: 20);
      expect(game.currentBet, 10); // falls back to a normal blind-only hand
    });
  });

  group('bomb pot', () {
    PokerGame threeHanded() => PokerGame(
      players: [
        Player(id: 'p0', name: 'A', stack: 1000, isHuman: true),
        Player(id: 'p1', name: 'B', stack: 1000),
        Player(id: 'p2', name: 'C', stack: 1000),
      ],
      smallBlind: 5,
      bigBlind: 10,
      deck: Deck(random: Random(3)),
    );

    test(
      'skips blinds and the preflop round, dealing straight to the flop',
      () {
        final game = threeHanded()..startHand(bombPot: true, bombPotAnte: 50);

        expect(game.round, BettingRound.flop);
        expect(game.board.length, 3);
        expect(game.currentBet, 0);
        for (final p in game.players) {
          expect(p.currentBet, 0); // the ante is dead money, not a live bet
          expect(p.stack, 950); // 1000 - 50 ante
        }
        expect(game.pot, 150);
      },
    );

    test('a short stack antes what it has and goes all-in', () {
      final game = PokerGame(
        players: [
          Player(id: 'p0', name: 'A', stack: 1000, isHuman: true),
          Player(id: 'p1', name: 'B', stack: 30),
          Player(id: 'p2', name: 'C', stack: 1000),
        ],
        smallBlind: 5,
        bigBlind: 10,
        deck: Deck(random: Random(3)),
      )..startHand(bombPot: true, bombPotAnte: 50);

      final shortStack = game.players.firstWhere((p) => p.id == 'p1');
      expect(shortStack.stack, 0);
      expect(shortStack.isAllIn, isTrue);
      // Dead money only (ante), not totalContributed: 50 + 50 + 30.
      expect(game.pot, 130);
    });

    test('a full hand plays to completion from a bomb pot start', () {
      final bot = BotStrategy(random: Random(11));
      final game = threeHanded()..startHand(bombPot: true, bombPotAnte: 50);
      var guard = 0;
      while (!game.isHandOver) {
        final current = game.currentPlayer;
        if (current == null) break;
        game.applyAction(bot.decide(game, current));
        if (++guard > 200) fail('Bomb pot hand did not terminate');
      }
      expect(game.isHandOver, isTrue);
      final total = game.players.fold<int>(0, (s, p) => s + p.stack);
      expect(total, 3000); // chips conserved
    });
  });

  group('covering an all-in (the "who actually won" signal)', () {
    // The stand-up side game decides who's "off the hook" from
    // `HandResult.netWon`, specifically *not* `amountWon` — a real bug once:
    // a bigger stack that covers a short all-in and *loses* still gets
    // `amountWon > 0`, purely from the excess of their own raise the short
    // stack couldn't match coming back uncalled. `netWon` correctly nets
    // that return out, leaving only chips genuinely won from an opponent.
    test(
      'the covering stack gets amountWon > 0 but netWon <= 0 when it loses',
      () {
        // Big (1000) raises to 500 preflop; Short (200) can only go all-in
        // for its stack, so 300 of Big's raise returns uncalled. Short's
        // pocket aces beat Big's 7-2 at a blank-board showdown.
        final big = Player(id: 'big', name: 'Big', stack: 1000, isHuman: true)
          ..hole.addAll([card('7c'), card('2d')]);
        final short = Player(id: 'short', name: 'Short', stack: 200)
          ..hole.addAll([card('Ah'), card('Ad')]);
        final game = PokerGame(
          players: [big, short],
          smallBlind: 5,
          bigBlind: 10,
          deck: Deck.stacked([
            ...[card('7c'), card('Ah'), card('2d'), card('Ad')], // holes
            card('Kd'), // burn
            card('Kc'), card('9s'), card('4h'), // flop
            card('Qs'), // burn
            card('Jd'), // turn
            card('Th'), // burn
            card('6h'), // river
          ]),
        )..startHand();

        // Heads-up: the button (Big) posts the small blind and acts first
        // preflop. Big raises to 500; Short can only call all-in for 200.
        game.applyAction(GameAction.raise(500));
        expect(game.currentPlayer?.id, 'short');
        game.applyAction(const GameAction.allIn());

        while (!game.isHandOver) {
          final current = game.currentPlayer;
          if (current == null) break;
          game.applyAction(const GameAction.check());
        }

        final bigResult = game.results.firstWhere((r) => r.player.id == 'big');
        final shortResult = game.results.firstWhere(
          (r) => r.player.id == 'short',
        );
        expect(bigResult.amountWon, greaterThan(0)); // got its excess back
        expect(
          bigResult.netWon,
          lessThanOrEqualTo(0),
        ); // won nothing from Short
        expect(shortResult.netWon, greaterThan(0)); // the actual winner
      },
    );
  });
}
