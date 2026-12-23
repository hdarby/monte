/// Reading a sustained multi-street bluff for what it actually is.
///
/// A lone bet and the third bet of a flop-turn-river triple barrel are not the
/// same animal even at identical sizing: a villain still firing on the river
/// after also betting flop and turn has shed the medium hands that bet once or
/// twice for thin value/protection and then give up — what's left is
/// disproportionately the genuine nuts or a bluff committed to seeing it
/// through. Real ranges get *more* polarised with each consecutive barrel,
/// which plain size-based minimum-defence math (see `ProfilePostflopPolicy`'s
/// `mdf`) never accounts for — it reads every bet in isolation.
///
/// Shared by [ProfilePostflopPolicy] (full credit) and [AmateurPolicy] (a
/// skill-scaled fraction of it) rather than duplicated, the same reason
/// `bet_sizing.dart` exists: this is the boring "who is the bettor and how
/// long have they been firing" bookkeeping, not the interesting judgement
/// call each policy makes with the answer.
library;

import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/player.dart';

/// The opponent [p] is facing a bet from (the largest live committed
/// opponent), or null facing no bet / with no live opponents.
Player? currentBettor(PokerGame game, Player p, int toCall) {
  final opps = game.players.where((x) => x.inHand && !identical(x, p)).toList();
  if (opps.isEmpty) return null;
  if (toCall > 0) {
    opps.sort((a, b) => b.currentBet.compareTo(a.currentBet));
  }
  return opps.first;
}

/// How many *consecutive* streets, ending at the current one, [bettor] is
/// facing has bet or raised — 1 for a lone bet, 3 for a genuine
/// flop-turn-river triple barrel. A street bet after a street checked doesn't
/// count as part of the streak (that villain gave up and came back, which is a
/// different, less polarised story than never letting go). Zero facing no
/// bet, since there is nothing to read a streak from.
int barrelStreets(PokerGame game, Player? bettor) {
  if (bettor == null) return 0;
  final streets = [bettor.betOnFlop, bettor.betOnTurn, bettor.betOnRiver];
  final upTo = switch (game.round) {
    BettingRound.flop => 1,
    BettingRound.turn => 2,
    BettingRound.river => 3,
    BettingRound.preflop ||
    BettingRound.showdown ||
    BettingRound.handComplete => 0,
  };
  var count = 0;
  for (var i = upTo - 1; i >= 0; i--) {
    if (!streets[i]) break;
    count++;
  }
  return count;
}
