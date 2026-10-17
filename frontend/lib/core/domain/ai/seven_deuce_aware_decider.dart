import 'dart:math';

import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/decision_policy.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/player.dart';

/// Wraps any [DecisionPolicy] so holding the literal 7-2 offsuit — the worst
/// hand in hold'em — is worth a touch more than its raw strength once a live
/// "Hammer" bounty is on the table.
///
/// Deliberately a thin decision-time nudge, not a change to hand *evaluation*:
/// `HandEvaluator`/`HandStrength` never hear about this, and the inner
/// policy's own calibrated preflop/postflop judgement is untouched for every
/// other hand. This only intercepts the one case where the inner policy was
/// about to fold 7-2 preflop for cheap, and occasionally plays on instead —
/// a real player who knows the bounty is live plays that specific combo
/// differently, not better poker overall.
class SevenDeuceAwareDecider implements DecisionPolicy {
  SevenDeuceAwareDecider(
    this._inner,
    this._bountyLive, {
    Random? random,
  }) : _random = random ?? Random();

  final DecisionPolicy _inner;

  /// Whether the bounty is actually live for the hand being decided right
  /// now — read fresh per decision (not fixed at construction) since a
  /// bomb-pot hand suspends the bounty (see
  /// `LocalGameRepositoryVariants._payoutSevenDeuceBounty`) without the
  /// table rebuilding its deciders.
  final bool Function() _bountyLive;

  final Random _random;

  @override
  GameAction decide(PokerGame game, Player p) {
    final action = _inner.decide(game, p);
    // Preflop only — once a bounty-chasing call has seen a flop it's just a
    // hand in progress, and the actual showdown/bounty payout is handled
    // entirely elsewhere (`_payoutSevenDeuceBounty`), not by this wrapper.
    if (game.board.isNotEmpty || !_bountyLive()) return action;
    if (action.type != ActionType.fold || !_isSevenDeuceOffsuit(p.hole)) {
      return action;
    }

    final toCall = game.callAmount(p);
    if (toCall <= 0 || toCall > p.stack) return action;
    // A cheap enough price, and worth a dice roll for the bounty — never a
    // raise (that would be a real hand, not a speculative float), and only
    // sometimes, so a 7-2 isn't suddenly an auto-call: the fold is still
    // usually correct, the bounty just makes it close often enough to matter.
    final potOdds = toCall / (game.pot + toCall);
    if (potOdds < 0.25 && _random.nextDouble() < 0.12) {
      return const GameAction.call();
    }
    return action;
  }

  static bool _isSevenDeuceOffsuit(List<Card> hole) =>
      hole.length == 2 &&
      hole.any((c) => c.rank == Rank.seven) &&
      hole.any((c) => c.rank == Rank.two) &&
      hole[0].suit != hole[1].suit;
}
