import 'package:monte/core/domain/ai/preflop_ranges.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/game.dart' show BettingRound;
import 'package:monte/core/domain/engine/hand_evaluator.dart';
import 'package:monte/core/domain/engine/hand_strength.dart';
import 'package:monte/core/util/format.dart';
import 'package:monte/features/tournament/domain/chronicle/hand_replay.dart';

part 'hand_narrator_signature_moves.dart';
part 'hand_narrator_summary.dart';
part 'hand_narrator_context.dart';

/// Generates commentary over a completed [HandReplay]: a closing take with a
/// verdict on each player, plus the named signature moves that fired street
/// by street. Deliberately does *not* attempt full Bart-Hanson-style
/// street-by-street strategic analysis (texture reads, outs, pot odds, bluff
/// viability) any more — getting that consistently *accurate* turned out to
/// be a much harder problem than it looked, and a confidently-worded wrong
/// read is worse than no read at all. The plain action (who did what, for
/// how much) is reported separately and plainly — see
/// `FeatureHandView._actionLine` — and was never generated here in the first
/// place.
///
/// Pure and deterministic: same replay in, same words out. No Flutter, no I/O.
///
/// The implementation is split across sibling `part` files (signature moves,
/// closing summary and verdicts, and `_HandContext`/`_Voice`) because
/// everything shares library-private helpers and state; this file keeps only
/// the public entry point.
class HandNarrator {
  const HandNarrator._();

  /// Returns [replay] with the signature moves that fired on each street, a
  /// closing take, one verdict per player who saw the flop, and a headline.
  static HandReplay narrate(HandReplay replay) {
    final ctx = _HandContext(replay);
    final streets = [
      for (final s in replay.streets) s.withCommentary(_signatureMoves(ctx, s)),
    ];
    return replay.copyWith(
      streets: streets,
      headline: _generateHeadline(replay),
      commentary: _summary(ctx),
      verdicts: _verdicts(ctx),
    );
  }
}

/// Generates a strategic headline describing the key theme of the hand.
String _generateHeadline(HandReplay replay) {
  // Multiway pot with multiple strong holdings
  if (replay.seats.length > 2) {
    return 'Multiway — multiple strong hands in play';
  }

  // Heads-up suckout: winner catches on river despite being behind
  if (replay.suckout && replay.reachedRiver) {
    return 'River suckout — ${replay.winnerName} hits from behind';
  }

  // All-in confrontation: heads-up at-risk situation
  if (replay.allIn) {
    return 'All-in collision — ${replay.winnerName} vs ${replay.loserName}';
  }

  // Trap/deception: winner had worse hand ranking but won anyway
  if (replay.loserRank.index > replay.winnerRank.index && !replay.allIn) {
    return 'Trap played out — ${replay.winnerName} was behind but had the plan';
  }

  // Default: straightforward hand with best hand holding up
  return '${replay.winnerName} takes it with ${replay.winnerHand.toLowerCase()}';
}

// ---- Small helpers shared across the parts above --------------------------

/// An equity fraction as a whole-number percentage, for the equity-banded
/// suckout/cooler language.
int _pct(double equity) => (equity * 100).round();
