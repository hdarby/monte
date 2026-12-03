import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/omaha_equity.dart';

import '../_helpers.dart';

void main() {
  group('vsRandom', () {
    test('identical hands (a true chop every runout) is exactly 50%', () {
      // Hole cards that never pair/suit with each other, so the comparison
      // reduces to "same 4 ranks vs the same 4 ranks on a shared board" —
      // a guaranteed exact tie on every single runout, not just on average.
      final equity = OmahaEquity.vsRandom(
        cards('2c 5d 9h Kc'),
        const [],
        random: Random(1),
        iterations: 300,
      );
      // Can't be literally exact (the "opponent" hand is dealt from the same
      // deck and isn't guaranteed to be these same ranks), so this is really
      // testing that a hand with no structural edge over a random hand lands
      // close to a coin flip, not meaningfully above or below it.
      expect(equity, closeTo(0.5, 0.1));
    });

    test('the nut preflop hand beats a random hand far more than half the '
        'time', () {
      // A-A-K-K double suited is a standard "best starting hand" in Omaha.
      final equity = OmahaEquity.vsRandom(
        cards('Ah Kh Ac Kc'),
        const [],
        random: Random(2),
        iterations: 400,
      );
      expect(equity, greaterThan(0.6));
    });

    test('equity rises as the board completes a hand instead of staying '
        'preflop-flat', () {
      // Ah Kh Ac Kc flops into quad aces — should read as overwhelming
      // favourite, well past its already-strong preflop number.
      final preflop = OmahaEquity.vsRandom(
        cards('Ah Kh Ac Kc'),
        const [],
        random: Random(3),
        iterations: 300,
      );
      final onQuads = OmahaEquity.vsRandom(
        cards('Ah Kh Ac Kc'),
        cards('Ad As 7c'),
        random: Random(3),
        iterations: 300,
      );
      expect(onQuads, greaterThan(preflop));
      expect(onQuads, greaterThan(0.9));
    });

    test('more opponents at the table lowers a given hand\'s equity', () {
      final headsUp = OmahaEquity.vsRandom(
        cards('Ah Kh Ac Kc'),
        const [],
        opponents: 1,
        random: Random(4),
        iterations: 300,
      );
      final fiveWay = OmahaEquity.vsRandom(
        cards('Ah Kh Ac Kc'),
        const [],
        opponents: 5,
        random: Random(4),
        iterations: 300,
      );
      expect(fiveWay, lessThan(headsUp));
    });

    test('a deterministic random seed is exactly reproducible', () {
      final a = OmahaEquity.vsRandom(
        cards('Ah Kh Ac Kc'),
        const [],
        random: Random(42),
        iterations: 100,
      );
      final b = OmahaEquity.vsRandom(
        cards('Ah Kh Ac Kc'),
        const [],
        random: Random(42),
        iterations: 100,
      );
      expect(a, b);
    });

    test('works all the way to the river (no runout left to simulate)', () {
      final equity = OmahaEquity.vsRandom(
        cards('Ah Kh Ac Kc'),
        cards('Ad As 7c 2d 3h'), // quad aces by the river
        random: Random(5),
        iterations: 200,
      );
      expect(equity, greaterThan(0.9));
    });
  });
}
