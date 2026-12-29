part of 'tournament_controller.dart';

extension TournamentControllerLive on TournamentController {
  // ---- Live play (M5): the human plays their table; others sim between hands --

  /// Begins interactive play. The human's table runs live (pausing on their
  /// turn); every other table simulates one hand between the human's hands.
  Future<void> startLive({
    Duration botDelay = const Duration(milliseconds: 300),
    Duration nextHandDelay = const Duration(seconds: 2),
  }) async {
    _botDelay = botDelay;
    _nextHandDelay = nextHandDelay;
    _loadWinDecorations();
    await _bgSimulator.initialize();
    _levelStartedAt = DateTime.now();
    _startLevelIndex = state.levelIndex;
    _pickFeatureTable();
    _recorder.beginLevel(
      state.activePlayers,
    ); // snapshot level 1's starting stacks
    // A starting point for the stack-history chart too, so it reads from
    // the actual starting stack rather than jumping in once level 1 ends.
    _recordStackHistory(state.currentLevel.level);
    _publishTournament();
    _startRealtimeTicker();
    return _beginHumanHand();
  }

  /// Whether the live loop is paused waiting for the human to act.
  bool get awaitingHuman => _awaitingHuman;

  /// The human's live table game, or null when no hand is in progress.
  PokerGame? get liveGame => _liveGame;

  /// Applies the human's chosen action and continues the hand.
  Future<void> submitLiveAction(GameAction action) async {
    if (!_awaitingHuman || _liveGame == null) return;
    _turnTimer?.cancel();
    _turnTimer = null;
    _turnDeadline = null;
    // Acting is an unambiguous "I'm back" signal — resume the user's own
    // manual pause rather than leave every other table frozen behind them
    // until they separately remember to hit the pause button again. Only
    // the manual flag: a recap/hand-for-hand/away pause is structural and
    // isn't dismissed just because a bet went in.
    if (_bgSimulator.isManuallyPaused) {
      resumeSimulation();
      _publishTournament();
    }
    // Every other `applyAction` caller (`_runLiveBots`, `_playHand`,
    // `BackgroundTableSimulator`) re-checks `currentPlayer` directly right
    // before calling it; this one trusted `_awaitingHuman` alone, with
    // nothing re-validating that the engine's actor is still who it was when
    // that flag was set. If it ever *is* stale — a UI double-submit, or a
    // still-unproven edge case around a table move — this turns a crash
    // (`StateError: No player is on action`) into a silently ignored stale
    // action instead.
    final cur = _liveGame!.currentPlayer;
    if (cur == null || cur.id != (humanId ?? 'e0')) return;
    _awaitingHuman = false;
    if (onEvalHandRecorded != null) {
      _gradeHumanDecision(_liveGame!, action);
    }
    _applyLive(_liveGame!, humanId ?? 'e0', action);
    _publishTable();
    await _runLiveBots();
  }

  /// The id of the table the human is currently seated at, or null.
  int? get _humanTableId {
    for (final t in state.tables) {
      if (t.playerIds.contains(humanId)) return t.id;
    }
    return null;
  }

  Future<void> _beginHumanHand() async {
    final id = humanId;
    if (id == null) return;
    if (state.status == TournamentStatus.finished) {
      await _finishHeadless();
      _publishTournament();
      return;
    }
    if (!(state.players[id]?.isActive ?? false)) {
      // Out, but still eligible to buy back in — park here and publish so
      // the UI can offer the choice, rather than resolving the rest of the
      // field headless out from under a reentry that hasn't been decided
      // yet. `attemptHumanReentry`/`declineHumanReentry` are what moves this
      // forward from here.
      if (canHumanReenter) {
        _publishTournament();
        return;
      }
      await _finishHeadless();
      _publishTournament();
      return;
    }
    // A background round finished mid-hand last time and deferred its
    // rebalance (see `_endHumanHand`) — this is the next safe point to run
    // it, before `_humanTableId` is even read below (a rebalance can move
    // the human to a different table).
    if (_rebalancePending) {
      _rebalancePending = false;
      _noteTableBreak(
        seatManager.rebalance(state, tableSize, protect: _protectedTables()),
      );
      _dropFeatureTableIfBroken();
      _reconcileChipDrift();
      _publishTournament();
    }
    _humanHandStartedAt = DateTime.now();
    final tableId = _humanTableId;
    if (tableId == null) return;
    final table = state.tables.firstWhere(
      (t) => t.id == tableId,
      orElse: () => state.tables.first,
    );
    // Marks anyone rebalanced onto the human's own table as "new" for this
    // hand — the only place this highlight is ever actually seen; see
    // _updateNewToTableTracking's doc for why the background-only version of
    // this call used to make the whole feature invisible.
    _updateNewToTableTracking(table);
    final level = state.currentLevel;
    final enginePlayers = [for (final pid in table.playerIds) _synced(pid)];
    // Marks the window rebalancing must stay out of — see _humanHandActive's
    // doc for why `_liveGame == null` doesn't actually detect this.
    _humanHandActive = true;
    final schedule = _scheduleFor(tableId);
    _liveGame = PokerGame(
      players: enginePlayers,
      smallBlind: level.smallBlind,
      bigBlind: level.bigBlind,
      ante: level.ante,
      chipUnit: _chipUnitFor(level),
      gameType: schedule.current,
      deck: Deck(
        random: Random(seed * 131071 + tableId * 8191 + ++_handCounter),
      ),
    )..buttonIndex = (_button[tableId] ?? 0) % enginePlayers.length;
    _preChipsLive = {for (final p in enginePlayers) p.id: p.stack};
    _facedHuman.addAll(enginePlayers.map((p) => p.id));
    _liveGame!.startHand();
    schedule.recordHandDealt(
      enginePlayers.where((p) => p.hole.isNotEmpty).length,
    );
    // Snapshot the seats/blinds for the hand's stats record (masked cards — the
    // read model only needs actions + positions, never hole cards).
    if (statsService != null || onEvalHandRecorded != null) {
      final btn = _liveGame!.buttonIndex;
      _liveHandNumber = _handCounter;
      _livePlayers = [
        for (var i = 0; i < enginePlayers.length; i++)
          HandPlayer(
            id: enginePlayers[i].id,
            name: enginePlayers[i].name,
            startingStack: _preChipsLive[enginePlayers[i].id] ?? 0,
            holeCards: const [],
            isButton: i == btn,
            revealed: false,
          ),
      ];
      _liveActions = [];
    }
    _publishTable();
    await _runLiveBots();
  }

  /// Whether the human is out but still eligible to buy back in — the
  /// structure allows re-entry, the level cutoff hasn't passed, and they
  /// haven't used up their allotted re-entries. Mirrors
  /// `TournamentSnapshot.canReenter`'s check on the same fields.
  bool get canHumanReenter {
    final id = humanId;
    if (id == null) return false;
    final p = state.players[id];
    if (p == null || p.isActive) return false;
    return state.structure.allowsRebuys &&
        p.rebuysUsed < state.structure.maxRebuys &&
        state.currentLevel.level <= state.structure.reentryLevelCutoff;
  }

  /// The player chooses to buy back in after busting — reactivates them
  /// (topping the prize pool by the buy-in, same as any other rebuy),
  /// reseats them at a table, and deals them straight into their next hand.
  /// Returns false (a no-op) if they're no longer eligible — decided
  /// underneath them by the level clock advancing while the choice sat on
  /// screen, say — in which case the caller should just leave the "out"
  /// state showing rather than pretend it worked.
  Future<bool> attemptHumanReentry() async {
    final id = humanId;
    if (id == null || !canHumanReenter) return false;
    if (!state.rebuy(id, chips: state.structure.startingStack)) return false;
    _reseatReentrant(id);
    _reentriesThisLevel++;
    await _beginHumanHand();
    return true;
  }

  /// The player declines to buy back in (or the choice timed out) — resolves
  /// the rest of the field headless, same as busting with no re-entry left
  /// at all.
  Future<void> declineHumanReentry() async {
    await _finishHeadless();
    _publishTournament();
  }

  /// Folds the just-finished human-table hand into the persistent opponent-stats
  /// model, keyed by each seat's stable identity. Your-table-only (per config).
  void _recordLiveHand(PokerGame game) {
    for (final p in game.players) {
      final before = _preChipsLive[p.id];
      if (before != null) _noteSwing(p.id, p.stack - before);
    }
    if (_livePlayers.isEmpty) return;
    // Full-information record first, off the unmasked engine state.
    if (onEvalHandRecorded != null) {
      onEvalHandRecorded!(_buildLiveEvalHand(game));
    }
    final svc = statsService;
    if (svc == null) {
      _livePlayers = [];
      _liveActions = [];
      _liveDecisions = [];
      return;
    }
    final level = state.currentLevel;
    final hand = HandHistory(
      handNumber: _liveHandNumber,
      smallBlind: level.smallBlind,
      bigBlind: level.bigBlind,
      players: _livePlayers,
      actions: _liveActions,
      board: [for (final c in game.board) c.code],
      results: [
        for (final r in game.results)
          HandResultRecord(playerId: r.player.id, amountWon: r.amountWon),
      ],
      finalStacks: {for (final p in game.players) p.id: p.stack},
    );
    svc.record(hand, _identityOf);
    _livePlayers = [];
    _liveActions = [];
    _liveDecisions = [];
  }

  /// The human table's hand as a full-information [EvalHand] — every seat's real
  /// cards, its personality, the level's ante and the size of the field still
  /// alive, plus the human's graded decisions.
  EvalHand _buildLiveEvalHand(PokerGame game) {
    final level = state.currentLevel;
    final n = game.players.length;
    final starting = _preChipsLive;
    final players = <EvalHandPlayer>[];
    for (final live in game.players) {
      final offset = (game.players.indexOf(live) - game.buttonIndex + n) % n;
      final profile = _profileBySeat[live.id];
      String? foldStreet;
      for (final a in _liveActions) {
        if (a.playerId == live.id && a.type == ActionType.fold) {
          foldStreet = a.street.name;
          break;
        }
      }
      players.add(
        EvalHandPlayer(
          id: live.id,
          name: live.name,
          modelId: profile?.id ?? (live.id == humanId ? 'human' : 'unknown'),
          modelLabel: profile?.name ?? live.name,
          position: positionLabel(offset, n),
          seatsFromButton: offset,
          holeCards: [for (final c in live.hole) c.code],
          startingStack: starting[live.id] ?? live.stack,
          finalStack: live.stack,
          folded: live.hasFolded,
          foldStreet: foldStreet,
          madeHand:
              game.board.length >= 3 &&
                  live.hole.length == game.gameType.holeCards
              ? game.evaluateHole(live.hole).rank.label
              : null,
          skill: profile?.skill,
          vpipTarget: profile?.strategicBaseline.vpipTarget,
          pfrTarget: profile?.strategicBaseline.pfrTarget,
          threeBetTarget: profile?.strategicBaseline.threeBetFrequency,
        ),
      );
    }
    return EvalHand(
      handNumber: _liveHandNumber,
      smallBlind: level.smallBlind,
      bigBlind: level.bigBlind,
      players: players,
      actions: List.of(_liveActions),
      board: [for (final c in game.board) c.code],
      results: [
        for (final r in game.results)
          HandResultRecord(
            playerId: r.player.id,
            amountWon: r.amountWon,
            handRank: r.handValue?.rank.label,
          ),
      ],
      sessionId: _sessionId,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      ante: level.ante,
      playersRemaining: state.players.values.where((p) => p.isActive).length,
      decisions: List.of(_liveDecisions),
    );
  }

  /// Runs the coach on the spot the human faces and stores what [action] cost
  /// against the coach's own pick. Never allowed to break a hand.
  void _gradeHumanDecision(PokerGame game, GameAction action) {
    final p = game.currentPlayer;
    if (p == null || p.hole.length != 2) return;
    final live = game.players.where((x) => x.inHand && !identical(x, p));
    final eff = live.isEmpty
        ? p.stack
        : math.min(p.stack, live.map((x) => x.stack).reduce(math.max));
    try {
      final r = HandCoach.analyze(
        HandCoachInput(
          hole: p.hole,
          board: game.board,
          pot: game.pot,
          toCall: game.callAmount(p),
          heroCurrentBet: p.currentBet,
          currentBet: game.currentBet,
          effectiveStack: eff,
          bigBlind: game.bigBlind,
          street: game.round,
          raiseCount: game.raiseCountThisRound,
          opponents: live.length,
          opponentLabels: [for (final x in live) x.name],
          canCheck: game.canCheck(p),
          canRaise: p.stack > game.callAmount(p),
          minRaiseTo: game.minRaiseTo(p),
          maxRaiseTo: game.maxRaiseTo(p),
        ),
        analysisAvailable: true,
      );
      if (r.actions.isEmpty) return;
      final best = r.actions[r.recommendedIndex.clamp(0, r.actions.length - 1)];
      final chosen = _matchCoachAction(r.actions, action) ?? best;
      final bb = game.bigBlind <= 0 ? 1 : game.bigBlind;
      _liveDecisions.add(
        EvalDecision(
          playerId: p.id,
          street: game.round.name,
          actualType: action.type.name,
          actualAmount: action.amount,
          potBb: game.pot / bb,
          toCallBb: game.callAmount(p) / bb,
          spr: r.spr,
          equity: r.equity,
          potOdds: r.potOdds,
          chosenLabel: chosen.label,
          // HandCoach returns EV in **chips**. EvalDecision is documented in big
          // blinds, and at tournament stacks the difference is not cosmetic: a
          // session came back reporting 352,111bb of EV given up.
          chosenEv: chosen.ev / bb,
          bestLabel: best.label,
          bestEv: best.ev / bb,
        ),
      );
    } catch (_) {
      // Coaching telemetry must never cost the player a hand.
    }
  }

  ActionEv? _matchCoachAction(List<ActionEv> options, GameAction action) {
    switch (action.type) {
      case ActionType.fold:
        return options.where((o) => o.kind == CoachAction.fold).firstOrNull;
      case ActionType.check:
        return options.where((o) => o.kind == CoachAction.check).firstOrNull;
      case ActionType.call:
        return options.where((o) => o.kind == CoachAction.call).firstOrNull;
      case ActionType.bet:
      case ActionType.raise:
      case ActionType.allIn:
        final sized = options.where((o) => o.toAmount != null).toList();
        if (sized.isEmpty) return null;
        sized.sort(
          (a, b) => (a.toAmount! - action.amount).abs().compareTo(
            (b.toAmount! - action.amount).abs(),
          ),
        );
        return sized.first;
    }
  }

  /// Applies [action] for [actorId] at the human table, recording it for the
  /// opponent-stats replay (street captured before the engine advances it).
  void _applyLive(PokerGame game, String actorId, GameAction action) {
    final street = game.round;
    game.applyAction(action);
    if (statsService != null || onEvalHandRecorded != null) {
      _liveActions.add(
        ActionRecord(
          playerId: actorId,
          street: street,
          type: action.type,
          amount: action.amount,
          potAfter: game.pot,
        ),
      );
    }
  }

  Future<void> _runLiveBots() async {
    final game = _liveGame!;
    while (!game.isHandOver) {
      final cur = game.currentPlayer;
      if (cur == null) break;
      if (cur.id == humanId) {
        _awaitingHuman = true;
        _armTurnTimer();
        _publishTable();
        return; // wait for submitLiveAction
      }
      // A dialog (recap, color-up) shares the same pause flag background
      // simulation already respects — without this, the human's own table
      // kept dealing and playing hands visibly behind the modal, which read
      // as broken rather than paused.
      await _waitWhilePaused();
      if (_tableCtrl.isClosed) return;
      await Future<void>.delayed(_botDelay);
      if (_tableCtrl.isClosed) return;
      // Re-validate against the live game rather than the `cur` captured
      // above: the two awaits just passed (pause wait, bot pacing delay)
      // give other async work a chance to run, and `currentPlayer` can have
      // moved on (or the hand ended) by the time we get back here — applying
      // against a stale reference is exactly what threw "No player is on
      // action" from this loop.
      final freshCur = game.currentPlayer;
      if (freshCur == null || freshCur.id != cur.id) continue;
      final decider = _deciders[cur.id]!;
      final action = decider.decide(game, cur);
      _applyLive(game, cur.id, action);
      _publishTable();
    }
    await _endHumanHand();
  }

  Future<void> _endHumanHand() async {
    final game = _liveGame!;
    final humanTableId = _humanTableId ?? 0;
    _button[humanTableId] = game.buttonIndex;
    // Snapshot the action list before _recordLiveHand clears it, for the replay.
    final liveActions = List<ActionRecord>.of(_liveActions);

    // Recharges the time bank a little for seeing a flop.
    if (humanId != null && game.board.length >= 3) {
      final foldedPreflop = liveActions.any(
        (a) =>
            a.playerId == humanId &&
            a.type == ActionType.fold &&
            a.street == BettingRound.preflop,
      );
      if (!foldedPreflop) _clock.credit(const Duration(seconds: 3));
    }
    _recordLiveHand(game); // fold this table's hand into the opponent reads
    // Sync chips + record this table's bustouts.
    final busts = <String, int>{};
    for (final p in game.players) {
      state.players[p.id]!.chips = p.stack;
      if (p.stack == 0 && state.players[p.id]!.isActive) {
        busts[p.id] = _preChipsLive[p.id] ?? 0;
      }
    }
    final replay = _recorder.recordHand(
      game,
      pre: _preChipsLive,
      tableId: humanTableId,
      busted: busts.keys.toSet(),
      levelIndex: state.levelIndex,
      averageStack: state.averageStack,
      humanTable: true,
      actions: liveActions,
      firedTriggers: _triggerLog.drain(),
      notables: _notablesAt(game),
    );
    // Cached for the "previous hand" button — the player asked to see the
    // hand they just missed, not necessarily the level's single narrated
    // feature hand (which may be a different table, or never gets picked at
    // all). Un-narrated: narration enumerates outs street by street and is
    // only worth paying for if the button is actually pressed.
    _lastHandReplay = replay;
    _lastHandBigBlind = game.bigBlind;
    _lastHandFallbackSummary = replay == null
        ? _summarizeUnreplayedHand(game, liveActions)
        : null;
    // Drop busts from the human's table seats locally (avoids the O(tables) scan).
    if (busts.isNotEmpty) {
      final ht = state.tables.firstWhere(
        (t) => t.id == humanTableId,
        orElse: () => state.tables.first,
      );
      ht.playerIds.removeWhere(busts.containsKey);
    }
    _recordBusts(busts, removeFromTables: false);
    // This hand's results are fully settled — rebalancing is safe again from
    // here until the next _beginHumanHand deals a new one.
    _humanHandActive = false;
    // Feed the human's actual pace into the background-pacing average (see
    // `_avgHumanHandMs`) so background tables slow down to match a player who
    // is taking their time, and speed back up for one who is playing fast.
    final startedAt = _humanHandStartedAt;
    if (startedAt != null) {
      final elapsedMs = DateTime.now().difference(startedAt).inMilliseconds;
      _avgHumanHandMs = _avgHumanHandMs * 0.7 + elapsedMs * 0.3;
    }
    // Every human hand can introduce drift on its own, not only the ones that
    // also finish the tournament or trigger a rebalance — reconciling only on
    // those left a window where a poll right after this hand (before the next
    // rebalance/finish checkpoint) could still observe an off total.
    _reconcileChipDrift();
    // Stack history updates on the human's own pace (every 10 of *their*
    // hands), not the tournament-wide hand counter `_handCounter` — that one
    // ticks on every background table's every hand too, which in a large
    // field would update the chart continuously rather than at a readable
    // cadence.
    if (++_humanHandsPlayed % 10 == 0) {
      _recordStackHistory(state.currentLevel.level);
    }
    if (_maybeFinish()) {
      _publishTournament();
      _publishTable();
      return;
    }
    // The level clock (and therefore when blinds go up) is driven purely by
    // the *player's own* hand count in hands-mode, or real elapsed time in
    // minutes-mode — never by how many background tables have finished.
    _tickLevelRealtime(countHand: true);
    if (state.structure.clockMode == LevelClockMode.minutes) {
      var played = state.clockElapsed;
      for (var i = _startLevelIndex; i < state.levelIndex; i++) {
        played += Duration(minutes: state.structure.durationOf(i));
      }
      _humanClockPlayed = played;
    }
    _publishTournament();

    // Start background table simulation without waiting — player table
    // continues immediately. Guarded against overlap: if the previous round
    // is still running, skip starting a new one rather than have two rounds
    // mutate `state.tables`/`state.players` concurrently — it simply catches
    // up on the next hand once the in-flight round finishes.
    //
    // At most one round is ever in flight: two would mutate
    // `state.tables`/`state.players` concurrently.
    //
    // Rounds are bounded by the player's own hand count, never free-running — an
    // earlier version looped on a timer and lost most of the field's chips. A
    // new round starts on each human hand, and another follows straight away
    // only while the field is still behind the player.
    if (_bgSimRunning) {
      _roundsSkipped++;
    } else {
      _startBackgroundRound(humanTableId);
    }

    // Let the player see the showdown before the next hand deals in. This is
    // deliberately a separate configurable delay from _botDelay (300ms,
    // meant for pacing individual bot actions within a hand) — reusing that
    // one here meant the "pause before next hand" was over before the player
    // had even finished reading the result. Configurable (not hardcoded) so
    // tests can zero it out the same way they already zero out botDelay.
    await Future<void>.delayed(_nextHandDelay);
    if (_tableCtrl.isClosed) return;
    // Busting out is the one hand where "next hand" is actually "leave the
    // felt behind for the rest-of-field resolution screen" — the ordinary
    // between-hands pause (tuned for a quick glance before the next deal)
    // let that switch happen before the player had really seen how their
    // tournament ended. A proportional multiple of the same delay so
    // zeroing it for tests/headless play zeroes this too, rather than a
    // second hardcoded constant to keep in sync.
    if (humanId != null && busts.containsKey(humanId)) {
      await Future<void>.delayed(_nextHandDelay * 2);
      if (_tableCtrl.isClosed) return;
    }
    // Don't deal the next hand out from under a dialog (recap, color-up) —
    // same shared pause flag `_runLiveBots` now waits on for the same reason.
    await _waitWhilePaused();
    if (_tableCtrl.isClosed) return;
    await _beginHumanHand();
  }

  void _startBackgroundRound(int humanTableId) {
    _bgSimRunning = true;
    final before = _handCounter;
    _stats = _RoundStats();
    final mode =
        _canPlayInParallel([
          for (final t in state.tables)
            if (t.id != humanTableId && t.size >= 2) t,
        ])
        ? PacingMode.parallel
        : PacingMode.serial;
    _bgSimFuture = _simulateBackgroundTables(humanTableId);
    _bgSimFuture!.then((finished) {
      _bgSimRunning = false;
      if (_tableCtrl.isClosed) return;
      _logRound(mode);
      // Once the human is out, the finishing loop owns the field.
      if (finished || _resolvingHeadless) return;
      // Every round can introduce drift, not just the rounds that happen to
      // also rebalance — reconciling only on a rebalance/finish left a gap
      // where a `check('during')`-style read could observe a still-off
      // total in between. Reconcile after every round instead.
      _reconcileChipDrift();
      // Rebalance now that this round's busts are known. Guarded on
      // `_humanHandActive` (no hand in progress at all) rather than
      // `!_awaitingHuman`, since the latter is also false while bots are
      // still acting mid-hand — letting a rebalance run then was a real
      // source of chip drift. `_liveGame == null` was tried first and was
      // wrong in the other direction: it's only ever null once the human
      // has busted, so it silently blocked rebalancing (and therefore
      // table breaking) for the rest of the tournament after hand one.
      //
      // In a large field this round can take longer than the human's own
      // hand, so `_humanHandActive` is frequently already true again by the
      // time it finishes — deferred to `_rebalancePending` rather than
      // dropped; `_beginHumanHand` applies it at the next safe point
      // (before the next hand starts) instead of it just never happening.
      if (state.status == TournamentStatus.finished) return;
      if (_humanHandActive) {
        _rebalancePending = true;
      } else {
        _noteTableBreak(
          seatManager.rebalance(state, tableSize, protect: _protectedTables()),
        );
        _dropFeatureTableIfBroken();
        _reconcileChipDrift();
        _publishTournament();
      }
      // Catch up on rounds that hands were dealt faster than. A round that
      // played nothing ends the chain, so it can't spin.
      final next = _humanTableId;
      if (next != null && _handCounter > before && _fieldIsBehind) {
        _startBackgroundRound(next);
      }
    });
  }

  /// Starts the lightweight real-time timer (from [startLive]): ticks the
  /// minutes-mode level clock and the away-pause check every few seconds,
  /// independent of the human's own hand cadence, so a distracted player
  /// doesn't silently freeze the level clock — but *never* touches
  /// `state.tables`/`state.players`, unlike background simulation (which
  /// stays strictly one round per human hand; see `_endHumanHand`).
  void _startRealtimeTicker() {
    _realtimeTicker?.cancel();
    const interval = Duration(seconds: 3);
    _realtimeTicker = Timer.periodic(interval, (_) {
      if (_tableCtrl.isClosed) {
        _realtimeTicker?.cancel();
        return;
      }
      _checkAwayPause();
      // Pausing (manual, recap, hand-for-hand, or away) must stop the level
      // clock too — a real tournament director's clock stops when they call
      // pause, not just the background tables. `_tickLevelRealtime` computes
      // elapsed as `now - _levelStartedAt` fresh each call rather than
      // accumulating, so simply skipping the tick isn't enough: the very
      // next un-paused tick would jump forward by the entire paused
      // duration. Instead, push `_levelStartedAt` forward by this tick's
      // interval while paused, so elapsed real time excludes the pause.
      if (_bgSimulator.isPaused) {
        _levelStartedAt = _levelStartedAt?.add(interval);
        return;
      }
      if (state.status != TournamentStatus.finished) {
        _tickLevelRealtime(countHand: false);
      }
    });
  }

  /// How long the player's current hand can sit awaiting their action before
  /// the field auto-pauses, on the assumption they've stepped away.
  static const _awayTimeout = Duration(minutes: 5);

  /// Sets/clears the away-pause based on how long the player's current hand
  /// has been waiting on them — re-run on every poll tick inside
  /// [_waitWhilePaused] so it clears itself the moment they act, not only the
  /// next time the outer loop happens to check.
  void _checkAwayPause() {
    final startedAt = _humanHandStartedAt;
    final away =
        _awaitingHuman &&
        startedAt != null &&
        DateTime.now().difference(startedAt) > _awayTimeout;
    if (away) {
      _bgSimulator.pauseForAway();
    } else {
      _bgSimulator.resumeFromAway();
    }
  }

  // ---- Shot clock -------------------------------------------------------
  //
  // A distinct mechanism from the away-pause above: this times one decision
  // and auto-acts on it; it never pauses the background field. Driven by a
  // 1s poll rather than a single `Timer` fired exactly at the deadline, so
  // it can check `_bgSimulator.isPaused` every tick — any pause reason
  // (manual, recap, hand-for-hand, away) freezes it by shifting
  // `_turnDeadline` forward in lockstep with paused wall-clock time, the
  // same anchor-shifting trick `_startRealtimeTicker` uses for the level
  // clock. Republishing on every freeze tick means a client computing
  // `deadline.difference(now)` on the newly-shifted deadline sees the same
  // remaining time it did before the pause — no separate "paused" flag
  // needs to reach the UI at all.

  /// Holds the shot clock off entirely — used while a fresh tournament's
  /// shuffle-up-and-deal banner is still covering the (already-dealt) first
  /// hand, so the clock can't run out under a screen the player hasn't
  /// dismissed yet. Also pauses via the same dialog-pause flag every other
  /// modal uses, which is what stops the *level* clock too — `startLive`
  /// starts its real-time ticker (`_levelStartedAt`/`_startRealtimeTicker`)
  /// unconditionally, before the banner is ever dismissed, so without this
  /// the blind clock was silently burning real time under the banner even
  /// though the shot clock itself was correctly held. See [releaseTurnClock].
  void holdTurnClock() {
    _turnClockHeld = true;
    _bgSimulator.pauseForDialog();
  }

  /// Releases a hold from [holdTurnClock] and, if a human turn is already
  /// waiting, starts the clock for it now.
  void releaseTurnClock() {
    if (!_turnClockHeld) return;
    _turnClockHeld = false;
    _bgSimulator.resumeAfterDialog();
    if (_awaitingHuman && _liveGame != null) {
      _armTurnTimer();
      _publishTable();
    }
  }

  /// Starts (or restarts) the shot clock for the human's current turn. A
  /// no-op while [holdTurnClock] is in effect — [_turnDeadline] stays null,
  /// so the countdown simply doesn't render yet.
  void _armTurnTimer() {
    if (_turnClockHeld) return;
    _turnDeadline = _clock.startTurn();
    _turnTimer?.cancel();
    _turnTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _tickTurnClock(),
    );
  }

  void _tickTurnClock() {
    if (_turnDeadline == null) {
      _turnTimer?.cancel();
      return;
    }
    if (_bgSimulator.isPaused) {
      _turnDeadline = _turnDeadline!.add(const Duration(seconds: 1));
      _publishTable();
      return;
    }
    if (DateTime.now().isBefore(_turnDeadline!)) return;
    _onTurnTimeout();
  }

  void _onTurnTimeout() {
    final game = _liveGame;
    if (game == null || !_awaitingHuman) {
      _turnTimer?.cancel();
      return;
    }
    final cur = game.currentPlayer;
    if (cur == null || cur.id != (humanId ?? 'e0')) {
      _turnTimer?.cancel();
      return;
    }

    final extended = _clock.extend();
    if (extended != null) {
      _turnDeadline = extended;
      _publishTable();
      return; // the ticker keeps running and will check again next second
    }

    _turnTimer?.cancel();
    _turnDeadline = null;
    unawaited(
      submitLiveAction(
        game.canCheck(cur) ? const GameAction.check() : const GameAction.fold(),
      ),
    );
  }

  /// Whether the level clock is currently frozen — manual pause, the recap
  /// dialog, hand-for-hand, or an away-timeout. This is the single source of
  /// truth `_startRealtimeTicker` itself checks before advancing the clock;
  /// surfaced so the UI's own client-side countdown extrapolation
  /// (`LevelClockBadge`) can freeze in step with it instead of ticking down
  /// on wall-clock time regardless of pause state.
  bool get isPaused => _bgSimulator.isPaused;

  /// Pause background simulation of other tables.
  void pauseSimulation() {
    _bgSimulator.pause();
  }

  /// Resume background simulation of other tables.
  void resumeSimulation() {
    _bgSimulator.resume();
  }

  /// Auto-pause while the level recap dialog is on screen — the player is
  /// reading it, so a background table shouldn't be racing through hands
  /// unseen underneath. Separate from [pauseSimulation] (the user's manual
  /// pause button) so the two don't fight over one flag.
  void pauseForRecap() {
    _bgSimulator.pauseForRecap();
    // Nothing else is going to publish a fresh table snapshot while paused
    // (that's the whole point of pausing) — so the shot-clock badge's
    // `turnClockPaused` flag would otherwise sit stale at "not paused" for
    // as long as the recap stays on screen, since `_publishTable` only
    // normally fires reactively off further hand events.
    _publishTable();
  }

  /// Resume background simulation once the recap dialog closes.
  void resumeAfterRecap() {
    _bgSimulator.resumeAfterRecap();
    _publishTable();
  }

  /// Auto-pause while any other modal (previous-hand replay, opponent range
  /// read, color-up) is on screen — same reasoning as [pauseForRecap], and
  /// this is also what freezes the human's own shot clock while a popup sits
  /// on top of it (see `_tickTurnClock`).
  void pauseForDialog() {
    _bgSimulator.pauseForDialog();
    _publishTable();
  }

  /// Resume once that modal closes.
  void resumeAfterDialog() {
    _bgSimulator.resumeAfterDialog();
    _publishTable();
  }
}
