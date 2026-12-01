import 'package:monte/core/domain/engine/card.dart';

/// Poker hand categories, ordered from weakest to strongest.
enum HandRank {
  highCard('High Card'),
  pair('Pair'),
  twoPair('Two Pair'),
  threeOfAKind('Three of a Kind'),
  straight('Straight'),
  flush('Flush'),
  fullHouse('Full House'),
  fourOfAKind('Four of a Kind'),
  straightFlush('Straight Flush');

  const HandRank(this.label);

  final String label;
}

/// The evaluated strength of a five-card hand.
///
/// Comparison is by [rank] first, then by [tiebreakers] (each a card value,
/// most significant first), which makes [HandValue] a total order suitable for
/// `sort` / `reduce(max)`.
class HandValue implements Comparable<HandValue> {
  const HandValue(this.rank, this.tiebreakers, this.bestFive);

  final HandRank rank;
  final List<int> tiebreakers;

  /// The exact five cards that produced this value (best 5 of the 7).
  final List<Card> bestFive;

  @override
  int compareTo(HandValue other) {
    if (rank.index != other.rank.index) {
      return rank.index - other.rank.index;
    }
    for (var i = 0; i < tiebreakers.length; i++) {
      final diff = tiebreakers[i] - other.tiebreakers[i];
      if (diff != 0) return diff;
    }
    return 0;
  }

  bool operator >(HandValue other) => compareTo(other) > 0;
  bool operator <(HandValue other) => compareTo(other) < 0;

  @override
  bool operator ==(Object other) =>
      other is HandValue && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(rank, Object.hashAll(tiebreakers));

  @override
  String toString() => '${rank.label} $tiebreakers';

  /// A spoken-style description including the deciding rank(s), e.g. "Ace
  /// high flush", "10 high straight", "Trip 3s", "Kings full of 3s".
  String get description {
    final t = tiebreakers;
    switch (rank) {
      case HandRank.highCard:
        return '${_rankWord(t[0])} high';
      case HandRank.pair:
        return 'Pair of ${_rankPlural(t[0])}';
      case HandRank.twoPair:
        return 'Two pair, ${_rankPlural(t[0])} and ${_rankPlural(t[1])}';
      case HandRank.threeOfAKind:
        return 'Trip ${_rankPlural(t[0])}';
      case HandRank.straight:
        return '${_rankWord(t[0])} high straight';
      case HandRank.flush:
        return '${_rankWord(t[0])} high flush';
      case HandRank.fullHouse:
        return '${_rankPlural(t[0])} full of ${_rankPlural(t[1])}';
      case HandRank.fourOfAKind:
        return 'Quad ${_rankPlural(t[0])}';
      case HandRank.straightFlush:
        return t[0] == Rank.ace.value
            ? 'Royal flush'
            : '${_rankWord(t[0])} high straight flush';
    }
  }
}

/// The spoken word for a rank value, e.g. "Ace", "King", "10", "Deuce".
String _rankWord(int value) => switch (value) {
  14 => 'Ace',
  13 => 'King',
  12 => 'Queen',
  11 => 'Jack',
  2 => 'Deuce',
  _ => '$value',
};

/// The plural form used for a pair/trips/quads of a rank, e.g. "Aces",
/// "Deuces", "3s".
String _rankPlural(int value) => switch (value) {
  14 => 'Aces',
  13 => 'Kings',
  2 => 'Deuces',
  12 => 'Queens',
  11 => 'Jacks',
  _ => '${value}s',
};

/// Evaluates the best 5-card poker hand from 5, 6, or 7 cards.
class HandEvaluator {
  /// Returns the strongest [HandValue] obtainable from [cards].
  ///
  /// Accepts 5–7 cards (typically 2 hole + up to 5 community). Throws if fewer
  /// than 5 are supplied.
  static HandValue evaluate(List<Card> cards) {
    if (cards.length < 5) {
      throw ArgumentError(
        'Need at least 5 cards to evaluate, got ${cards.length}',
      );
    }
    if (cards.length == 5) return _score5(cards);

    HandValue? best;
    for (final combo in _combinations(cards, 5)) {
      final value = _score5(combo);
      if (best == null || value > best) best = value;
    }
    return best!;
  }

  /// Evaluates an Omaha hand: unlike [evaluate]'s free best-5-of-7, Omaha
  /// requires using **exactly** 2 of [hole] and **exactly** 3 of [board] — a
  /// made flush with 4 cards of a suit on board and only one in hand is not a
  /// flush at all if the hole card doesn't pair with exactly one more board
  /// card correctly; the rule is enforced here by only ever scoring 2-from-
  /// hole + 3-from-board combinations, never any other split.
  ///
  /// [hole] is normally exactly 4 cards and [board] 3 (flop), 4 (turn) or 5
  /// (river) — but this only assumes at least 2 and 3 respectively, so it
  /// also works mid-deal for odds/equity calculations.
  static HandValue evaluateOmaha(List<Card> hole, List<Card> board) {
    assert(hole.length >= 2, 'Omaha needs at least 2 hole cards to evaluate');
    assert(board.length >= 3, 'Omaha needs at least 3 board cards to evaluate');
    HandValue? best;
    for (final holePair in _combinations(hole, 2)) {
      for (final boardThree in _combinations(board, 3)) {
        final value = _score5([...holePair, ...boardThree]);
        if (best == null || value > best) best = value;
      }
    }
    return best!;
  }

  /// Scores exactly five cards.
  static HandValue _score5(List<Card> five) {
    final sorted = [...five]..sort((a, b) => b.rank.value - a.rank.value);
    final values = sorted.map((c) => c.rank.value).toList();

    final isFlush = sorted.every((c) => c.suit == sorted.first.suit);

    // Count occurrences of each rank value.
    final counts = <int, int>{};
    for (final v in values) {
      counts[v] = (counts[v] ?? 0) + 1;
    }
    // Distinct values sorted by (count desc, value desc) for tiebreakers.
    final byCount = counts.keys.toList()
      ..sort((a, b) {
        final c = counts[b]! - counts[a]!;
        return c != 0 ? c : b - a;
      });
    final countPattern = byCount.map((v) => counts[v]!).toList();

    final straightHigh = _straightHigh(values.toSet());

    if (isFlush && straightHigh != null) {
      return HandValue(HandRank.straightFlush, [straightHigh], sorted);
    }
    if (countPattern.first == 4) {
      // Quads + kicker.
      return HandValue(HandRank.fourOfAKind, byCount, sorted);
    }
    if (countPattern.length >= 2 &&
        countPattern[0] == 3 &&
        countPattern[1] >= 2) {
      return HandValue(HandRank.fullHouse, byCount, sorted);
    }
    if (isFlush) {
      return HandValue(HandRank.flush, values, sorted);
    }
    if (straightHigh != null) {
      return HandValue(HandRank.straight, [straightHigh], sorted);
    }
    if (countPattern.first == 3) {
      return HandValue(HandRank.threeOfAKind, byCount, sorted);
    }
    if (countPattern.length >= 2 &&
        countPattern[0] == 2 &&
        countPattern[1] == 2) {
      return HandValue(HandRank.twoPair, byCount, sorted);
    }
    if (countPattern.first == 2) {
      return HandValue(HandRank.pair, byCount, sorted);
    }
    return HandValue(HandRank.highCard, values, sorted);
  }

  /// Returns the high card value of a straight contained in [valueSet], or null.
  /// Handles the wheel (A-2-3-4-5), where the ace counts as 1 and the high is 5.
  static int? _straightHigh(Set<int> valueSet) {
    // Ace can be low: add 1 if an ace (14) is present.
    final vals = {...valueSet};
    if (vals.contains(14)) vals.add(1);
    final sorted = vals.toList()..sort((a, b) => b - a);

    var run = 1;
    for (var i = 0; i < sorted.length - 1; i++) {
      if (sorted[i] - 1 == sorted[i + 1]) {
        run++;
        if (run >= 5) return sorted[i - 3];
      } else {
        run = 1;
      }
    }
    return null;
  }

  /// Yields every k-combination of [items].
  static Iterable<List<Card>> _combinations(List<Card> items, int k) sync* {
    final n = items.length;
    final indices = List<int>.generate(k, (i) => i);
    while (true) {
      yield [for (final i in indices) items[i]];
      var i = k - 1;
      while (i >= 0 && indices[i] == n - k + i) {
        i--;
      }
      if (i < 0) return;
      indices[i]++;
      for (var j = i + 1; j < k; j++) {
        indices[j] = indices[j - 1] + 1;
      }
    }
  }
}
