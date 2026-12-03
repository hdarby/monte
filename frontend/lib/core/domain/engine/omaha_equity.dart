import 'dart:math';

import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/hand_evaluator.dart';

/// Monte-Carlo equity for Omaha hands — the evaluation substrate `HandStrength`
/// builds Omaha's preflop/postflop reads on, the same role
/// `core/domain/ai/postflop_equity.dart` plays for Hold'em.
///
/// Omaha has no equivalent of Hold'em's baked 169-hand preflop table: a 4-card
/// starting hand's real strength is about *synergy* between the cards (double
/// suited, connected, a pair that can set-mine) that a lookup table can't
/// capture without essentially re-deriving equity anyway, and there are far
/// too many strategically distinct 4-card combinations to hand-tune one. So
/// this computes equity live, every time — vs *random* hands rather than a
/// read villain range (there is no Omaha equivalent of [HandRange] here; see
/// the module doc for what that would take). That is the one simplification
/// against real solved Omaha strategy: it is a fair, honest "how good is this
/// hand" number, not a model of what anyone is actually likely to hold.
class OmahaEquity {
  const OmahaEquity._();

  /// Hero's [hole] (4 cards) win probability on [board] (0, 3, 4 or 5 known
  /// cards) against [opponents] random hands, averaged over [iterations]
  /// Monte-Carlo trials. A tie across all live hands counts as an even split
  /// (e.g. 1/3 with two opponents chopping the hero).
  ///
  /// Each trial deals fresh random hole cards for every opponent and fills in
  /// whatever board cards aren't known yet, all from the cards [hole] and
  /// [board] haven't already used — never the same deck twice, same as a real
  /// hand never reuses a card.
  static double vsRandom(
    List<Card> hole,
    List<Card> board, {
    int opponents = 1,
    int iterations = 100,
    Random? random,
  }) {
    assert(opponents >= 1, 'equity needs at least one opponent to compare to');
    final rng = random ?? Random();
    final dead = {...hole, ...board};
    final available = [
      for (final suit in Suit.values)
        for (final rank in Rank.values)
          if (!dead.contains(Card(rank, suit))) Card(rank, suit),
    ];
    final need = (5 - board.length).clamp(0, 5);
    final cardsPerTrial = need + opponents * 4;
    if (available.length < cardsPerTrial) {
      // Not enough cards left in the deck for this many opponents — nothing
      // meaningful to compute (shouldn't happen at a real table).
      return 0.5;
    }

    var score = 0.0;
    final pool = List.of(available);
    for (var t = 0; t < iterations; t++) {
      // Partial Fisher-Yates: shuffle just enough of the pool to deal this
      // trial's cards, without re-copying/re-sorting the whole remaining deck
      // every iteration.
      for (var i = 0; i < cardsPerTrial; i++) {
        final j = i + rng.nextInt(pool.length - i);
        final tmp = pool[i];
        pool[i] = pool[j];
        pool[j] = tmp;
      }
      final runout = [...board, ...pool.take(need)];
      final heroValue = HandEvaluator.evaluateOmaha(hole, runout);

      var beatenBy = 0; // opponents strictly ahead of the hero
      var tiedWith = 0; // opponents exactly level with the hero (hero included)
      for (var o = 0; o < opponents; o++) {
        final start = need + o * 4;
        final oppHole = pool.sublist(start, start + 4);
        final oppValue = HandEvaluator.evaluateOmaha(oppHole, runout);
        final cmp = oppValue.compareTo(heroValue);
        if (cmp > 0) {
          beatenBy++;
        } else if (cmp == 0) {
          tiedWith++;
        }
      }
      if (beatenBy == 0) score += 1.0 / (tiedWith + 1);
    }
    return score / iterations;
  }
}
