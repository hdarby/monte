import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/features/eval_history/domain/eval_hand.dart';

/// Aggregated tuning metrics for one model/type over a hand sample. Raw counts
/// are stored; rates are getters so tests can assert either.
class ModelMetrics {
  ModelMetrics(this.modelId, this.modelLabel);

  final String modelId;
  final String modelLabel;

  int hands = 0;
  int vpipHands = 0;
  int pfrHands = 0;
  int threeBetHands = 0;
  int limpHands = 0;

  int sawFlop = 0;
  int showdowns = 0;
  int showdownWins = 0;

  int postflopAggressive = 0;
  int postflopCalls = 0;

  int stealOpportunities = 0;
  int stealAttempts = 0;
  int stealSuccesses = 0;

  int riverSeen = 0;
  int riverBets = 0;
  int riverFacingBet = 0;
  int riverFolds = 0;

  /// Continuation bet: the preflop aggressor acting first-to-bet on the flop.
  int cbetOpportunities = 0;
  int cbets = 0;
  int facedCbet = 0;
  int foldedToCbet = 0;

  /// Check-raise: checked a postflop street, then faced a bet on it.
  int checkRaiseOpportunities = 0;
  int checkRaises = 0;

  /// Fold to 3-bet: the preflop opener's first response to a re-raise.
  int facedThreeBet = 0;
  int foldedToThreeBet = 0;

  int netChips = 0;
  double _netBb = 0;

  double _vpipTargetSum = 0;
  double _pfrTargetSum = 0;
  double _threeBetTargetSum = 0;
  int _targetSamples = 0;

  double _pct(int n, int d) => d == 0 ? 0 : n / d * 100;

  double get vpip => _pct(vpipHands, hands);
  double get pfr => _pct(pfrHands, hands);
  double get threeBet => _pct(threeBetHands, hands);
  double get limp => _pct(limpHands, hands);

  /// Postflop aggression factor: (bets+raises)/calls.
  double get aggressionFactor {
    if (postflopCalls == 0) {
      return postflopAggressive == 0 ? 0 : double.infinity;
    }
    return postflopAggressive / postflopCalls;
  }

  double get stealAttemptPct => _pct(stealAttempts, stealOpportunities);
  double get stealSuccessPct => _pct(stealSuccesses, stealAttempts);
  double get wtsd => _pct(showdowns, sawFlop); // went to showdown
  double get wonAtShowdown => _pct(showdownWins, showdowns);
  double get riverBetPct => _pct(riverBets, riverSeen);
  double get foldToRiverBet => _pct(riverFolds, riverFacingBet);
  double get cbetPct => _pct(cbets, cbetOpportunities);
  double get foldToCbet => _pct(foldedToCbet, facedCbet);
  double get checkRaisePct => _pct(checkRaises, checkRaiseOpportunities);
  double get foldToThreeBet => _pct(foldedToThreeBet, facedThreeBet);
  double get bbPer100 => hands == 0 ? 0 : _netBb / hands * 100;

  /// Averaged expected targets (present only for profile-based models).
  double? get vpipTarget =>
      _targetSamples == 0 ? null : _vpipTargetSum / _targetSamples * 100;
  double? get pfrTarget =>
      _targetSamples == 0 ? null : _pfrTargetSum / _targetSamples * 100;
  double? get threeBetTarget =>
      _targetSamples == 0 ? null : _threeBetTargetSum / _targetSamples * 100;

  /// Measured minus target (percentage points), or null when no target exists.
  double? get vpipDelta => vpipTarget == null ? null : vpip - vpipTarget!;
  double? get pfrDelta => pfrTarget == null ? null : pfr - pfrTarget!;
}

/// Computes per-model tuning metrics from a full-information [EvalHand] sample —
/// the read-only counterpart to the on-disk tuning history.
class EvalMetrics {
  static const _stealSeats = {'BTN', 'CO', 'SB'};

  /// Aggregates metrics grouped by model id (a named profile's id, or
  /// `brain:style` for a custom bot). The human seat groups under `human`.
  static Map<String, ModelMetrics> byModel(List<EvalHand> hands) {
    final out = <String, ModelMetrics>{};
    for (final hand in hands) {
      _accumulate(hand, out);
    }
    return out;
  }

  static void _accumulate(EvalHand hand, Map<String, ModelMetrics> out) {
    final bb = hand.bigBlind;
    final showdownHappened = hand.results.any((r) => r.handRank != null);
    final winners = {
      for (final r in hand.results)
        if (r.amountWon > 0) r.playerId,
    };
    final posOf = {for (final p in hand.players) p.id: p.position};

    // --- Preflop pass (ordered): VPIP/PFR/3bet/limp + steal opp/attempt. ---
    final vpip = <String>{};
    final pfr = <String>{};
    final threeBet = <String>{};
    final limp = <String>{};
    final stealOpp = <String>{};
    final stealAttempt = <String>{};
    var raiseCount = 0;
    var opened = false; // someone voluntarily entered the pot
    for (final a in hand.actions) {
      if (a.street != BettingRound.preflop) continue;
      final aggressive = _isRaise(a.type);
      final voluntary = _isVoluntary(a.type);

      // Steal chance: unopened pot reaching a late seat.
      if (!opened && _stealSeats.contains(posOf[a.playerId])) {
        stealOpp.add(a.playerId);
        if (aggressive) stealAttempt.add(a.playerId);
      }

      if (voluntary) vpip.add(a.playerId);
      if (aggressive) {
        pfr.add(a.playerId);
        if (raiseCount >= 1) threeBet.add(a.playerId);
        raiseCount++;
      } else if (a.type == ActionType.call && raiseCount == 0) {
        limp.add(a.playerId);
      }
      if (voluntary) opened = true;
    }
    // A steal succeeds when it takes the pot preflop uncontested.
    final stealSuccess = <String>{
      for (final id in stealAttempt)
        if (hand.board.isEmpty && winners.contains(id)) id,
    };

    final spots = _Spots.of(hand);

    // --- Postflop + river + net, per player. ---
    for (final p in hand.players) {
      final m = out.putIfAbsent(
        p.modelId,
        () => ModelMetrics(p.modelId, p.modelLabel),
      );
      m.hands++;
      if (vpip.contains(p.id)) m.vpipHands++;
      if (pfr.contains(p.id)) m.pfrHands++;
      if (threeBet.contains(p.id)) m.threeBetHands++;
      if (limp.contains(p.id)) m.limpHands++;
      if (stealOpp.contains(p.id)) m.stealOpportunities++;
      if (stealAttempt.contains(p.id)) m.stealAttempts++;
      if (stealSuccess.contains(p.id)) m.stealSuccesses++;

      m.cbetOpportunities += spots.cbetOpp[p.id] ?? 0;
      m.cbets += spots.cbet[p.id] ?? 0;
      m.facedCbet += spots.facedCbet[p.id] ?? 0;
      m.foldedToCbet += spots.foldedToCbet[p.id] ?? 0;
      m.checkRaiseOpportunities += spots.crOpp[p.id] ?? 0;
      m.checkRaises += spots.cr[p.id] ?? 0;
      m.facedThreeBet += spots.facedThreeBet[p.id] ?? 0;
      m.foldedToThreeBet += spots.foldedToThreeBet[p.id] ?? 0;

      m.netChips += p.net;
      if (bb != 0) m._netBb += p.net / bb;

      if (p.vpipTarget != null) {
        m._vpipTargetSum += p.vpipTarget!;
        m._pfrTargetSum += p.pfrTarget ?? 0;
        m._threeBetTargetSum += p.threeBetTarget ?? 0;
        m._targetSamples++;
      }

      // Reached flop / showdown (WTSD / W$SD).
      final reachedFlop =
          hand.board.length >= 3 &&
          (p.foldStreet == null || p.foldStreet != 'preflop');
      if (reachedFlop) m.sawFlop++;
      final atShowdown =
          !p.folded && showdownHappened && hand.board.length == 5;
      if (atShowdown) {
        m.showdowns++;
        if (winners.contains(p.id)) m.showdownWins++;
      }

      // Postflop aggression factor.
      for (final a in hand.actions) {
        if (a.playerId != p.id || a.street == BettingRound.preflop) continue;
        if (_isRaise(a.type)) {
          m.postflopAggressive++;
        } else if (a.type == ActionType.call) {
          m.postflopCalls++;
        }
      }

      // River: was the player at the river, did they bet, did they fold to a bet?
      final atRiver =
          hand.board.length >= 5 &&
          (p.foldStreet == null || p.foldStreet == 'river');
      if (atRiver) {
        m.riverSeen++;
        var facedBet = false, folded = false, bet = false;
        for (final a in hand.actions) {
          if (a.playerId != p.id || a.street != BettingRound.river) continue;
          if (_isRaise(a.type)) bet = true;
          if (a.type == ActionType.call) facedBet = true;
          if (a.type == ActionType.fold) {
            facedBet = true;
            folded = true;
          }
        }
        if (bet) m.riverBets++;
        if (facedBet) m.riverFacingBet++;
        if (folded) m.riverFolds++;
      }
    }
  }

  static bool _isVoluntary(ActionType t) =>
      t == ActionType.call ||
      t == ActionType.bet ||
      t == ActionType.raise ||
      t == ActionType.allIn;

  static bool _isRaise(ActionType t) =>
      t == ActionType.bet || t == ActionType.raise || t == ActionType.allIn;
}

/// Conditional spots in one hand — the ones a plain frequency can't see because
/// they only exist after somebody else acted first. Counts are per player id.
class _Spots {
  final cbetOpp = <String, int>{};
  final cbet = <String, int>{};
  final facedCbet = <String, int>{};
  final foldedToCbet = <String, int>{};
  final crOpp = <String, int>{};
  final cr = <String, int>{};
  final facedThreeBet = <String, int>{};
  final foldedToThreeBet = <String, int>{};

  static void _inc(Map<String, int> m, String id) => m[id] = (m[id] ?? 0) + 1;

  static _Spots of(EvalHand hand) {
    final s = _Spots();
    s._threeBet(hand);
    s._cbet(hand);
    s._checkRaise(hand);
    return s;
  }

  bool _raise(ActionType t) => EvalMetrics._isRaise(t);

  /// The opener's first response after another player re-raises.
  void _threeBet(EvalHand hand) {
    String? opener;
    var threeBetSeen = false;
    var responded = false;
    for (final a in hand.actions) {
      if (a.street != BettingRound.preflop) continue;
      if (threeBetSeen && !responded && a.playerId == opener) {
        _inc(facedThreeBet, opener!);
        if (a.type == ActionType.fold) _inc(foldedToThreeBet, opener);
        responded = true;
      }
      if (!_raise(a.type)) continue;
      if (opener == null) {
        opener = a.playerId;
      } else if (a.playerId != opener) {
        threeBetSeen = true;
      }
    }
  }

  /// C-bet: the last preflop raiser, first to bet on the flop. Everyone else's
  /// first action after that bet is their response.
  void _cbet(EvalHand hand) {
    String? aggressor;
    for (final a in hand.actions) {
      if (a.street == BettingRound.preflop && _raise(a.type)) {
        aggressor = a.playerId;
      }
    }
    if (aggressor == null) return;

    var betSeen = false;
    var aggressorActed = false;
    var cbetMade = false;
    final responded = <String>{};
    for (final a in hand.actions) {
      if (a.street != BettingRound.flop) continue;
      if (!betSeen && a.playerId == aggressor && !aggressorActed) {
        aggressorActed = true;
        _inc(cbetOpp, aggressor);
        if (_raise(a.type)) {
          _inc(cbet, aggressor);
          cbetMade = true;
        }
      } else if (cbetMade &&
          a.playerId != aggressor &&
          responded.add(a.playerId)) {
        _inc(facedCbet, a.playerId);
        if (a.type == ActionType.fold) _inc(foldedToCbet, a.playerId);
      }
      if (_raise(a.type)) betSeen = true;
    }
  }

  /// Check-raise: a check followed, on the same street, by a response to a bet.
  void _checkRaise(EvalHand hand) {
    for (final street in const [
      BettingRound.flop,
      BettingRound.turn,
      BettingRound.river,
    ]) {
      final checked = <String>{};
      for (final a in hand.actions) {
        if (a.street != street) continue;
        if (a.type == ActionType.check) {
          checked.add(a.playerId);
        } else if (checked.remove(a.playerId)) {
          _inc(crOpp, a.playerId);
          if (_raise(a.type)) _inc(cr, a.playerId);
        }
      }
    }
  }
}
