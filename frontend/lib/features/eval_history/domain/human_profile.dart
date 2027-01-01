import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/hand_evaluator.dart';
import 'package:monte/features/eval_history/domain/eval_hand.dart';

/// A count out of the chances there were to do it.
class Tally {
  int made = 0;
  int chances = 0;

  void add(bool did) {
    chances++;
    if (did) made++;
  }

  double? get rate => chances == 0 ? null : made / chances;
}

/// A description of how the human has actually played. It is a report only:
/// nothing turns it into a [EvalHand] model or a bot that sits at a table.
///
/// VPIP and PFR are **standardised to a full 9-handed table**: each first
/// preflop decision is filed under how many players were still to act, and the
/// headline is the average over the nine seats. A short-handed hand therefore
/// counts as the late seat it really is, and can't make the player look loose.
class HumanProfile {
  HumanProfile._();

  static const seats = 9;

  int hands = 0;
  int shortHanded = 0;
  final _vpip = List.generate(seats, (_) => Tally());
  final _pfr = List.generate(seats, (_) => Tally());

  /// Entries into an unraised pot that were calls rather than raises.
  final limp = Tally();
  final threeBet = Tally();
  final foldToThreeBet = Tally();

  /// Bet the flop after making the last preflop raise.
  final continuationBet = Tally();
  final foldToBet = Tally();
  final sawShowdown = Tally();
  final wonAtShowdown = Tally();

  /// Postflop bets and raises made with no pair using a hole card.
  final betWithAir = Tally();

  /// Hands with a no-pair bet, by whether they were won: one tally for those
  /// with an amateur still in at the last such bet, one for pros only.
  final bluffsIntoAmateurs = Tally();
  final bluffsIntoPros = Tally();
  int postflopBets = 0;

  /// Hands entered, out of decisions to enter.
  final played = Tally();

  /// Of the hands entered, the ones raised.
  final raisedWhenPlayed = Tally();

  /// River bets made with an amateur still in, and how many had no pair.
  final riverAirIntoAmateurs = Tally();

  final _netBySeat = List.filled(seats, 0.0);
  final _dealtBySeat = List.filled(seats, 0);
  int postflopCalls = 0;
  double netBb = 0;

  /// What happened from the seat with [behind] players still to act preflop.
  ({int dealt, Tally vpip, Tally pfr, double netBb}) seat(int behind) => (
    dealt: _dealtBySeat[behind],
    vpip: _vpip[behind],
    pfr: _pfr[behind],
    netBb: _netBySeat[behind],
  );

  /// Players still to act after [p] preflop, on the 9-handed scale.
  static int playersBehind(EvalHand h, EvalHandPlayer p) {
    final n = h.players.length;
    final order = n == 2 ? p.seatsFromButton : (p.seatsFromButton - 3) % n;
    return (n - 1 - order).clamp(0, seats - 1);
  }

  double? get vpip => _standardised(_vpip);
  double? get pfr => _standardised(_pfr);

  /// Postflop bets and raises per call.
  double? get aggressionFactor =>
      postflopCalls == 0 ? null : postflopBets / postflopCalls;

  double? _standardised(List<Tally> bySeat) {
    final made = bySeat.fold(0, (a, t) => a + t.made);
    final chances = bySeat.fold(0, (a, t) => a + t.chances);
    if (chances == 0) return null;
    // A seat with few hands leans on the overall rate, as if that rate had
    // been seen [prior] more times there.
    const prior = 5;
    final overall = made / chances;
    var sum = 0.0;
    for (final t in bySeat) {
      sum += (t.made + prior * overall) / (t.chances + prior);
    }
    return sum / bySeat.length;
  }

  /// The human's profile. [isAmateur] sorts the opponents they bluffed into.
  static HumanProfile of(
    Iterable<EvalHand> hands, {
    bool Function(EvalHandPlayer) isAmateur = _never,
  }) => ofSeats(hands, (p) => p.modelId == 'human', isAmateur: isAmateur);

  /// The pooled profile of every seat [pick] accepts, measured exactly as the
  /// human's is, so the two can be compared.
  static HumanProfile ofSeats(
    Iterable<EvalHand> hands,
    bool Function(EvalHandPlayer) pick, {
    bool Function(EvalHandPlayer) isAmateur = _never,
  }) {
    final profile = HumanProfile._();
    for (final h in hands) {
      for (final seat in h.players.where(pick)) {
        profile._add(h, seat, isAmateur);
      }
    }
    return profile;
  }

  static bool _never(EvalHandPlayer _) => false;

  void _add(
    EvalHand h,
    EvalHandPlayer me,
    bool Function(EvalHandPlayer) isAmateur,
  ) {
    if (h.players.length < 2) return;
    final n = h.players.length;
    hands++;
    if (n < 7) shortHanded++;
    netBb += me.net / h.bigBlind;
    final behind = playersBehind(h, me);
    _dealtBySeat[behind]++;
    _netBySeat[behind] += me.net / h.bigBlind;

    // Chips each player has in on the current street, to tell a shove that
    // raises from one that only calls.
    final street = <String, int>{
      for (final p in h.players)
        if (p.position == 'SB')
          p.id: h.smallBlind
        else if (p.position == 'BB')
          p.id: h.bigBlind,
    };
    var level = h.bigBlind;
    var pot = h.smallBlind + h.bigBlind + h.ante;
    var round = BettingRound.preflop;
    var raises = 0;
    String? lastRaiser;
    var acted = false;
    var opened = false;
    var betOnStreet = false;
    var sawFlop = false;
    var folded = false;
    final gone = <String>{};
    bool? bluffedAmateur;

    for (final a in h.actions) {
      if (a.street != round) {
        round = a.street;
        street.clear();
        level = 0;
        betOnStreet = false;
      }
      if (round != BettingRound.preflop && !folded) sawFlop = true;
      // A big-blind ante can be missing from the pre-action pot, so the first
      // action's delta is never read as a shove's size unless it is one.
      final paid = a.potAfter > pot ? a.potAfter - pot : 0;
      pot = a.potAfter;
      final total = (street[a.playerId] ?? 0) + paid;
      final isRaise =
          a.type == ActionType.bet ||
          a.type == ActionType.raise ||
          (a.type == ActionType.allIn && total > level);
      final isCall =
          a.type == ActionType.call || (a.type == ActionType.allIn && !isRaise);
      street[a.playerId] = total;
      final mine = a.playerId == me.id;

      if (mine && round == BettingRound.preflop) {
        if (!acted) {
          _vpip[behind].add(isRaise || isCall);
          played.add(isRaise || isCall);
          if (isRaise || isCall) raisedWhenPlayed.add(isRaise);
          _pfr[behind].add(isRaise);
          if (raises == 0 && (isRaise || isCall)) limp.add(isCall);
          if (raises == 1) threeBet.add(isRaise);
          acted = true;
        } else if (opened && raises == 2) {
          foldToThreeBet.add(a.type == ActionType.fold);
          opened = false;
        }
        if (isRaise && raises == 0) opened = true;
      }

      if (mine && round != BettingRound.preflop) {
        if (isRaise) {
          postflopBets++;
          final air = _isAir(me.holeCards, h.board, round);
          betWithAir.add(air);
          if (air) {
            bluffedAmateur = h.players.any(
              (p) => p.id != me.id && !gone.contains(p.id) && isAmateur(p),
            );
          }
        }
        if (isRaise &&
            round == BettingRound.river &&
            h.players.any(
              (p) => p.id != me.id && !gone.contains(p.id) && isAmateur(p),
            )) {
          riverAirIntoAmateurs.add(_isAir(me.holeCards, h.board, round));
        }
        if (isCall) postflopCalls++;
        if (betOnStreet) foldToBet.add(a.type == ActionType.fold);
        if (round == BettingRound.flop && !betOnStreet && lastRaiser == me.id) {
          continuationBet.add(isRaise);
        }
      }

      if (isRaise) {
        level = total > level ? total : level;
        if (round == BettingRound.preflop) {
          raises++;
          lastRaiser = a.playerId;
        } else {
          betOnStreet = true;
        }
      }
      if (a.type == ActionType.fold) gone.add(a.playerId);
      if (mine && a.type == ActionType.fold) folded = true;
    }

    if (bluffedAmateur != null) {
      (bluffedAmateur ? bluffsIntoAmateurs : bluffsIntoPros).add(
        h.results.any((r) => r.playerId == me.id),
      );
    }

    // All in before the flop leaves no flop action but still sees the board.
    if (!folded && h.board.length >= 3) sawFlop = true;
    if (sawFlop) {
      final showdown = !folded && h.players.where((p) => !p.folded).length > 1;
      sawShowdown.add(showdown);
      if (showdown) {
        wonAtShowdown.add(h.results.any((r) => r.playerId == me.id));
      }
    }
  }

  static bool _isAir(List<String> hole, List<String> board, BettingRound r) {
    final shown = switch (r) {
      BettingRound.flop => 3,
      BettingRound.turn => 4,
      _ => 5,
    };
    if (hole.length != 2 || board.length < shown) return false;
    final ranks = [for (final c in board.take(shown)) Card.fromCode(c).rank];
    final mine = [for (final c in hole) Card.fromCode(c).rank];
    if (mine[0] == mine[1] || mine.any(ranks.contains)) return false;
    final value = HandEvaluator.evaluate([
      for (final c in [...hole, ...board.take(shown)]) Card.fromCode(c),
    ]);
    return value.rank.index < HandRank.straight.index;
  }
}
