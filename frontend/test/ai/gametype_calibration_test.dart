import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/ai/amateur_policy.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/ai/profile_policy.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/decision_policy.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/player.dart';

import '../_helpers.dart';

/// A 6-handed table with [heroHole] dealt to the seat sitting UTG (first to
/// act preflop, nobody having entered yet), so a single `decide()` call
/// resolves the open-or-fold decision `ProfilePolicy`/`AmateurPolicy` drive
/// off their calibrated `pfr`/`vpip` cutoffs.
///
/// Mirrors the dealing helper in `amateur_position_test.dart`, generalised
/// from Hold'em's fixed 2-card placement to [GameType.holeCards] cards:
/// `PokerGame.startHand` deals round-robin, so hole card `j` for seat `k` at
/// an `n`-handed table sits at stacked-deck position `j * n + k`.
PokerGame _unopenedPotGame({
  required List<Card> heroHole,
  required GameType gameType,
}) {
  const n = 6;
  const heroSeat = 3; // button = 0 -> sb=1, bb=2, utg=3 (hero acts first)
  final placed = <int, Card>{
    for (var j = 0; j < heroHole.length; j++) j * n + heroSeat: heroHole[j],
  };
  final used = placed.values.toSet();
  final rest = [
    for (final s in Suit.values)
      for (final r in Rank.values)
        if (!used.contains(Card(r, s))) Card(r, s),
  ];
  var i = 0;
  final order = [for (var k = 0; k < 52; k++) placed[k] ?? rest[i++]];
  return PokerGame(
      players: [
        for (var k = 0; k < n; k++)
          Player(id: 'p$k', name: 'P$k', stack: 20000),
      ],
      smallBlind: 100,
      bigBlind: 200,
      deck: Deck.stacked(order),
      rotateButton: false,
      gameType: gameType,
    )
    ..buttonIndex = 0
    ..startHand();
}

List<Card> _randomHole(int count, Random random) {
  final deck = [
    for (final s in Suit.values)
      for (final r in Rank.values) Card(r, s),
  ]..shuffle(random);
  return deck.take(count).toList();
}

/// Fraction of [trials] random hole-card draws on which [policy] opens
/// (raises) rather than folds, UTG-unopened, as [gameType].
double _openRate(
  DecisionPolicy policy, {
  required GameType gameType,
  required int trials,
  required Random random,
}) {
  var opens = 0;
  for (var i = 0; i < trials; i++) {
    final hole = _randomHole(gameType.holeCards, random);
    final game = _unopenedPotGame(heroHole: hole, gameType: gameType);
    final hero = game.players[3];
    final action = policy.decide(game, hero);
    if (action.type == ActionType.raise) opens++;
  }
  return opens / trials;
}

PlayerProfile _profile({
  required double vpip,
  required double pfr,
  required double threeBet,
  double skill = 0.7,
}) => PlayerProfile(
  id: 'cal',
  name: 'Calibration',
  archetype: 'Test',
  skill: skill,
  strategicBaseline: StrategicBaseline(
    vpipTarget: vpip,
    pfrTarget: pfr,
    threeBetFrequency: threeBet,
    gtoAdherenceWeight: 0.7,
  ),
  behavioralModifiers: const BehavioralModifiers(
    tiltResistance: 0.7,
    exploitativeWeight: 0.1,
    riskPremiumCoefficient: 1.0,
    weightOnOpponentHistory: 0.0,
  ),
);

void main() {
  const trials = 300;

  group('preflop ranges switch by GameType', () {
    // The regression this guards: before `ProfilePolicy`/`AmateurPolicy`
    // picked ranges by `game.gameType`, a bot built once (as every bot is,
    // including on a Mixed-format table that deals both variants to the same
    // instance) always consulted its Hold'em-calibrated thresholds. Hold'em's
    // playability distribution spans roughly 0..0.85; Omaha hand equities
    // compress into a narrow band around 0.5. Applying one's percentile
    // cutoffs to the other's equity numbers degenerates to opening (almost)
    // every hand or (almost) none — not a plausible opening frequency. This
    // doesn't need to hit the target precisely (no Omaha equivalent of
    // `ProfileCalibrator` exists yet); it needs to land somewhere sane.
    test(
      'ProfilePolicy opens a plausible (non-degenerate) share of Omaha hands',
      () {
        final profile = _profile(vpip: 0.24, pfr: 0.20, threeBet: 0.08);
        final policy = ProfilePolicy(profile, random: Random(1));
        final rate = _openRate(
          policy,
          gameType: GameType.omahaHi,
          trials: trials,
          random: Random(2),
        );
        expect(
          rate,
          inInclusiveRange(0.03, 0.55),
          reason: 'UTG open rate $rate is degenerate, not merely off-target',
        );
      },
    );

    test(
      'AmateurPolicy opens a plausible (non-degenerate) share of Omaha hands',
      () {
        final profile = _profile(
          vpip: 0.34,
          pfr: 0.16,
          threeBet: 0.03,
          skill: 0.4,
        );
        final policy = AmateurPolicy(profile, random: Random(3));
        final rate = _openRate(
          policy,
          gameType: GameType.omahaHi,
          trials: trials,
          random: Random(4),
        );
        expect(
          rate,
          inInclusiveRange(0.03, 0.65),
          reason: 'UTG open rate $rate is degenerate, not merely off-target',
        );
      },
    );

    test('the same ProfilePolicy instance plays both variants of a Mixed table '
        'without crossing calibrations', () {
      // One bot instance, as it would be reused hand-to-hand on a
      // GameFormat.mixed table — the live scenario the gameType-keyed cache
      // exists for.
      final profile = _profile(vpip: 0.24, pfr: 0.20, threeBet: 0.08);
      final policy = ProfilePolicy(profile, random: Random(5));
      final random = Random(6);
      final holdemRate = _openRate(
        policy,
        gameType: GameType.holdem,
        trials: trials,
        random: random,
      );
      final omahaRate = _openRate(
        policy,
        gameType: GameType.omahaHi,
        trials: trials,
        random: random,
      );
      // Both calibrated independently off the same targets, so neither
      // degenerates, and visiting one variant doesn't corrupt the other.
      expect(holdemRate, inInclusiveRange(0.03, 0.55));
      expect(omahaRate, inInclusiveRange(0.03, 0.55));
    });

    test(
      'a strong double-suited Omaha hand opens far more than a weak one',
      () {
        // A structural sanity check that the Omaha-calibrated cutoff is reading
        // real equity, not just landing in-band by luck: AAKK double-suited is
        // a standard "best starting hand"; 9-4-offsuit-rainbow-style junk is
        // not.
        final profile = _profile(vpip: 0.24, pfr: 0.20, threeBet: 0.08);
        final policy = ProfilePolicy(profile, random: Random(7));
        var strongOpens = 0, weakOpens = 0;
        const n = 30;
        for (var i = 0; i < n; i++) {
          final strongGame = _unopenedPotGame(
            heroHole: [card('Ah'), card('Kh'), card('Ac'), card('Kc')],
            gameType: GameType.omahaHi,
          );
          if (policy.decide(strongGame, strongGame.players[3]).type ==
              ActionType.raise) {
            strongOpens++;
          }
          final weakGame = _unopenedPotGame(
            heroHole: [card('9d'), card('4h'), card('2c'), card('7s')],
            gameType: GameType.omahaHi,
          );
          if (policy.decide(weakGame, weakGame.players[3]).type ==
              ActionType.raise) {
            weakOpens++;
          }
        }
        expect(strongOpens, greaterThan(weakOpens));
        expect(strongOpens, greaterThan(n ~/ 2));
      },
    );
  });
}
