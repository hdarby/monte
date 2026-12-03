import 'dart:math';

import 'package:meta/meta.dart';

import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/game_type.dart';
import 'package:monte/core/domain/engine/hand_strength.dart';
import 'package:monte/core/domain/engine/omaha_equity.dart';

/// Turns target preflop *frequencies* (VPIP / PFR / 3-bet) into *strength
/// thresholds* over [HandStrength.preflopOf] (Hold'em) or [OmahaEquity]
/// (Omaha) — selected via [gameType], which every method here defaults to
/// Hold'em when omitted so existing callers (tests, calibration) are
/// unaffected.
///
/// Calibration is by construction: build a distribution of starting-hand
/// strengths, sort it, and pick the cutoff whose top fraction matches each
/// target. A hand qualifies for an action when its strength is `>=` the
/// threshold, so a `vpipTarget` of 0.24 admits the strongest ~24% of deals.
///
/// Hold'em enumerates all 1326 two-card combos exactly. Omaha has no such
/// shortcut — there are far too many 4-card combinations to enumerate or
/// hand-tune a table for — so its distribution is a large random *sample*,
/// each hand scored by real [OmahaEquity] Monte Carlo. That's a one-time,
/// lazily-cached cost (like Hold'em's own one-time 1326-combo pass), not
/// something paid per decision.
@immutable
class PreflopRanges {
  const PreflopRanges({
    required this.vpip,
    required this.pfr,
    required this.threeBet,
  });

  /// Strength cutoffs (higher = tighter). `pfr >= vpip` and `threeBet >= pfr`
  /// whenever the targets are ordered that way.
  final double vpip;
  final double pfr;
  final double threeBet;

  factory PreflopRanges.forTargets({
    required double vpipTarget,
    required double pfrTarget,
    required double threeBetTarget,
    GameType gameType = GameType.holdem,
  }) {
    final dist = _distributionFor(gameType);
    return PreflopRanges(
      vpip: _thresholdFor(dist, vpipTarget),
      pfr: _thresholdFor(dist, pfrTarget),
      threeBet: _thresholdFor(dist, threeBetTarget),
    );
  }

  /// The strength cutoff admitting the top [fraction] of all starting hands.
  static double thresholdForFraction(
    double fraction, {
    GameType gameType = GameType.holdem,
  }) =>
      _thresholdFor(_distributionFor(gameType), fraction);

  /// The inverse of [thresholdForFraction]: what share of starting hands clears
  /// [threshold].
  ///
  /// Needed so a positional adjustment can be applied *relative to a calibrated
  /// threshold* rather than recomputed from the raw target. Deriving the opening
  /// cut straight from `pfrTarget` bypasses whatever `ProfileCalibrator` tuned,
  /// which leaves the calibration loop with nothing to grip on — it can no
  /// longer move opening frequency by moving the threshold.
  static double fractionForThreshold(
    double threshold, {
    GameType gameType = GameType.holdem,
  }) {
    final d = _distributionFor(gameType);
    if (d.isEmpty) return 0;
    var lo = 0, hi = d.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (d[mid] >= threshold) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo / d.length;
  }

  static List<double> _distributionFor(GameType t) => switch (t) {
    GameType.holdem => _holdemDistribution,
    GameType.omahaHi => _omahaDistribution,
  };

  /// All 1326 combo strengths, sorted descending (computed once, cached).
  static final List<double> _holdemDistribution = _computeHoldemDistribution();

  static List<double> _computeHoldemDistribution() {
    final cards = [
      for (final r in Rank.values)
        for (final s in Suit.values) Card(r, s),
    ];
    final out = <double>[];
    for (var i = 0; i < cards.length; i++) {
      for (var j = i + 1; j < cards.length; j++) {
        out.add(HandStrength.playabilityOf(cards[i], cards[j]));
      }
    }
    out.sort((a, b) => b.compareTo(a));
    return out;
  }

  /// A sampled distribution of Omaha starting-hand equities, sorted
  /// descending (computed once, cached — see the class doc for why this is a
  /// sample rather than an exhaustive enumeration).
  static final List<double> _omahaDistribution = _computeOmahaDistribution();

  /// 500 random 4-card hands, each read at 20 Monte Carlo trials, is enough
  /// to place a percentile cutoff to within a point or two (resolution to
  /// ~0.2%) while keeping the one-time cost to about a second — measured at
  /// ~5s for 1500x30, ~1s here. Each sample's own equity only needs to be in
  /// the right neighbourhood, not exact, since it's building a *distribution
  /// shape* for percentile lookups, not reporting a single hand's number.
  static List<double> _computeOmahaDistribution({
    int samples = 500,
    int iterationsPerSample = 20,
    int? seed,
  }) {
    final rng = Random(seed ?? 7);
    final deck = [
      for (final r in Rank.values)
        for (final s in Suit.values) Card(r, s),
    ];
    final out = <double>[];
    for (var i = 0; i < samples; i++) {
      // Fisher-Yates just the first 4 slots — cheap, and doesn't require a
      // fresh shuffled copy of the deck every sample.
      for (var k = 0; k < 4; k++) {
        final j = k + rng.nextInt(deck.length - k);
        final tmp = deck[k];
        deck[k] = deck[j];
        deck[j] = tmp;
      }
      final hole = deck.sublist(0, 4);
      out.add(
        OmahaEquity.vsRandom(
          hole,
          const [],
          iterations: iterationsPerSample,
          random: rng,
        ),
      );
    }
    out.sort((a, b) => b.compareTo(a));
    return out;
  }

  /// The strength cutoff admitting the top [fraction] of combos.
  static double _thresholdFor(List<double> sortedDesc, double fraction) {
    if (fraction <= 0) return 1.01; // nothing qualifies
    if (fraction >= 1) return -0.01; // everything qualifies
    final n = sortedDesc.length;
    final idx = (fraction * n).floor().clamp(1, n) - 1;
    return sortedDesc[idx];
  }
}

/// Lazily builds and caches one [T] per [GameType] on first use.
///
/// `ProfilePolicy`/`AmateurPolicy` each need a [PreflopRanges] (and a couple
/// of escalation thresholds) per variant, because a Mixed-format table deals
/// both Hold'em and Omaha hands to the *same* bot instance across a session —
/// there's no single construction time at which "which variant" is known.
/// This is the one place that laziness lives: a table that only ever plays
/// Hold'em never builds (or pays the one-time sampling cost of) the Omaha
/// entry, and vice versa.
class ByGameType<T> {
  ByGameType(this._build);

  final T Function(GameType gameType) _build;
  final Map<GameType, T> _cache = {};

  T operator [](GameType gameType) =>
      _cache.putIfAbsent(gameType, () => _build(gameType));
}
