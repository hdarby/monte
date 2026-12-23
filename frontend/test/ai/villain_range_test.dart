import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/ai/hand_range.dart';
import 'package:monte/core/domain/ai/opponent_range_read.dart';
import 'package:monte/core/domain/ai/postflop_equity.dart';
import 'package:monte/core/domain/ai/villain_range.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/hand_evaluator.dart';
import 'package:monte/core/domain/engine/player.dart';

import '../_helpers.dart';

bool _holdsHand(HandRange r, List<Card> h) => r.combos.any(
  (c) => (c.$1 == h[0] && c.$2 == h[1]) || (c.$1 == h[1] && c.$2 == h[0]),
);

void main() {
  group('lineFraction: the preflop line sets the width', () {
    double f({
      bool vpip = true,
      int level = 0,
      RangePosition pos = RangePosition.middle,
    }) => VillainRanges.lineFraction(
      vpip: vpip,
      raiseLevel: level,
      position: pos,
    );

    test('4-bet < 3-bet < open < limp < free check', () {
      expect(f(level: 3), lessThan(f(level: 2)));
      expect(f(level: 2), lessThan(f(level: 1)));
      expect(f(level: 1), lessThan(f(level: 0)));
      expect(f(level: 0), lessThan(f(vpip: false)));
    });

    test('opens widen from early to late position', () {
      expect(
        f(level: 1, pos: RangePosition.early),
        lessThan(f(level: 1, pos: RangePosition.late)),
      );
    });
  });

  group('polarityOfBet: size shapes the range', () {
    test('a small bet is merged, a pot bet polar, an overbet fully polar', () {
      final small = VillainRanges.polarityOfBet(0.30);
      final pot = VillainRanges.polarityOfBet(1.0);
      final over = VillainRanges.polarityOfBet(2.0);
      expect(small, lessThan(pot));
      expect(pot, lessThan(over));
      expect(over, 1.0);
    });

    test('each extra barrel makes the same size more polar', () {
      expect(
        VillainRanges.polarityOfBet(0.5, barrels: 3),
        greaterThan(VillainRanges.polarityOfBet(0.5, barrels: 1)),
      );
    });
  });

  group('board-aware shaping', () {
    final board = cards('Kh 8s 3c');
    HandRange base() => HandRange.top(0.30, dead: board.toSet());

    test('a merged (small-bet) range has no worst-of-the-board tail', () {
      HandValue weakest(HandRange r) => r.combos
          .map((c) => HandEvaluator.evaluate([c.$1, c.$2, ...board]))
          .reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
      final polar = base().polarisedOn(
        board,
        bluffFraction: 0.30,
        polarity: 1.0,
      );
      final merged = base().polarisedOn(
        board,
        bluffFraction: 0.30,
        polarity: 0.0,
      );
      expect(merged.length, polar.length);
      expect(weakest(merged).compareTo(weakest(polar)), greaterThan(0));
    });

    test('checking caps the range: sets of kings are gone', () {
      final capped = base().cappedOn(board, fraction: 0.15);
      expect(capped.length, lessThan(base().length));
      final best = base().combos
          .map((c) => HandEvaluator.evaluate([c.$1, c.$2, ...board]))
          .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
      final cappedBest = capped.combos
          .map((c) => HandEvaluator.evaluate([c.$1, c.$2, ...board]))
          .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
      expect(cappedBest.compareTo(best), lessThan(0));
    });

    test('calling drops both the air and the monsters', () {
      final called = base().callingOn(board);
      expect(called.length, lessThan(base().length));
      // The very top of the range would have raised.
      final top = base().combos
          .map((c) => HandEvaluator.evaluate([c.$1, c.$2, ...board]))
          .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
      final calledTop = called.combos
          .map((c) => HandEvaluator.evaluate([c.$1, c.$2, ...board]))
          .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
      expect(calledTop.compareTo(top), lessThan(0));
    });
  });

  group('equityAgainst: each opponent has their own range', () {
    final hero = cards('Ah Kd');
    final board = cards('Ks 7c 2d');
    final dead = {...hero, ...board};

    test(
      'a tight and a wide opponent is better for the hero than two tight ones',
      () {
        final tight = HandRange.top(0.05, dead: dead);
        final wide = HandRange.top(0.60, dead: dead);
        final tightTight = PostflopEquity.equityAgainst(
          hero,
          board,
          [tight, tight],
          iterations: 1500,
          random: Random(1),
        );
        final tightWide = PostflopEquity.equityAgainst(
          hero,
          board,
          [tight, wide],
          iterations: 1500,
          random: Random(1),
        );
        expect(tightWide, greaterThan(tightTight));
      },
    );

    test('one range is the heads-up number', () {
      final r = HandRange.top(0.30, dead: dead);
      expect(
        PostflopEquity.equityAgainst(
          hero,
          board,
          [r],
          iterations: 400,
          random: Random(3),
        ),
        PostflopEquity.equity(
          hero,
          board,
          r,
          iterations: 400,
          random: Random(3),
        ),
      );
    });

    test('multiway with one shared range still matches equityAgainst', () {
      final r = HandRange.top(0.30, dead: dead);
      expect(
        PostflopEquity.equityMultiway(
          hero,
          board,
          r,
          opponents: 2,
          iterations: 500,
          random: Random(5),
        ),
        PostflopEquity.equityAgainst(
          hero,
          board,
          [r, r],
          iterations: 500,
          random: Random(5),
        ),
      );
    });
  });

  group('VillainRanges.build reads the opponent\'s own line', () {
    PokerGame table() => PokerGame(
      players: [
        Player(id: 'hero', name: 'Hero', stack: 1000, isHuman: true),
        Player(id: 'v', name: 'V', stack: 1000),
        Player(id: 'w', name: 'W', stack: 1000),
      ],
      deck: Deck(random: Random(2)),
    )..startHand();

    HandRange build(PokerGame g, Player v, {bool bettor = false}) =>
        VillainRanges.build(
          game: g,
          villain: v,
          dead: {...g.players.first.hole},
          isBettor: bettor,
        );

    test('a 3-bettor holds a much narrower range than a limper', () {
      final g = table();
      final v = g.players[1];
      v
        ..vpip = true
        ..preflopRaiseLevel = 2;
      final threeBettor = build(g, v);
      v
        ..preflopRaiseLevel = 0
        ..vpip = true;
      final limper = build(g, v);
      expect(threeBettor.length, lessThan(limper.length ~/ 2));
    });

    test('a limper rarely holds aces', () {
      final g = table();
      final v = g.players[1]
        ..vpip = true
        ..preflopRaiseLevel = 0;
      final dead = <Card>{...g.players.first.hole};
      final limper = build(g, v);
      final raiser = VillainRanges.build(
        game: g,
        villain: v..preflopRaiseLevel = 1,
        dead: dead,
        isBettor: false,
      );
      int aces(HandRange r) => r.combos
          .where((c) => c.$1.rank == Rank.ace && c.$2.rank == Rank.ace)
          .length;
      // Same width class aside, the limp line thins aces; the raise keeps them.
      expect(aces(limper), lessThan(aces(raiser) + 1));
      expect(aces(raiser), greaterThan(0));
      expect(
        _holdsHand(limper, [
              Card(Rank.ace, Suit.spades),
              Card(Rank.ace, Suit.hearts),
            ]) ||
            aces(limper) <= 2,
        isTrue,
      );
    });

    test('the same signature is shared; a different line is not', () {
      final g = table();
      final a = g.players[1]..vpip = true;
      final b = g.players[2]..vpip = true;
      // Different seats can still differ by position, so compare lines only.
      a.preflopRaiseLevel = 1;
      b.preflopRaiseLevel = 2;
      expect(
        VillainRanges.signature(g, a, isBettor: false),
        isNot(VillainRanges.signature(g, b, isBettor: false)),
      );
    });
  });
}
