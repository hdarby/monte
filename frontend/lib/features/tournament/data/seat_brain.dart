import 'dart:math';

import 'package:monte/core/domain/ai/icm_adjusted_decider.dart';
import 'package:monte/core/domain/ai/mental_state.dart';
import 'package:monte/core/domain/ai/opponent_reads.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/ai/profile_decider.dart';
import 'package:monte/core/domain/ai/tournament_context.dart';
import 'package:monte/core/domain/ai/trigger_observer.dart';
import 'package:monte/core/domain/engine/decision_policy.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/player.dart';
import 'package:monte/features/tournament/domain/icm.dart';

/// Builds a profiled seat's tournament brain. The one recipe, shared by the
/// controller's own seats and the background workers, so a hand plays the same
/// way whichever core it lands on.
///
/// ICM discipline (short-stack push/fold, bubble and ladder folding) is a
/// skill, so only competent players get it; the survival-pressure damping in
/// [IcmAdjustedDecider] applies to everyone.
DecisionPolicy buildSeatDecider(
  PlayerProfile profile, {
  required Random random,
  required Random icmRandom,
  required bool icmAware,
  required TournamentContext Function(PokerGame, Player) context,
  required int Function() tableCount,
  required int Function() equityTableCount,
  OpponentReads? reads,
  TriggerObserver? triggers,
  MentalReads? mental,
}) {
  final base = deciderForProfile(
    profile,
    random: random,
    reads: reads,
    triggers: triggers,
    mental: mental,
    tableCountProvider: tableCount,
    equityTableCountProvider: equityTableCount,
  );
  if (!icmAware) return base;
  return IcmAdjustedDecider(
    base,
    context,
    profile: profile,
    triggers: triggers,
    icmDiscipline: !isAmateurProfile(profile),
    random: icmRandom,
  );
}

/// The facts about the whole field that a decision depends on, as plain data
/// so they can be sent to another isolate.
class FieldView {
  const FieldView({
    required this.bigBlind,
    required this.playersLeft,
    required this.paidPlaces,
    required this.inMoney,
    this.stacksById = const {},
    this.payouts = const [],
  });

  final int bigBlind;
  final int playersLeft;
  final int paidPlaces;
  final bool inMoney;

  /// Every remaining stack and the pay table — only filled in once the field is
  /// small enough for exact ICM to matter ([Icm.exactLimit]).
  final Map<String, int> stacksById;
  final List<int> payouts;

  TournamentContext contextFor(
    String playerId,
    int stack, {
    required bool reentryAvailable,
  }) {
    // Above the exact limit the ICM model is chip-proportional and the bubble
    // factor is ~1.0, so it isn't computed at all.
    var bubbleFactor = 1.0;
    if (playersLeft > 1 && playersLeft <= Icm.exactLimit) {
      final ids = stacksById.keys.toList();
      final idx = ids.indexOf(playerId);
      if (idx >= 0) {
        bubbleFactor = Icm.bubbleFactor(
          stacksById.values.toList(),
          payouts,
          idx,
        );
      }
    }
    final stackInBb = bigBlind > 0 ? stack / bigBlind : 100.0;
    return TournamentContext(
      stackInBb: stackInBb,
      bubbleFactor: bubbleFactor,
      playersLeft: playersLeft,
      paidPlaces: paidPlaces,
      inMoney: inMoney,
      ladderPressure: _ladderPressure(stackInBb),
      reentryAvailable: reentryAvailable,
    );
  }

  /// A stack-scaled survival premium in [0,1] for laddering, computed cheaply
  /// (no full-field ICM): it ramps up approaching the money bubble and as the
  /// field shrinks toward the final table, and is muted for comfortable stacks.
  double _ladderPressure(double stackInBb) {
    if (playersLeft <= 1 || paidPlaces <= 0) return 0;

    var zone = 0.0;
    if (!inMoney) {
      // Pre-money: ramps to 1 right at the bubble (within a ~20% / ≥10 window).
      final toMoney = (playersLeft - paidPlaces).toDouble();
      final window = (paidPlaces * 0.2).clamp(10.0, 1e9);
      zone = (1 - toMoney / window).clamp(0.0, 1.0);
    } else {
      // In the money: mild premium that grows as the final table nears (steep
      // pay jumps at the end), from ~0 at 3 tables out to ~0.6 heads-up.
      zone = (1 - (playersLeft - 1) / 26).clamp(0.0, 1.0) * 0.6;
    }
    if (zone <= 0) return 0;
    // Short/medium stacks ladder; deep stacks (~40BB+) accumulate, not ladder.
    final vulnerability = (1 - stackInBb / 40).clamp(0.0, 1.0);
    return zone * vulnerability;
  }
}
