import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/hand_evaluator.dart';

import '_helpers.dart';

void main() {
  group('HandEvaluator category detection', () {
    test('straight flush', () {
      final v = HandEvaluator.evaluate(cards('9s 8s 7s 6s 5s'));
      expect(v.rank, HandRank.straightFlush);
      expect(v.tiebreakers.first, 9);
    });

    test('wheel straight flush (A-5)', () {
      final v = HandEvaluator.evaluate(cards('As 2s 3s 4s 5s'));
      expect(v.rank, HandRank.straightFlush);
      expect(v.tiebreakers.first, 5, reason: 'ace plays low, five is high');
    });

    test('four of a kind', () {
      final v = HandEvaluator.evaluate(cards('Qs Qd Qh Qc 3s'));
      expect(v.rank, HandRank.fourOfAKind);
    });

    test('full house', () {
      final v = HandEvaluator.evaluate(cards('Ks Kd Kh 7c 7s'));
      expect(v.rank, HandRank.fullHouse);
    });

    test('flush', () {
      final v = HandEvaluator.evaluate(cards('Ah Jh 9h 6h 2h'));
      expect(v.rank, HandRank.flush);
    });

    test('wheel straight', () {
      final v = HandEvaluator.evaluate(cards('Ad 2c 3h 4s 5d'));
      expect(v.rank, HandRank.straight);
      expect(v.tiebreakers.first, 5);
    });

    test('two pair', () {
      final v = HandEvaluator.evaluate(cards('Ad Ah 9c 9s 4d'));
      expect(v.rank, HandRank.twoPair);
    });

    test('high card', () {
      final v = HandEvaluator.evaluate(cards('Ad Jh 9c 6s 4d'));
      expect(v.rank, HandRank.highCard);
    });
  });

  group('Best-5-of-7 selection', () {
    test('picks the flush hidden in 7 cards', () {
      final v = HandEvaluator.evaluate(cards('Ah Kh 2h 7h 9h 3s 4d'));
      expect(v.rank, HandRank.flush);
    });

    test('picks quads over a tempting full house', () {
      final v = HandEvaluator.evaluate(cards('8s 8d 8h 8c Kd Kh 2s'));
      expect(v.rank, HandRank.fourOfAKind);
    });
  });

  group('Ranking and tiebreakers', () {
    test('category ordering is strict', () {
      final sf = HandEvaluator.evaluate(cards('9s 8s 7s 6s 5s'));
      final quads = HandEvaluator.evaluate(cards('Qs Qd Qh Qc 3s'));
      final boat = HandEvaluator.evaluate(cards('Ks Kd Kh 7c 7s'));
      final flush = HandEvaluator.evaluate(cards('Ah Jh 9h 6h 2h'));
      expect(sf > quads, isTrue);
      expect(quads > boat, isTrue);
      expect(boat > flush, isTrue);
    });

    test('higher kicker wins with equal pair', () {
      final aceKicker = HandEvaluator.evaluate(cards('Ts Td Ah 5c 3s'));
      final kingKicker = HandEvaluator.evaluate(cards('Th Tc Ks 5d 3h'));
      expect(aceKicker > kingKicker, isTrue);
    });

    test('identical hands tie', () {
      final a = HandEvaluator.evaluate(cards('Ts Td 9h 5c 3s'));
      final b = HandEvaluator.evaluate(cards('Th Tc 9d 5h 3c'));
      expect(a.compareTo(b), 0);
    });
  });

  group('description', () {
    test('high card names the top card', () {
      expect(
        HandEvaluator.evaluate(cards('Ah Jh 9d 6c 2s')).description,
        'Ace high',
      );
    });

    test('pair names the rank', () {
      expect(
        HandEvaluator.evaluate(cards('Ks Kd 9h 5c 3s')).description,
        'Pair of Kings',
      );
    });

    test('two pair names both ranks, high first', () {
      expect(
        HandEvaluator.evaluate(cards('Js Jd 4h 4c 3s')).description,
        'Two pair, Jacks and 4s',
      );
    });

    test('trips uses the "Trip" phrasing', () {
      expect(
        HandEvaluator.evaluate(cards('3s 3d 3h 9c 2s')).description,
        'Trip 3s',
      );
    });

    test('a regular straight names its high card', () {
      expect(
        HandEvaluator.evaluate(cards('Ts 9d 8h 7c 6s')).description,
        '10 high straight',
      );
    });

    test('the wheel straight is "5 high", not "Ace high"', () {
      expect(
        HandEvaluator.evaluate(cards('Ad 2c 3h 4s 5d')).description,
        '5 high straight',
      );
    });

    test('flush names its high card', () {
      expect(
        HandEvaluator.evaluate(cards('Ah Jh 9h 6h 2h')).description,
        'Ace high flush',
      );
    });

    test('full house names trips over the pair', () {
      expect(
        HandEvaluator.evaluate(cards('Ks Kd Kh 7c 7s')).description,
        'Kings full of 7s',
      );
    });

    test('quads uses the "Quad" phrasing', () {
      expect(
        HandEvaluator.evaluate(cards('Qs Qd Qh Qc 3s')).description,
        'Quad Queens',
      );
    });

    test('straight flush names its high card', () {
      expect(
        HandEvaluator.evaluate(cards('9s 8s 7s 6s 5s')).description,
        '9 high straight flush',
      );
    });

    test('ace-high straight flush is the royal flush', () {
      expect(
        HandEvaluator.evaluate(cards('As Ks Qs Js Ts')).description,
        'Royal flush',
      );
    });
  });

  group('evaluateOmaha', () {
    test('must use exactly 2 hole cards, not whatever is best', () {
      // Hole: Ah Kh Qh Jh (four hearts!). Board: 2h 3h 4h 5s 6s — four
      // hearts on board too. A free best-5-of-7 would call this a flush (5
      // hearts available), but Omaha requires exactly 2 from hole — using 2
      // hearts from hole + 3 hearts from board is legal and *is* a flush
      // here, so this particular hand actually does make the flush. The real
      // test is the hand below, which can't.
      final v = HandEvaluator.evaluateOmaha(
        cards('Ah Kh Qh Jh'),
        cards('2h 3h 4h 5s 6s'),
      );
      expect(v.rank, HandRank.flush);
    });

    test('four cards of a suit in hand is not a flush without 3 on board',
        () {
      // Hole: Ah Kh Qh Jh. Board: 2h 3c 4d 5s 6s — only ONE heart on board.
      // A free-selection evaluator would see 5 hearts total (4 hole + 1
      // board) and wrongly call it a flush; Omaha can only ever use 3 board
      // cards, and there's only one heart there, so no flush is possible.
      final v = HandEvaluator.evaluateOmaha(
        cards('Ah Kh Qh Jh'),
        cards('2h 3c 4d 5s 6s'),
      );
      expect(v.rank, isNot(HandRank.flush));
    });

    test(
      'one suited hole card plus four on board is still not a flush — the '
      'forced second hole card is never a free pass',
      () {
        // Hole: Ah Kc Qd Jc — only ONE heart. Board: 2h 3h 4h 5h 6s — FOUR
        // hearts. Free selection sees 5 hearts total and calls it a flush;
        // Omaha must use exactly 2 hole cards, and the second one (Kc/Qd/Jc)
        // is never a heart, so at most 1 hole heart + 3 board hearts = 4
        // hearts ever reach the hand — one short, however many hearts are on
        // board.
        final v = HandEvaluator.evaluateOmaha(
          cards('Ah Kc Qd Jc'),
          cards('2h 3h 4h 5h 6s'),
        );
        expect(v.rank, isNot(HandRank.flush));
      },
    );

    test('ignores a pair that is entirely on the board', () {
      // Hole: 7c 2d 9h 4s (no pair). Board: Ks Kd 2h 3c 4d — board pairs
      // kings, but neither hole card is a king, and Omaha can't score a pair
      // using zero hole cards for it — the best legal hand here just plays
      // two unpaired hole cards with three board cards.
      final v = HandEvaluator.evaluateOmaha(
        cards('7c 2d 9h 4s'),
        cards('Ks Kd 2h 3c 4d'),
      );
      expect(v.rank, isNot(HandRank.fourOfAKind));
      expect(v.rank, isNot(HandRank.threeOfAKind));
    });
  });
}
