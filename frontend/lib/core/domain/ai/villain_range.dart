import 'dart:math';

import 'package:monte/core/domain/ai/hand_range.dart';
import 'package:monte/core/domain/ai/open_ranges.dart';
import 'package:monte/core/domain/ai/opponent_range_read.dart';
import 'package:monte/core/domain/ai/player_stats.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/player.dart';

/// What a particular opponent can hold, read from **how they actually played
/// this hand** — not a generic "top 40%" the same for everyone.
///
/// Everything here is something a real player at the table could see: the
/// opponent's preflop line (limp, open, 3-bet, 4-bet), their position, what
/// they did on each street so far (bet, checked, called), the size of the bet
/// being faced, and — when the bot has a read on them — how loose or tight
/// they have shown themselves to be. No hole cards, no peeking.
///
/// The ranges are built per opponent, so a multiway pot where one player
/// raised preflop, one called and one checked the flop reasons about three
/// different holdings instead of one blurred average.
class VillainRanges {
  const VillainRanges._();

  /// Where [villain] sits relative to the button, in range terms.
  static RangePosition positionOf(PokerGame game, Player villain) {
    final n = game.players.length;
    final idx = game.players.indexOf(villain);
    if (n < 2 || idx < 0) return RangePosition.unknown;
    final rel = (idx - game.buttonIndex + n) % n; // 0 = button
    if (n == 2) return rel == 0 ? RangePosition.late : RangePosition.blinds;
    if (rel == 0 || rel == n - 1) return RangePosition.late; // button, cutoff
    if (rel == 1 || rel == 2) return RangePosition.blinds; // SB, BB
    final firstActing = rel - 2; // 1 = UTG
    final seatsBeforeCutoff = n - 4; // UTG .. hijack
    return firstActing <= (seatsBeforeCutoff / 2).ceil()
        ? RangePosition.early
        : RangePosition.middle;
  }

  /// The share of all starting hands the opponent's preflop *line* implies.
  ///
  /// Anchored to what each line means: an open-raise is a position-dependent
  /// top slice, a 3-bet is premium-heavy, a 4-bet is nearly the top of the
  /// deck, a limp or flat call is a wide speculative range, and a free check
  /// from the big blind is almost anything. [stats] (when established) scales
  /// the width by how loose or tight this player has shown themselves to be,
  /// weighted by how much data backs it.
  static double lineFraction({
    required bool vpip,
    required int raiseLevel,
    required RangePosition position,
    PlayerStats? stats,
    int tableSize = 6,
  }) {
    // Fewer seats behind means everyone raises and defends far wider — the
    // same curve the bots themselves open by (`OpenRanges.tableFactor`, pinned
    // at 1.0 from six-handed up). Without it a heads-up button open (~75% of
    // hands) was credited with a six-max "late position" 32%, which made every
    // bet look strong and had the pros folding to nearly anything heads-up.
    final wide = OpenRanges.tableFactor(tableSize);
    final double base;
    double statRatio = 1.0;
    if (raiseLevel >= 3) {
      base = 0.035 * sqrt(wide);
      statRatio = _ratio(stats?.threeBetRate, 0.07);
    } else if (raiseLevel == 2) {
      base = 0.08 * sqrt(wide);
      statRatio = _ratio(stats?.threeBetRate, 0.07);
    } else if (raiseLevel == 1) {
      base =
          wide *
          switch (position) {
            RangePosition.early => 0.15,
            RangePosition.middle => 0.20,
            RangePosition.late => 0.32,
            RangePosition.blinds => 0.22,
            RangePosition.unknown => 0.22,
          };
      statRatio = _ratio(stats?.pfrRate, 0.16);
    } else if (vpip) {
      base = (position == RangePosition.blinds ? 0.45 : 0.38) * sqrt(wide);
      statRatio = _ratio(stats?.vpipRate, 0.24);
    } else {
      return 0.90; // saw a free flop: nearly any two cards
    }
    final conf = (stats != null && stats.established) ? stats.confidence : 0.0;
    final scale = 1.0 + (statRatio - 1.0) * conf;
    return (base * scale).clamp(0.02, 0.90);
  }

  static double _ratio(double? observed, double prior) =>
      observed == null ? 1.0 : (observed / prior).clamp(0.5, 1.8);

  /// How polarised a bet of [betFraction] of the pot is, in `[0, 1]`: a
  /// third-pot probe is a merged range (thin value and protection), a pot-sized
  /// bet is polarised, an overbet fully so. [barrels] extra consecutive streets
  /// of betting push it further, since medium hands give up along the way.
  static double polarityOfBet(double betFraction, {int barrels = 1}) {
    final bySize = ((betFraction - 0.25) / 1.25).clamp(0.0, 1.0);
    final byBarrel = 0.12 * (barrels - 1).clamp(0, 2);
    return (bySize + byBarrel).clamp(0.0, 1.0);
  }

  /// A signature of everything that shapes the range, so identical opponents
  /// (same line, same position, same street history) share one computation.
  static String signature(
    PokerGame game,
    Player v, {
    required bool isBettor,
    PlayerStats? stats,
  }) {
    final conf = stats != null && stats.established
        ? (stats.confidence * 10).round()
        : 0;
    return [
      v.vpip,
      v.preflopRaiseLevel,
      positionOf(game, v).name,
      isBettor,
      v.checkedThisRound,
      v.calledBetOnFlop,
      v.betOnFlop,
      v.betOnTurn,
      conf,
      if (conf > 0) (stats!.pfrRate * 100).round(),
      if (conf > 0) (stats!.vpipRate * 100).round(),
    ].join('|');
  }

  /// [villain]'s range for the decision in front of [hero].
  ///
  /// [isBettor] marks the opponent whose bet is being faced; for them
  /// [bluffFraction], [betWidth] and [polarity] describe how that bet's size
  /// shapes the range (see `ProfilePostflopPolicy`). [soulTighten] is the
  /// reader's edge at ranging an aggressor (0 = none).
  static HandRange build({
    required PokerGame game,
    required Player villain,
    required Set<Card> dead,
    required bool isBettor,
    PlayerStats? stats,
    double bluffFraction = 0.0,
    double betWidth = 0.85,
    double polarity = 1.0,
    double soulTighten = 0.0,
  }) {
    final position = positionOf(game, villain);
    final line = lineFraction(
      vpip: villain.vpip,
      raiseLevel: villain.preflopRaiseLevel,
      position: position,
      stats: stats,
      tableSize: game.players.length,
    );
    // A player *betting* is using a slice of what they hold, not all of it —
    // roughly the top half. The slice scales with the line's width but only
    // as its square root (a wide line bets proportionally fewer of its hands),
    // anchored so a typical open-raise lands where the old fixed "top 40%,
    // halved by the bet" did.
    final fraction = isBettor
        ? (0.20 * sqrt(line / 0.40)) * (1 - soulTighten).clamp(0.4, 1.0)
        : line;

    var range = HandRange.top(fraction, dead: dead);

    // A competent player raises QQ+/AK preflop; a limp or flat call makes them
    // unlikely (an occasional trap, hence thinned rather than removed).
    // A player *betting* is left alone: their bet is value-heavy, so the
    // premiums stay in the betting range whatever they did preflop.
    if (!isBettor && villain.preflopRaiseLevel == 0 && villain.vpip) {
      range = _thinPremiums(range);
    }

    final board = game.board;
    if (isBettor) {
      // Further raises this street tighten the range hard; the first bet is
      // already reflected in the board-aware polarisation below.
      final extraRaises = (game.raiseCountThisRound - 1).clamp(0, 6);
      if (extraRaises > 0 || game.round != BettingRound.flop) {
        range = range.narrowedBy(raiseCount: extraRaises, street: game.round);
      }
      return range.polarisedOn(
        board,
        bluffFraction: bluffFraction,
        betRangeFraction: betWidth,
        polarity: polarity,
      );
    }

    if (board.length < 3) return range;
    if (villain.checkedThisRound) {
      // Strong hands mostly bet; checking caps the range.
      return range.cappedOn(board, fraction: 0.08);
    }
    if (game.round != BettingRound.flop && villain.calledBetOnFlop) {
      // Called a flop bet and is still here: not air, not a monster.
      return range.callingOn(board);
    }
    if (game.round != BettingRound.flop &&
        (villain.betOnFlop || villain.betOnTurn)) {
      // Bet earlier and is not betting now (checked behind / gave up):
      // capped like a check, a little less because some are just slowing down.
      return range.cappedOn(board, fraction: 0.06);
    }
    return range;
  }

  /// Keeps about one in three super-premium combos (QQ+, AK).
  static HandRange _thinPremiums(HandRange r) {
    var seen = 0;
    return HandRange([
      for (final c in r.combos)
        if (!_superPremium(c) || (seen++ % 3 == 0)) c,
    ]);
  }

  static bool _superPremium((Card, Card) c) {
    final a = c.$1.rank, b = c.$2.rank;
    if (a == b) return a.value >= Rank.queen.value;
    final hi = a.value >= b.value ? a : b;
    final lo = a.value >= b.value ? b : a;
    return hi == Rank.ace && lo == Rank.king;
  }
}
