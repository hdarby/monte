part of 'local_game_repository.dart';

/// Bookkeeping for the "stand-up" side game: a wager among a chosen subset of
/// players on who busts last. Deliberately separate from the main table's
/// chip stacks and from the per-snapshot [TableSnapshot.bustedPlayerIds] flag
/// (which just means "at 0 chips right now" and is reversible via reload) —
/// a stand-up elimination is permanent for the side bet even if the seat
/// reloads and keeps playing the base game normally.
class StandUpTracker {
  StandUpTracker(this.originalParticipants, this.buyInPerPlayer)
      : _alive = {...originalParticipants};

  /// The identities the side bet started with — kept (not just the live
  /// count) so a settings rebuild can tell "the same bet, still running"
  /// apart from "the configured participants actually changed" (busted-out
  /// identities drop out of [alive] but the bet they're in is still this
  /// one), and so [pot] can be computed after some have already busted.
  final Set<String> originalParticipants;
  final int buyInPerPlayer;
  final Set<String> _alive;

  /// Identities (not seat ids — see [StandUpSettings.participantIds]) still
  /// un-busted in the side bet.
  Set<String> get alive => Set.unmodifiable(_alive);

  bool get isResolved => _alive.length <= 1;

  /// The winner once resolved, or null while two or more are still alive.
  String? get winner => isResolved ? _alive.firstOrNull : null;

  /// The total side pot, assuming every original participant paid their
  /// buy-in.
  int get pot => buyInPerPlayer * originalParticipants.length;

  /// Marks [identity] as busted for the side bet. No-op once already resolved
  /// or if [identity] was never a participant.
  void markBusted(String identity) {
    if (isResolved) return;
    _alive.remove(identity);
  }
}

extension LocalGameRepositoryVariants on LocalGameRepository {
  /// Wraps a freshly-built bot decider with whatever live game-variant
  /// awareness applies to this seat — called from every site that constructs
  /// one (`_deciderForBot`, the reseat methods, `_deciderFor`'s fallback), so
  /// a bot plays variant-aware poker regardless of how it was seated.
  ///
  /// Both wrappers read live state *per decision* (via the closures below),
  /// not state frozen at construction time — the stand-up bet's survivors
  /// change hand to hand, and a bomb pot suspends the 7-2 bounty without the
  /// table rebuilding any deciders.
  DecisionPolicy _wrapForVariants(DecisionPolicy inner, String playerId) {
    var decider = inner;
    if (config.variants.standUp.enabled) {
      decider = IcmAdjustedDecider(
        decider,
        _standUpContextFor,
        // Busting a stand-up side bet early isn't a skill a rec is missing —
        // it's survival instinct, the same split `IcmAdjustedDecider`
        // already draws for real tournaments (see its class doc). Only the
        // universal size-damping/garbage-call-trim pieces apply; no
        // push/fold chart, no bubble-math folding — those are real ICM
        // skill, and a side bet on who busts last isn't ICM.
        icmDiscipline: false,
      );
    }
    if (config.variants.sevenDeuce.enabled) {
      decider = SevenDeuceAwareDecider(decider, () => !_isBombPotHand);
    }
    return decider;
  }

  /// The stand-up side bet's survival pressure for [p] right now, expressed
  /// as a [TournamentContext] so it can reuse `IcmAdjustedDecider`'s existing
  /// survival-pressure math rather than a second copy of it. The cash
  /// sentinel (no pressure at all) whenever [p] isn't a live participant —
  /// including once the bet has resolved, or the variant is off.
  TournamentContext _standUpContextFor(PokerGame game, Player p) {
    final tracker = _standUp;
    if (tracker == null || tracker.isResolved) return TournamentContext.cash;
    final identity = _identityOf(p.id);
    if (identity == null || !tracker.alive.contains(identity)) {
      return TournamentContext.cash;
    }
    final alive = tracker.alive.length;
    // Peaks at exactly two left (sudden death — busting now hands the other
    // survivor the side pot outright) and fades as more rivals are still
    // standing, since any one of *them* busting first is what usually
    // decides it while the field is still wide.
    final ladderPressure = alive <= 1 ? 0.0 : (1 / (alive - 1)).clamp(0.0, 1.0);
    return TournamentContext(
      stackInBb: game.bigBlind <= 0 ? 100 : p.stack / game.bigBlind,
      bubbleFactor: 1,
      playersLeft: alive,
      paidPlaces: 0,
      inMoney: true,
      ladderPressure: ladderPressure,
    );
  }

  /// Resolves the straddle/bomb-pot shape of the *next* hand and tells
  /// [PokerGame.startHand] to deal it that way. Called once per hand from
  /// [_beginHand], before the cards go out. Evaluation runs ([_evaluating])
  /// never see any of this — a tuning record assumes a standard hand.
  ({bool bombPot, int bombPotAnte, String? straddlePlayerId, int straddleAmount})
      _planVariantHand(PokerGame game) {
    if (_evaluating) {
      return (
        bombPot: false,
        bombPotAnte: 0,
        straddlePlayerId: null,
        straddleAmount: 0,
      );
    }

    final v = config.variants;
    final bombPot = _shouldDealBombPot();
    _forceBombPotNextHand = false; // one-shot, consumed either way
    _isBombPotHand = bombPot;
    if (bombPot) {
      return (
        bombPot: true,
        bombPotAnte: v.bombPot.anteMultiplier * game.bigBlind,
        straddlePlayerId: null,
        straddleAmount: 0,
      );
    }

    String? straddleId;
    var straddleAmount = 0;
    if (v.straddle.enabled) {
      final seatId = game.prospectiveStraddleSeatId;
      if (seatId != null && _wantsStraddle(seatId)) {
        straddleId = seatId;
        straddleAmount = v.straddle.amountMultiplier * game.bigBlind;
      }
    }
    // The declaration only ever applies to the one hand it was made for —
    // "I'll straddle next hand" isn't a standing order.
    _humanWantsStraddleNextHand = false;

    return (
      bombPot: false,
      bombPotAnte: 0,
      straddlePlayerId: straddleId,
      straddleAmount: straddleAmount,
    );
  }

  bool _shouldDealBombPot() {
    final bp = config.variants.bombPot;
    if (!bp.enabled) return false;
    if (_forceBombPotNextHand) return true;
    return switch (bp.trigger) {
      BombPotTrigger.everyNHands =>
        bp.everyNHands > 0 && (_handCounter + 1) % bp.everyNHands == 0,
      BombPotTrigger.randomChance =>
        _variantRandom.nextDouble() < bp.chancePerHand,
      BombPotTrigger.manualOnly => false,
    };
  }

  bool _wantsStraddle(String seatId) {
    final player = _game?.players.where((p) => p.id == seatId).firstOrNull;
    if (player == null || player.stack <= 0) return false;
    if (player.isHuman) return _humanWantsStraddleNextHand;
    return _variantRandom.nextDouble() <
        _botStraddleChance(_specByPlayer[seatId]);
  }

  /// How often a bot volunteers a straddle — scaled by how loose/aggressive
  /// the seat plays, same way a real table's straddles cluster around its
  /// gamblers rather than being evenly spread. 5%-35%, not a fixed rate.
  double _botStraddleChance(BotSpec? spec) {
    if (spec == null) return 0.12;
    final aggression = spec.profile != null
        ? ((spec.profile!.behavioralModifiers.riskPremiumCoefficient - 0.6) /
                1.0)
            .clamp(0.0, 1.0)
        : spec.style.profile.aggression;
    return 0.05 + 0.30 * aggression;
  }

  /// (Re)builds the stand-up side bet's bookkeeping to match the current
  /// settings. Safe to call on every table rebuild: a no-op unless the
  /// configured participant set actually changed, so a display-only rebuild
  /// doesn't wipe an in-progress side bet.
  void _syncStandUp() {
    final s = config.variants.standUp;
    if (!s.enabled || s.participantIds.length < 2) {
      _standUp = null;
      return;
    }
    final current = _standUp;
    final sameParticipants = current != null &&
        current.originalParticipants.length == s.participantIds.length &&
        current.originalParticipants.containsAll(s.participantIds);
    if (!sameParticipants) {
      _standUp = StandUpTracker(
        s.participantIds,
        s.buyInMultiplier * config.bigBlind,
      );
    }
  }

  /// Checks every seat's chip stack after a hand settles and, for anyone in
  /// the stand-up side bet who just hit zero for the first time, marks them
  /// busted — *before* any reload/replace UI can give that seat a fresh
  /// stack, since the side bet cares about the first time it happened, not
  /// whether the table's reload rule lets them keep playing afterward.
  void _checkStandUpBusts(PokerGame game) {
    final tracker = _standUp;
    if (tracker == null || tracker.isResolved) return;
    for (final p in game.players) {
      final identity = _identityOf(p.id);
      if (identity == null || !tracker.alive.contains(identity)) continue;
      if (p.stack == 0) {
        tracker.markBusted(identity);
        game.log.add('${p.name} stands up — out of the side bet.');
      }
    }
    if (tracker.isResolved && tracker.winner != null) {
      final winnerName =
          game.players.where((p) => p.id == tracker.winner).firstOrNull?.name ??
              tracker.winner!;
      game.log.add('$winnerName wins the stand-up side bet: ${tracker.pot}.');
    }
  }

  /// A one-line status for the table's standing-order display — null when
  /// the variant is off. Resolved shows the winner and the pot; otherwise the
  /// count still standing and the buy-in, so the table always knows the
  /// stakes without opening the variants dialog.
  String? get standUpSummaryText {
    final tracker = _standUp;
    if (tracker == null) return null;
    if (tracker.isResolved) {
      final winnerSeat = _game?.players
          .where((p) => _identityOf(p.id) == tracker.winner)
          .firstOrNull;
      return 'Stand-up: ${winnerSeat?.name ?? tracker.winner} wins ${tracker.pot}.';
    }
    return 'Stand-up: ${tracker.alive.length} of '
        '${tracker.originalParticipants.length} still in — '
        '${tracker.buyInPerPlayer} each.';
  }

  /// Checks a finished hand's showdown for "the Hammer": a player who showed
  /// down a *winning* hand holding 7-2 offsuit collects [SevenDeuceSettings
  /// .bountyMultiplier] big blinds from every other player still at the
  /// table — paid directly, outside the main pot, the moment it happens.
  void _payoutSevenDeuceBounty(PokerGame game) {
    final s = config.variants.sevenDeuce;
    // Never on a bomb pot: everyone's dealt into the flop regardless of their
    // cards there, so showing up with 7-2 is forced, not "played it and it
    // held" — the whole premise the bounty is rewarding.
    if (!s.enabled || _isBombPotHand) return;
    // The stricter "river only" house rule: the hand must have actually seen
    // a real river betting round. An all-in before the river runs the rest
    // of the board out automatically with nobody ever acting on it — the
    // hand was already decided, the river card was a formality, and this
    // variant specifically doesn't want to reward that as "won on the
    // river". Checking the *recorded* actions (not `game.round`, which is
    // always `handComplete` by the time a finished hand gets here) is what
    // tells a genuine river decision apart from an automatic runout.
    if (s.riverOnly &&
        !_recActions.any((a) => a.street == BettingRound.river)) {
      return;
    }
    for (final r in game.results) {
      // `handValue` is only non-null for a genuine showdown contender — an
      // uncontested winner's cards are never revealed, so there is nothing
      // to check, and "the Hammer" is specifically about *showing it down*,
      // not winning any old way.
      if (r.netWon <= 0 || r.handValue == null) continue;
      final hole = r.player.hole;
      if (hole.length != 2) continue;
      final isSeven = hole.any((c) => c.rank == Rank.seven);
      final isDeuce = hole.any((c) => c.rank == Rank.two);
      final offsuit = hole[0].suit != hole[1].suit;
      if (!isSeven || !isDeuce || !offsuit) continue;

      final bounty = s.bountyMultiplier * config.bigBlind;
      var collected = 0;
      for (final other in game.players) {
        if (identical(other, r.player) || other.stack <= 0) continue;
        final paid = other.stack.clamp(0, bounty);
        other.stack -= paid;
        collected += paid;
      }
      if (collected > 0) {
        r.player.stack += collected;
        game.log.add(
          '${r.player.name} shows the Hammer (7-2) and wins the bounty: $collected.',
        );
      }
    }
  }
}
