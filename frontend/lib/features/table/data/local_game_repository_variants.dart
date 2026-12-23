part of 'local_game_repository.dart';

/// Bookkeeping for the "stand-up" side game: every participant is "on the
/// hook" until they win a single hand, at which point they're off it for
/// good — win or bust from there on. Busting itself never changes anyone's
/// hook status (a player who busts and never rebuys stays on the hook
/// forever, correctly owing when the game ends; one who rebuys keeps their
/// chance to win a hand and come off it) — deliberately keyed by stable
/// identity (see [StandUpSettings.participantIds]), not seat id, so
/// replacing a busted seat with someone else never hands the original
/// occupant's hook status to whoever sits there next.
///
/// The bet is decided the moment at most one participant is still on the
/// hook: everyone else has already won a hand, so nothing can change their
/// outcome, and the one left (if any) can never catch up to "everyone else
/// also won one" — they're the loser, on the hook for the whole pot. [markWon]
/// is a no-op after that: a trailing hand can't reopen a bet that's already
/// settled.
class StandUpTracker {
  StandUpTracker(this.originalParticipants, this.buyInPerPlayer)
    : _onHook = {...originalParticipants};

  /// The identities the side bet started with — kept (not just the live
  /// on-hook set) so a settings rebuild can tell "the same bet, still
  /// running" apart from "the configured participants actually changed",
  /// and so [pot] stays computable once some participants are already off
  /// the hook.
  final Set<String> originalParticipants;
  final int buyInPerPlayer;
  final Set<String> _onHook;

  /// Identities still on the hook — haven't won a hand since the bet started.
  /// Empty once [isResolved] and nobody's left un-won (the rare simultaneous
  /// finish), otherwise holds exactly the one [loser] once resolved.
  Set<String> get onHook => Set.unmodifiable(_onHook);

  /// Settled: at most one participant is still on the hook.
  bool get isResolved => _onHook.length <= 1;

  /// The identity who never won a hand before the bet settled, or null if
  /// everyone had already won one (nobody owes).
  String? get loser => isResolved ? _onHook.firstOrNull : null;

  /// The total side pot, assuming every original participant paid their
  /// buy-in.
  int get pot => buyInPerPlayer * originalParticipants.length;

  /// Takes every identity in [identities] off the hook, as one atomic step —
  /// no-op entirely if the bet is already settled (a trailing hand can't
  /// reopen it), otherwise applies the whole batch before [isResolved]/
  /// [loser] are read again. Batched rather than one call per winner so that
  /// when the *last two* on-hook participants chop a pot together in the
  /// same hand, both are credited with the win simultaneously — processing
  /// them one at a time would settle the bet after the first (now only one
  /// is left on the hook) and then silently refuse the second's win,
  /// wrongly leaving them as "the loser" despite having won the same hand.
  void markWonThisHand(Iterable<String> identities) {
    if (isResolved) return;
    _onHook.removeAll(identities);
  }

  /// Sugar for [markWonThisHand] with a single identity.
  void markWon(String identity) => markWonThisHand({identity});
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
    if (config.variants.sevenDeuce.enabled) {
      decider = SevenDeuceAwareDecider(decider, () => !_isBombPotHand);
    }
    return decider;
  }

  /// Resolves the straddle/bomb-pot shape of the *next* hand and tells
  /// [PokerGame.startHand] to deal it that way. Called once per hand from
  /// [_beginHand], before the cards go out. Evaluation runs ([_evaluating])
  /// never see any of this — a tuning record assumes a standard hand.
  ({
    bool bombPot,
    int bombPotAnte,
    String? straddlePlayerId,
    int straddleAmount,
  })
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
    if (!s.enabled) {
      _standUp = null;
      return;
    }
    // Settings persist `participantIds` across the whole session, but a
    // replaced seat's old identity has no seat left to show a checkbox for
    // (the picker only lists *current* seats) — with nothing ever pruning
    // it, every reseat silently left one more stale identity stuck in the
    // saved set forever, so the total could climb well past the actual
    // number of seats at the table (seen: "11 of 19 still on the hook" on a
    // 10-handed table). Only identities actually seated right now ever
    // count, here, regardless of what's been accumulated in settings.
    final seatedIdentities = <String>{
      for (final p in _game?.players ?? const <Player>[])
        if (_identityOf(p.id) != null) _identityOf(p.id)!,
    };
    final participants = s.participantIds.intersection(seatedIdentities);
    if (participants.length < 2) {
      _standUp = null;
      return;
    }
    final current = _standUp;
    final sameParticipants =
        current != null &&
        current.originalParticipants.length == participants.length &&
        current.originalParticipants.containsAll(participants);
    if (!sameParticipants) {
      _standUp = StandUpTracker(
        participants,
        s.buyInMultiplier * config.bigBlind,
      );
    }
  }

  /// Checks a finished hand's results for any stand-up participant still on
  /// the hook who just won it, and takes them off — permanently, whether or
  /// not they later bust. Chip stacks (busting, reloading, getting replaced)
  /// never factor in here at all: the hook is purely about having won a
  /// hand, which is exactly what makes a bust-without-rebuy stay on the hook
  /// forever (no seat left to win another hand under that identity) while a
  /// rebuy keeps the door open.
  void _updateStandUpHook(PokerGame game) {
    final tracker = _standUp;
    if (tracker == null || tracker.isResolved) return;
    // Collect every genuine winner (see the `netWon` note below) *before*
    // touching the tracker, then apply them all in one batch — see
    // `markWonThisHand`'s doc for why a last-two chop needs this instead of
    // one `markWon` call per winner.
    final winners = <Player>[];
    for (final r in game.results) {
      // `amountWon` includes a player's own uncalled over-bet coming back
      // (see `HandResult.uncalledReturn`) — a bigger stack that covers an
      // all-in opponent and loses still gets `amountWon > 0` purely from
      // the excess of their own bet the short stack couldn't match, with
      // zero chips actually won from anyone. `netWon` (amountWon minus that
      // returned excess) is the real "did they win chips from an opponent"
      // signal — using `amountWon` here was taking the stand-up badge off
      // the covering player merely for not losing their whole stack, not
      // for having won the hand.
      if (r.netWon <= 0) continue;
      final identity = _identityOf(r.player.id);
      if (identity == null || !tracker.onHook.contains(identity)) continue;
      winners.add(r.player);
    }
    if (winners.isEmpty) return;
    for (final p in winners) {
      game.log.add('${p.name} is off the hook for the stand-up game.');
    }
    tracker.markWonThisHand(winners.map((p) => _identityOf(p.id)!));
    // Settle for real, once, the hand it actually resolves — not a line
    // that would otherwise just keep re-logging "still on the hook" forever
    // if nothing ever checked for the game being over.
    if (tracker.isResolved) _settleStandUp(game, tracker);
  }

  /// Pays the stand-up bet out of the loser's actual stack the moment it
  /// settles: `buyInPerPlayer` from the loser to each other original
  /// participant still seated at the table. Forces however many rebuys it
  /// takes if the loser's stack can't cover it — the bet is on who never
  /// wins a hand, not on who happens to have the chips when it's decided.
  /// No-op (besides the "nobody owes" log line) if everyone won at once
  /// ([StandUpTracker.loser] null), or if the loser or every winner has
  /// since left the table entirely (should not happen — `_syncStandUp`
  /// only ever tracks currently-seated identities — but chip movement gets
  /// the defensive check anyway since it's real money moving).
  void _settleStandUp(PokerGame game, StandUpTracker tracker) {
    final loserIdentity = tracker.loser;
    if (loserIdentity == null) {
      game.log.add('Stand-up settled — everyone won a hand, nobody owes.');
      return;
    }
    final loser = game.players
        .where((p) => _identityOf(p.id) == loserIdentity)
        .firstOrNull;
    if (loser == null) return;
    final winners = [
      for (final id in tracker.originalParticipants)
        if (id != loserIdentity)
          game.players.where((p) => _identityOf(p.id) == id).firstOrNull,
    ].whereType<Player>().toList();
    if (winners.isEmpty) return;

    final owed = tracker.buyInPerPlayer * winners.length;
    while (loser.stack < owed) {
      loser.stack += config.startingStack;
      game.log.add(
        '${loser.name} is forced to rebuy to cover the stand-up payout.',
      );
    }
    loser.stack -= owed;
    for (final w in winners) {
      w.stack += tracker.buyInPerPlayer;
    }
    game.log.add(
      '${loser.name} never won a hand — pays out $owed '
      '(${tracker.buyInPerPlayer} each to '
      '${winners.map((w) => w.name).join(', ')}).',
    );
  }

  /// A one-line status for the table's standing-order display — null when
  /// the variant is off.
  String? get standUpSummaryText {
    final tracker = _standUp;
    if (tracker == null) return null;
    if (tracker.isResolved) {
      final loserId = tracker.loser;
      final loser = loserId == null
          ? null
          : _game?.players
                .where((p) => _identityOf(p.id) == loserId)
                .firstOrNull;
      if (loser == null) {
        return 'Stand-up: settled — everyone won a hand, nobody owed.';
      }
      final winnerCount = tracker.originalParticipants.length - 1;
      return 'Stand-up: settled — ${loser.name} paid out '
          '${tracker.buyInPerPlayer * winnerCount}.';
    }
    return 'Stand-up: ${tracker.onHook.length} of '
        '${tracker.originalParticipants.length} still on the hook — '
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
