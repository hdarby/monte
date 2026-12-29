part of 'tournament_controller.dart';

extension TournamentControllerBackground on TournamentController {
  /// Runs the tournament to a champion (bounded by [maxHands] as a safety net).
  void runToCompletion({int maxHands = 200000}) {
    while (state.status != TournamentStatus.finished &&
        _handCounter < maxHands) {
      step();
    }
  }

  /// One round: play a single hand at every playable table, record bustouts
  /// (together, worst-first, on the bubble so finish places are fair), then
  /// rebalance and advance the level clock.
  void step() {
    final handForHand = _beginRound();
    final roundBusts = <String, int>{}; // id -> chips at start of hand
    for (final table in List.of(state.tables)) {
      if (table.size < 2) continue;
      _stats.play.start();
      final busts = _playHand(table);
      _stats.play.stop();
      _stats.applied++;
      if (handForHand) {
        roundBusts.addAll(busts);
      } else {
        // _playHand already dropped busts from their table's seats.
        _recordBusts(busts, removeFromTables: false);
        if (_maybeFinish()) {
          _reconcileChipDrift();
          return;
        }
      }
    }
    _endRound(handForHand, roundBusts);
  }

  /// [step] with the hands played on the worker isolates. Returns false, having
  /// done nothing further, if the workers died.
  Future<bool> _stepInParallel() async {
    final handForHand = _beginRound();
    final roundBusts = <String, int>{};
    final ids = [
      for (final t in state.tables)
        if (t.size >= 2) t.id,
    ];
    final batchSize = _bgSimulator.workerCount * 16;
    for (var start = 0; start < ids.length; start += batchSize) {
      final byId = {for (final t in state.tables) t.id: t};
      final field = TournamentController.fieldViewOf(state);
      _stats.play.start();
      final results = await _bgSimulator.play([
        for (final id in ids.skip(start).take(batchSize))
          if ((byId[id]?.size ?? 0) >= 2) _jobFor(byId[id]!, field),
      ]);
      _stats.play.stop();
      if (_tourCtrl.isClosed) return true;
      if (results == null) {
        // Keep what earlier batches busted; the next round runs in-thread.
        _recordBusts(roundBusts, removeFromTables: false);
        return false;
      }
      _applyResults(results, bustsTogether: handForHand ? roundBusts : null);
      if (!handForHand && _maybeFinish()) return true;
    }
    _endRound(handForHand, roundBusts);
    return true;
  }

  bool _beginRound() {
    final handForHand = seatManager.shouldGoHandForHand(state, tableSize);
    state.status = handForHand
        ? TournamentStatus.handForHand
        : TournamentStatus.running;
    return handForHand;
  }

  void _endRound(bool handForHand, Map<String, int> roundBusts) {
    if (handForHand) {
      _recordBusts(roundBusts, removeFromTables: false);
      if (_maybeFinish()) {
        _reconcileChipDrift();
        return;
      }
    }
    _noteTableBreak(
      seatManager.rebalance(state, tableSize, protect: _protectedTables()),
    );
    _dropFeatureTableIfBroken();
    _reconcileChipDrift();
    _tickLevel();
    onRound?.call();
  }

  /// Marks seats newly arrived at [table] (e.g. from a break/rebalance) as
  /// "new" for exactly one hand — the one about to be dealt — clearing
  /// whoever's "new" flag was set the *previous* time this table was played.
  ///
  /// Shared by [_playHand] (background/headless tables) and
  /// `_beginHumanHand` (the human's own live table): both deal a hand for a
  /// `TournamentTable` and need the same lifecycle, and the human's own table
  /// used to never call this at all — arrivals there were silently never
  /// marked "new" because only the background path did the detection,
  /// which is exactly backwards: nobody watches a background table's seats
  /// highlight, and the human's own table is the one place this is ever
  /// actually seen.
  ///
  /// Done as a clear-then-detect pair rather than clearing the moment a
  /// player acts (the original approach): a hand plays out synchronously in
  /// one call, so clearing mid-hand added and removed the flag before any
  /// snapshot showing it as "new" was ever published — the highlight was
  /// never actually visible for a full hand.
  void _updateNewToTableTracking(TournamentTable table) {
    for (final seatId in table.playerIds) {
      if (_playerTableMap[seatId] == table.id) {
        _newToTablePlayers.remove(seatId);
      }
    }
    for (final seatId in table.playerIds) {
      final oldTable = _playerTableMap[seatId];
      if (oldTable != table.id) {
        _newToTablePlayers.add(seatId);
        _playerTableMap[seatId] = table.id;
      }
    }
  }

  /// Plays one hand at [table] and returns the players who busted (id -> their
  /// chips at the start of the hand, for worst-first place ordering). Does NOT
  /// record them — the caller decides when (immediately, or after the round on
  /// the bubble).
  ///
  /// [isBackground] when true uses faster decision heuristics to speed up
  /// simulation while maintaining personality consistency and skill ordering.
  Map<String, int> _playHand(
    TournamentTable table, {
    bool isBackground = false,
  }) {
    _handCounter++;
    _updateNewToTableTracking(table);

    final level = state.currentLevel;
    final seatIds = List<String>.of(table.playerIds);
    final enginePlayers = [for (final id in seatIds) _synced(id)];
    final schedule = _scheduleFor(table.id);
    final game = PokerGame(
      players: enginePlayers,
      smallBlind: level.smallBlind,
      bigBlind: level.bigBlind,
      ante: level.ante,
      chipUnit: _chipUnitFor(level),
      gameType: schedule.current,
      deck: Deck(
        random: Random(seed * 131071 + table.id * 8191 + _handCounter),
      ),
    )..buttonIndex = (_button[table.id] ?? 0) % enginePlayers.length;

    final pre = {for (final p in enginePlayers) p.id: p.stack};
    game.startHand();
    schedule.recordHandDealt(
      enginePlayers.where((p) => p.hole.isNotEmpty).length,
    );
    if (game.isHandOver) return const {}; // not enough funded (defensive)
    // Capture the action list (only when a human's watching → recaps are on) so
    // the level's biggest pot can be replayed street by street.
    final actions = _chronicling ? <ActionRecord>[] : null;
    while (!game.isHandOver) {
      final cur = game.currentPlayer;
      if (cur == null) break;
      final street = game.round;
      final decider = _deciders[cur.id]!;
      // Every seat, background tables included, gets a real decision — the
      // fast heuristic sampling (fold/call-only, real decider only 1-in-N
      // actions) was producing visibly off-feeling play, not just faster
      // play. Background tables run through the same PokerGame engine and
      // PersonalityPolicy/ProfilePolicy deciders as the human's own table.
      final action = decider.decide(game, cur);
      game.applyAction(action);
      actions?.add(
        ActionRecord(
          playerId: cur.id,
          street: street,
          type: action.type,
          amount: action.amount,
          potAfter: game.pot,
        ),
      );
    }
    _button[table.id] = game.buttonIndex;

    // Sync stacks back to tournament chips and surface bustouts.
    final busts = <String, int>{};
    for (final p in enginePlayers) {
      state.players[p.id]!.chips = p.stack;
      if (p.stack == 0 && state.players[p.id]!.isActive) {
        busts[p.id] = pre[p.id]!;
      }
    }
    // Tilt accumulates at every table, not just the human's — a player moved to
    // your table part-way through a level should arrive in whatever state their
    // last hour put them in, not freshly calm.
    _mental.observeResults(
      seatIds: [for (final p in enginePlayers) p.id],
      bigBlind: level.bigBlind,
      profileOf: (id) => _profileBySeat[id],
      netOf: (id) => (state.players[id]?.chips ?? 0) - (pre[id] ?? 0),
      enteredPot: (id) => enginePlayers
          .firstWhere((p) => p.id == id, orElse: () => enginePlayers.first)
          .vpip,
    );
    _recorder.recordHand(
      game,
      pre: pre,
      tableId: table.id,
      busted: busts.keys.toSet(),
      levelIndex: state.levelIndex,
      averageStack: state.averageStack,
      actions: actions ?? const [],
      firedTriggers: _triggerLog.drain(),
      notables: _notablesAt(game),
    );
    // Drop the busted players from *this* table's seats directly — the busts all
    // happened here, so there's no need for the O(tables) scan that made huge
    // fields quadratic. The caller records the finish/payout with the global
    // seat-removal skipped.
    if (busts.isNotEmpty) table.playerIds.removeWhere(busts.containsKey);
    return busts;
  }

  /// The persistent engine player for [id], its stack refreshed from the live
  /// tournament chip count (so rebuys/re-entries take effect).
  Player _synced(String id) {
    final ep = _enginePlayers[id]!;
    ep.stack = state.players[id]!.chips;
    return ep;
  }

  void _recordBusts(Map<String, int> busts, {bool removeFromTables = true}) {
    if (busts.isEmpty) return;
    final ordered = busts.keys.toList()
      ..sort(
        (a, b) => busts[a]!.compareTo(busts[b]!),
      ); // fewest chips = worst place
    state.recordBustouts(ordered, removeFromTables: removeFromTables);

    // One-time time-bank refills on reaching the money / the final table —
    // busting is the only thing that can move `playersRemaining` across
    // either threshold, so this is the one place both transitions can ever
    // happen, whether the bust came from the human's own table or a
    // background one.
    if (!_reachedMoney && state.inMoney) {
      _reachedMoney = true;
      _clock.refill();
    }
    if (!_reachedFinalTable &&
        state.tables.length <= 1 &&
        state.playersRemaining > 1) {
      _reachedFinalTable = true;
      _clock.refill();
    }

    // Bot re-entry: the human gets an explicit choice (see
    // `TournamentController.attemptHumanReentry`), not an automatic roll.
    for (final id in ordered) {
      if (id != humanId) _maybeReenterBot(id);
    }
  }

  /// Rolls whether a busted bot seat re-enters, if the structure and level
  /// still allow it at all.
  ///
  /// A named personality (pro or amateur) reenters as *itself* — same
  /// profile, same decider, just a fresh stack — reactivated in place via
  /// [TournamentState.rebuy]. An anonymous generated filler reentering as
  /// itself would not read as anything (nobody remembers a random name), so
  /// instead the seat is handed to a freshly-drawn generated profile: same
  /// mechanism, a different persona shows up in the vacated chair.
  void _maybeReenterBot(String id) {
    if (!state.structure.allowsRebuys) return;
    final p = state.players[id];
    if (p == null || p.isActive) return;
    if (p.rebuysUsed >= state.structure.maxRebuys) return;
    if (state.currentLevel.level > state.structure.reentryLevelCutoff) return;
    final profile = _profileBySeat[id];
    if (profile == null) return;

    // A plain bit-mixing salt, not a meaningful constant — keep it within
    // 2^53 so dart2js (doubles, not real 64-bit ints) can represent it exactly.
    final rng = _reentryRng ??= Random(seed ^ 0x9E3779B9);
    if (profile.generated) {
      if (rng.nextDouble() >= 0.5) return;
      final pool = isAmateurProfile(profile)
          ? _fieldBuilder.recreational
          : _fieldBuilder.pros;
      if (pool.isEmpty) return;
      final fresh = pool[rng.nextInt(pool.length)]
          .atStakes(FieldBuilder.stakesPressure(buyIn))
          .renamed(_fieldBuilder.uniqueName(_usedNames), generated: true);
      _profileBySeat[id] = fresh;
      _enginePlayers[id]!.name = fresh.name;
      _deciders[id] = _buildDeciderFor(id, int.parse(id.substring(1)), fresh);
      if (!state.rebuy(id, chips: state.structure.startingStack)) return;
      state.players[id]!.name = fresh.name;
    } else {
      final reentersAtAll = isAmateurProfile(profile) ? 0.33 : 0.50;
      if (rng.nextDouble() >= reentersAtAll) return;
      if (!state.rebuy(id, chips: state.structure.startingStack)) return;
    }
    _reseatReentrant(id);
    _reentriesThisLevel++;
  }

  /// Rebuilds a decider identically to how [TournamentController.create]
  /// built the original one for this seat — needed when a generated seat's
  /// profile changes mid-tournament (see [_maybeReenterBot]), since the
  /// decider closes over the specific [profile] it plays.
  DecisionPolicy _buildDeciderFor(
    String id,
    int seatIndex,
    PlayerProfile profile,
  ) {
    final reads = statsService?.readsFor(
      (seat) => _identityBySeat[seat],
      observerId: _identityBySeat[id],
    );
    final atHumanTable =
        humanId != null &&
        _humanTableId != null &&
        state.tables
            .firstWhere(
              (t) => t.id == _humanTableId,
              orElse: () => state.tables.first,
            )
            .playerIds
            .contains(id);
    return buildSeatDecider(
      profile,
      random: Random(seed * 1000 + seatIndex),
      icmRandom: Random(seed * 977 + seatIndex),
      icmAware: _icmAware,
      context: (g, p) => TournamentController.contextOf(state, p.stack, p.id),
      reads: reads,
      triggers: _triggerLog,
      mental: _mental,
      tableCount: () => state.tables.length,
      equityTableCount: () => atHumanTable ? 1 : state.tables.length,
    );
  }

  /// Seats a just-reactivated player at the table with room, opening a fresh
  /// one if every existing table is already at [tableSize] — `rebuy` only
  /// updates the ledger (chips/status/prize), it never touches `state.tables`
  /// (see its doc), so a reactivated player is otherwise active in the player
  /// map but seated nowhere, and would simply never get dealt in.
  void _reseatReentrant(String id) {
    if (state.tables.isEmpty) {
      state.tables.add(TournamentTable(id: 0, playerIds: [id]));
    } else {
      final target = state.tables.reduce((a, b) => a.size <= b.size ? a : b);
      if (target.size < tableSize) {
        target.playerIds.add(id);
      } else {
        final newId = state.tables.map((t) => t.id).reduce(max) + 1;
        state.tables.add(TournamentTable(id: newId, playerIds: [id]));
      }
    }
    _noteTableBreak(
      seatManager.rebalance(state, tableSize, protect: _protectedTables()),
    );
  }

  bool _maybeFinish() {
    if (state.playersRemaining > 1) return false;
    state.declareChampion();
    _recordCareer();
    return true;
  }

  /// Writes the finished event to the career store, once.
  ///
  /// Recorded at the champion, which includes the stretch played out headless
  /// after the human busted — so a career page reflects whole fields rather
  /// than only the events its owner survived.
  void _recordCareer() {
    final store = resultStore;
    if (store == null || _careerRecorded) return;
    // Flipped before the async dedup check below resolves, not after — a
    // second `_maybeFinish()` call on *this* instance (shouldn't normally
    // happen, but this is the only guard against it) must not race the
    // first one's still-in-flight write.
    _careerRecorded = true;
    final faced = _facedHuman;
    final id = tournamentId;
    final result = TournamentResult(
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      structureName: state.structure.name,
      buyIn: buyIn,
      entrants: state.players.length,
      finishes: [
        for (final p in state.players.values)
          TournamentFinish(
            profileId: _profileBySeat[p.id]?.id ?? (p.isHuman ? 'human' : p.id),
            name: p.name,
            place: p.finishPlace ?? 0,
            prize: p.prizeWon,
            isHuman: p.isHuman,
            facedHuman: faced.contains(p.id),
            generated: _profileBySeat[p.id]?.generated ?? false,
            rebuysUsed: p.rebuysUsed,
          ),
      ],
      tournamentId: id,
    );
    // A save taken near the end of this same tournament, reloaded and run to
    // completion again, would otherwise be indistinguishable from a
    // genuinely new entry — same buy-in credited twice, same prize paid out
    // twice. Checked fresh against the store rather than a cache, so this
    // holds even for a controller that never went through `startLive`
    // (headless resolution, tests).
    store.loadAll().then((results) {
      if (id.isNotEmpty && results.any((r) => r.tournamentId == id)) return;
      store.record(result);
      // The event is over — any lingering save of it (e.g. one taken near
      // the end, before the final hands played out) would otherwise let the
      // same deep run be reloaded and replayed for another shot at this
      // same prize/career credit. The check above already guards the
      // credit; this removes the temptation to even try.
      final saves = saveStore;
      if (saves == null) return;
      saves.list().then((all) async {
        for (final s in all) {
          if (s.tournamentId == id) await saves.delete(s.id);
        }
      });
    });
  }

  /// Headless-only level tick (used by [step]/`runToCompletion`, tests): a
  /// nominal wall-clock slice per round, since there's no real player pace to
  /// read time from. Live play uses [_tickLevelRealtime] instead.
  void _tickLevel() {
    final before = state.currentLevel;
    switch (state.structure.clockMode) {
      case LevelClockMode.hands:
        state.handsThisLevel++;
      case LevelClockMode.minutes:
        state.clockElapsed += _headlessClockStep;
    }
    if (state.maybeAdvanceLevel()) {
      _pickFeatureTable();
      _maybeColorUp(before, state.currentLevel);
      _buildRecap(before.level, before.bigBlind);
      _recorder.beginLevel(
        state.activePlayers,
      ); // snapshot the new level's starting stacks
    }
  }

  /// Live-play level tick: hands-mode still counts the player's own hands
  /// (only when [countHand], so the background loop's periodic calls don't
  /// double-count); minutes-mode reads real elapsed time since the level
  /// started, so the level advances on the real clock whether or not anyone
  /// is mid-hand — a real tournament clock doesn't pause for a distracted
  /// player, and this is what lets the background loop advance it even if
  /// the human never acts.
  void _tickLevelRealtime({required bool countHand}) {
    final before = state.currentLevel;
    switch (state.structure.clockMode) {
      case LevelClockMode.hands:
        if (countHand) state.handsThisLevel++;
      case LevelClockMode.minutes:
        if (_levelStartedAt != null) {
          state.clockElapsed = DateTime.now().difference(_levelStartedAt!);
        }
    }
    if (state.maybeAdvanceLevel()) {
      _levelStartedAt = DateTime.now();
      _pickFeatureTable();
      _maybeColorUp(before, state.currentLevel);
      _buildRecap(before.level, before.bigBlind);
      _recorder.beginLevel(
        state.activePlayers,
      ); // snapshot the new level's starting stacks
    }
  }

  /// Builds and stores the recap for the level [levelJustFinished] just closed.
  void _buildRecap(int levelJustFinished, int bigBlind) {
    if (!_chronicling) return;
    final currentChips = {for (final p in state.activePlayers) p.id: p.chips};
    final finishPlaces = <String, int>{};
    final prizes = <String, int>{};
    final rebuysUsed = <String, int>{};
    for (final p in state.players.values) {
      if (p.finishPlace != null) finishPlaces[p.id] = p.finishPlace!;
      if (p.prizeWon > 0) prizes[p.id] = p.prizeWon;
      rebuysUsed[p.id] = p.rebuysUsed;
    }
    // This level's deltas, not the lifetime-cumulative totals — a table that
    // didn't exist at level start (a post-break survivor table, say) is
    // counted from 0, same as every other live table.
    final bgDeltas = [
      for (final e in _bgTableHands.entries)
        e.value - (_bgTableHandsAtLevelStart[e.key] ?? 0),
    ];
    lastRecap = chronicle.buildRecap(
      levelJustFinished: levelJustFinished,
      playersLeft: state.playersRemaining,
      averageStack: state.averageStack,
      bigBlind: bigBlind,
      paidPlaces: state.paidPlaces,
      inMoney: state.inMoney,
      humanId: humanId!,
      currentChips: currentChips,
      finishPlaces: finishPlaces,
      prizes: prizes,
      reentriesThisLevel: _reentriesThisLevel,
      debugAvgHandsPerTable: bgDeltas.isEmpty
          ? 0
          : bgDeltas.reduce((a, b) => a + b) / bgDeltas.length,
      debugHumanHands: _humanHandsPlayed - _humanHandsAtLevelStart,
      rebuysUsed: rebuysUsed,
      favoriteSeatIds: {for (final p in _favoriteSeats()) p.id},
      pulse: _recapPulse(),
    );
    _reentriesThisLevel = 0;
    _humanHandsAtLevelStart = _humanHandsPlayed;
    _bgTableHandsAtLevelStart = Map.of(_bgTableHands);
  }

  /// The live facts the recap's colour sections read: who is tilted or has
  /// gone quiet (from the mental model), the human's table, the pay ladder.
  RecapPulse _recapPulse() {
    final tilt = <String, double>{};
    final idle = <String, int>{};
    for (final p in state.activePlayers) {
      final ms = _mental.stateFor(p.id);
      if (ms == null) continue;
      if (ms.isTilted) tilt[p.id] = ms.tiltPressure;
      idle[p.id] = ms.handsSinceVpip;
    }
    final hid = humanId;
    final table = hid == null
        ? null
        : state.tables.where((t) => t.playerIds.contains(hid)).firstOrNull;
    return RecapPulse(
      tilt: tilt,
      idleHands: idle,
      humanTable: table == null ? const [] : List.of(table.playerIds),
      payouts: state.payoutTable,
    );
  }

  /// Appends one point to every seat's stack-over-time series (see
  /// `stackHistoryFor`/`averageStackHistory`) — called once at the start of
  /// the tournament and every 10 hands after that (see `_endHumanHand`),
  /// which is cheap even for a huge field (one int per seat per point, and
  /// nowhere near one per hand across the whole field) and about as fine a
  /// cadence as a chart can actually read. A busted seat's stack is simply 0
  /// from its bust point onward, which is the factually correct value, not a
  /// gap to fill in. [level] is just whatever level is current when this is
  /// called — points don't line up one-to-one with levels any more.
  void _recordStackHistory(int level) {
    _historyLevels.add(level);
    _averageStackHistory.add(state.averageStack);
    for (final p in state.players.values) {
      (_stackHistory[p.id] ??= []).add(p.chips);
    }
  }

  /// If the new level retires a chip denomination, races off the field's odd
  /// chips into whole new-unit chips, applies the deltas, and records the
  /// event for display.
  void _maybeColorUp(BlindLevel before, BlindLevel after) {
    final oldUnit = _chipUnitFor(before);
    final newUnit = _chipUnitFor(after);
    if (newUnit <= oldUnit) return;
    if (newUnit > _displayChipUnit) _displayChipUnit = newUnit;

    // Raced per table, settled at that table: a real chip race is a physical
    // event run by one table's dealer with that table's own rack, so no chip
    // ever crosses a table line. Each table's odd chips are raced for whole
    // new chips (biggest remainder first), and whatever sub-chip pool is left
    // is rounded to the nearest chip (see `ChipSet.colorUpTableNearest`) — up
    // for the biggest remainder when at least half a chip, otherwise down.
    // That means the field's total drifts by under half a new chip per table
    // per race, tracked in [colorUpDrift]; it is what a real floor does.
    final nonZero = <String, int>{};
    for (final table in state.tables) {
      final tableStacks = {
        for (final id in table.playerIds)
          if (state.players[id]?.isActive ?? false)
            id: state.players[id]!.chips,
      };
      if (tableStacks.isEmpty) continue;
      chips.colorUpTableNearest(tableStacks, newUnit).forEach((id, d) {
        if (d != 0) {
          state.players[id]!.chips += d;
          colorUpDrift += d;
          nonZero[id] = d;
        }
      });
    }
    // Show only the player's own table: a thousand-runner race listing nine
    // hundred strangers gaining and losing odd chips buries the one line the
    // player came for — what happened to them and their table.
    final here = humanId == null
        ? null
        : state.tables
              .where((t) => t.playerIds.contains(humanId))
              .firstOrNull
              ?.playerIds
              .toSet();
    final shown = here == null
        ? nonZero
        : {
            for (final e in nonZero.entries)
              if (here.contains(e.key)) e.key: e.value,
          };
    lastColorUp = ColorUpEvent(
      oldUnit: oldUnit,
      newUnit: newUnit,
      deltas: shown,
    );
  }

  /// Plays one hand at every non-human table, yielding to the event loop so the
  /// UI stays responsive and can paint the progress bar. Returns true if the
  /// tournament ended during the round (caller should stop). Emits [SimProgress]
  /// as it goes, and a final "done" so the UI hides the bar.
  ///
  /// Background tables run independently with their own hand timers, paced to
  /// match the player's table speed. Respects pause/resume state and hand-for-hand
  /// rules (paused during hand-for-hand so all tables end at the same hand count).
  ///
  /// Yield cadence depends on whether a real frame yield is available
  /// ([_yieldToFrame], live play only):
  /// - **With** one: every table yields. A table's hand can now cost real
  ///   money (an MCTS-driven table at the small-field cutover is a couple
  ///   hundred ms, not the near-instant heuristic case this cadence was
  ///   tuned for), and the old `_simYieldEvery` cadence only yielded the
  ///   *first* and *last* table in a batch — everything between ran as one
  ///   uninterrupted block, up to 6 tables' worth with nothing to stop it.
  /// - **Without** one (headless/batch: `runToCompletion`, tests, benchmark
  ///   scripts) — the coarser `_simYieldEvery` cadence, since a real frame
  ///   yield isn't available to wait on anyway and yielding every table
  ///   across a large field is pure overhead nobody is watching.
  /// Ceiling on the per-table pacing delay in [_simulateBackgroundTables] —
  /// a huge field splits `_avgHumanHandMs` across hundreds of tables and
  /// would otherwise compute a near-zero delay anyway, but this keeps a
  /// stalled or stuck `_avgHumanHandMs` (e.g. a very first, unmeasured hand)
  /// from ever pacing a single table for an unreasonable stretch.
  static const double _maxPaceMsPerTable = 4000;

  Future<bool> _simulateBackgroundTables(int humanTableId) async {
    final tables = [
      for (final t in List.of(state.tables))
        if (t.id != humanTableId && t.size >= 2) t,
    ];
    final total = tables.length;
    if (total == 0) return false; // No background tables to simulate

    if (_canPlayInParallel(tables)) {
      return _simulateInParallel([for (final t in tables) t.id]);
    }

    final live = _yieldToFrame != null;
    // Waiting for a frame costs up to 16ms, more than a hand itself, so it is
    // only done when enough work has piled up to make the UI notice.
    final sinceYield = Stopwatch()..start();

    // Pause (recap dialog on screen, or the user's manual pause button) is
    // checked between tables, never mid-hand — a table always finishes
    // whatever hand it's on before the loop honours a pause.
    for (var i = 0; i < tables.length; i++) {
      await _waitWhilePaused();
      if (_tableCtrl.isClosed) return true;

      // Re-check here, not just at the round-start snapshot above: a rebalance
      // can empty a table, or move the human to it, after it was captured.
      if (tables[i].playerIds.length < 2 || tables[i].id == _humanTableId) {
        continue;
      }

      final tableId = tables[i].id;
      final tooFarAhead = _tooFarAhead(tableId);
      if (!tooFarAhead) {
        _stats.play.start();
        final busts = _playHand(tables[i], isBackground: true);
        _stats.play.stop();
        _stats.applied++;
        _recordBusts(busts, removeFromTables: false);
        _bgTableHands[tableId] = (_bgTableHands[tableId] ?? 0) + 1;
        // Reconcile after every table's hand, not just at round end — a poll
        // landing mid-round could otherwise observe a still-drifted total.
        _reconcileChipDrift();

        if (_maybeFinish()) {
          _emitSim(total, total);
          _publishTournament();
          return true;
        }
      }

      final yieldNow = live
          ? sinceYield.elapsedMilliseconds >= 12
          : i % TournamentController._simYieldEvery == 0;
      if (yieldNow || i == tables.length - 1) {
        _emitSim(i + 1, total);
        await (_yieldToFrame?.call() ?? Future<void>.delayed(Duration.zero));
        if (_tableCtrl.isClosed) return true;
        sinceYield.reset();
      }
      // Pace a small round against the player's own measured hand duration, so
      // the field doesn't visibly race ahead of them — unless this table has
      // fallen behind. Live play only.
      if (live && !tooFarAhead) {
        final tooFarBehind =
            _humanHandsPlayed > 0 &&
            (_bgTableHands[tableId] ?? 0) <= (_humanHandsPlayed * 0.9).floor();
        if (!tooFarBehind) {
          final targetMs = _avgHumanHandMs / total;
          final extra = targetMs.clamp(0.0, _maxPaceMsPerTable);
          await Future<void>.delayed(Duration(milliseconds: extra.round()));
          if (_tableCtrl.isClosed) return true;
        }
      }
    }
    _emitSim(total, total); // done → UI hides the bar
    return false;
  }

  /// Keeps a table within about 10% of the human's own hand count (see
  /// `_bgTableHands`): one that has pulled further ahead sits a round out.
  bool _tooFarAhead(int tableId) =>
      _humanHandsPlayed > 0 &&
      (_bgTableHands[tableId] ?? 0) >= (_humanHandsPlayed * 1.1).ceil();

  /// Whether the background field is, on average, more than a hand behind the
  /// player — which calls for another round straight away.
  bool get _fieldIsBehind {
    final human = _humanTableId;
    var tables = 0, hands = 0;
    for (final t in state.tables) {
      if (t.id == human || t.size < 2) continue;
      tables++;
      hands += _bgTableHands[t.id] ?? 0;
    }
    return tables > 0 && hands < tables * (_humanHandsPlayed - 1);
  }

  /// Workers can only rebuild a seat from its profile, so a field with any
  /// hand-supplied decider is played in-thread.
  bool _canPlayInParallel(List<TournamentTable> tables) =>
      _bgSimulator.workerCount > 0 &&
      tables.length >= parallelMinTables &&
      tables.every((t) => t.playerIds.every(_profileBySeat.containsKey));

  /// One round, spread across the workers in batches. A batch is built from the
  /// state as it stands, and each result is applied only if its table is still
  /// exactly as it was sent — the human's hand, a rebalance or a chip race can
  /// all move on while the workers are busy, and a stale result would create or
  /// destroy chips.
  Future<bool> _simulateInParallel(List<int> tableIds) async {
    final total = tableIds.length;
    final batchSize = _bgSimulator.workerCount * 16;
    for (var start = 0; start < total; start += batchSize) {
      await _waitWhilePaused();
      if (_tableCtrl.isClosed) return true;
      // The human just busted: the finishing loop takes the field from here.
      if (_resolvingHeadless) return false;

      final human = _humanTableId;
      final byId = {for (final t in state.tables) t.id: t};
      final field = TournamentController.fieldViewOf(state);
      final jobs = [
        for (final id in tableIds.skip(start).take(batchSize))
          if (id != human && (byId[id]?.size ?? 0) >= 2 && !_tooFarAhead(id))
            _jobFor(byId[id]!, field),
      ];
      if (jobs.isNotEmpty) {
        _stats.play.start();
        final results = await _bgSimulator.play(jobs);
        _stats.play.stop();
        if (_tableCtrl.isClosed) return true;
        // Workers died: nothing from this batch was applied.
        if (results == null) return false;
        _applyResults(results);
        if (_maybeFinish()) {
          _emitSim(total, total);
          _publishTournament();
          return true;
        }
      }
      _emitSim(min(start + batchSize, total), total);
    }
    _emitSim(total, total);
    return false;
  }

  TableJob _jobFor(TournamentTable table, FieldView field) {
    _handCounter++;
    final level = state.currentLevel;
    final seatIds = table.playerIds;
    return TableJob(
      tableId: table.id,
      seats: [for (final id in seatIds) _seatJob(id, seatIds)],
      button: _button[table.id] ?? 0,
      handNumber: _handCounter,
      tournamentSeed: seed,
      smallBlind: level.smallBlind,
      bigBlind: level.bigBlind,
      ante: level.ante,
      chipUnit: _chipUnitFor(level),
      gameType: _scheduleFor(table.id).current,
      field: field,
      tableCount: state.tables.length,
      icmAware: _icmAware,
      chronicle: _chronicling,
      levelIndex: state.levelIndex,
      averageStack: state.averageStack,
      notables: [
        for (final id in seatIds)
          if (_profileBySeat[id]?.generated == false) _profileBySeat[id]!.name,
      ],
    );
  }

  SeatJob _seatJob(String id, List<String> tablemates) {
    final reads = statsService?.readsFor(
      (seat) => _identityBySeat[seat],
      observerId: _identityBySeat[id],
    );
    return SeatJob(
      id: id,
      index: int.parse(id.substring(1)),
      name: _enginePlayers[id]!.name,
      stack: state.players[id]!.chips,
      profile: _profileBySeat[id]!,
      kind: _kindForSeat(id),
      reentryAvailable: TournamentController.reentryAvailableTo(state, id),
      mental: _mental.stateFor(id),
      reads: reads == null
          ? const {}
          : {
              for (final other in tablemates)
                if (other != id) other: ?reads.forSeat(other),
            },
    );
  }

  /// Applies what the workers played. With [bustsTogether] (hand-for-hand) the
  /// bustouts are added to it for the caller to record as one group.
  void _applyResults(
    List<TableResult> results, {
    Map<String, int>? bustsTogether,
  }) {
    _stats.apply.start();
    // Table order, not completion order, so bustouts place reproducibly.
    results.sort((a, b) => a.job.handNumber.compareTo(b.job.handNumber));
    final human = _humanTableId;
    final byId = {for (final t in state.tables) t.id: t};
    for (final r in results) {
      final job = r.job;
      final table = byId[job.tableId];
      if (table == null || table.id == human || !_unchanged(table, job)) {
        _stats.stale++;
        continue;
      }
      if (r.error != null) {
        // Never lose a table quietly: play it here, where a real fault throws.
        developer.log(
          'background worker failed at table ${table.id}: ${r.error}',
        );
        _stats.failed++;
        final busts = _playHand(table);
        if (bustsTogether != null) {
          bustsTogether.addAll(busts);
        } else {
          _recordBusts(busts, removeFromTables: false);
        }
        _bgTableHands[table.id] = (_bgTableHands[table.id] ?? 0) + 1;
        continue;
      }
      _updateNewToTableTracking(table);
      _scheduleFor(table.id).recordHandDealt(r.dealt);
      _button[table.id] = r.button;
      final busts = <String, int>{};
      for (final s in job.seats) {
        final chips = r.stacks[s.id]!;
        state.players[s.id]!.chips = chips;
        if (chips == 0 && state.players[s.id]!.isActive) busts[s.id] = s.stack;
      }
      r.mental.forEach(_mental.put);
      final digest = r.digest;
      if (digest != null) {
        chronicle.record(digest, avgStack: job.averageStack);
      }
      if (busts.isNotEmpty) table.playerIds.removeWhere(busts.containsKey);
      if (bustsTogether != null) {
        bustsTogether.addAll(busts);
      } else {
        _recordBusts(busts, removeFromTables: false);
      }
      _bgTableHands[table.id] = (_bgTableHands[table.id] ?? 0) + 1;
      _parallelHandsApplied++;
      _stats.applied++;
    }
    _reconcileChipDrift();
    _stats.apply.stop();
  }

  bool _unchanged(TournamentTable table, TableJob job) {
    if (table.playerIds.length != job.seats.length) return false;
    for (var i = 0; i < job.seats.length; i++) {
      final seat = job.seats[i];
      if (table.playerIds[i] != seat.id ||
          state.players[seat.id]!.chips != seat.stack) {
        return false;
      }
    }
    return true;
  }

  /// Polls until nothing is asking background simulation to pause (recap
  /// dialog, hand-for-hand, the user's manual pause button, or an away-pause
  /// — see [_checkAwayPause], re-evaluated independently by
  /// [_startRealtimeTicker] every few seconds, so it clears itself the
  /// moment the player acts even while this is stuck waiting).
  Future<void> _waitWhilePaused() async {
    if (!_bgSimulator.isPaused) return;
    final stats = _stats..paused.start();
    while (_bgSimulator.isPaused && !_tableCtrl.isClosed) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    stats.paused.stop();
  }

  /// Writes the round that [_stats] has been timing to [pacingLog].
  void _logRound(PacingMode mode) {
    final stats = _stats;
    pacingLog?.add(
      PacingRound(
        atMs: DateTime.now().millisecondsSinceEpoch,
        tournamentId: tournamentId,
        mode: mode,
        level: state.currentLevel.level,
        tables: state.tables.length,
        playersLeft: state.playersRemaining,
        workers: _bgSimulator.workerCount,
        totalMs: stats.total.elapsedMilliseconds,
        pausedMs: stats.paused.elapsedMilliseconds,
        playMs: stats.play.elapsedMilliseconds,
        applyMs: stats.apply.elapsedMilliseconds,
        applied: stats.applied,
        stale: stats.stale,
        failed: stats.failed,
        skipped: _roundsSkipped,
        humanHands: _humanHandsPlayed,
        backgroundHands: averageBackgroundHands,
      ),
    );
    _roundsSkipped = 0;
  }

  void _emitSim(int done, int total) {
    if (!_simCtrl.isClosed) _simCtrl.add(SimProgress(done: done, total: total));
  }

  /// The smallest chip denomination still needed at [level] — the granularity
  /// every bet at that level must respect.
  int _chipUnitFor(BlindLevel level) => chips.smallestChip(
    smallBlind: level.smallBlind,
    bigBlind: level.bigBlind,
    ante: level.ante,
  );

  /// Chips are meant to be a closed system — the total across every player
  /// must always equal entrants × starting stack. A narrow race in table
  /// rebalancing can occasionally lose (or, in principle, gain) a handful of
  /// chips despite the fixes so far; this is the safety net, not the fix —
  /// it silently nudges a few random off-table seats to bring the total back
  /// to where it belongs, in amounts far too small to be felt by anyone
  /// (never the human, and capped well below what one hand could swing).
  void _reconcileChipDrift() {
    // Chip races round odd chips per table, which legitimately moves the
    // field's total (see [colorUpDrift]); that is not drift to be corrected.
    final expected =
        state.entrants * state.structure.startingStack + colorUpDrift;
    var drift =
        expected - state.players.values.fold<int>(0, (a, p) => a + p.chips);
    if (drift == 0) return;

    // Nudge in whole chip-unit increments, never literal single chips —
    // every real wager is snapped to the level's smallest denomination, so
    // any stack not aligned to it is itself a bug (see whole_chips_test).
    // Nudging by 1 "fixed" a drift that couldn't be evenly unwound in whole
    // units by instead handing out chip denominations that don't exist at
    // the table, which is a worse bug: a player showing up with (say) 8302
    // chips when the smallest chip in play is 25 or 100.
    final unit = _chipUnitFor(state.currentLevel).clamp(1, 1 << 30);
    final candidates =
        state.players.values
            .where((p) => p.isActive && !p.isHuman && p.chips >= unit)
            .toList()
          ..shuffle(_driftRng ??= Random(seed ^ 0x9e3779b9));
    if (candidates.isEmpty) return;

    var i = 0;
    // Bounded iterations: this is cosmetic bookkeeping, never a loop that
    // should be able to hang on a stubborn remainder.
    while (drift.abs() >= unit && i < candidates.length * 4) {
      final p = candidates[i % candidates.length];
      if (drift > 0) {
        p.chips += unit;
        drift -= unit;
      } else if (p.chips >= unit) {
        p.chips -= unit;
        drift += unit;
      }
      i++;
    }
    // A residual smaller than one chip unit can't be corrected without
    // handing out a denomination that doesn't exist at this level — leaving
    // it alone keeps every stack chip-aligned, which matters more than the
    // sub-chip cosmetic total. See CLAUDE.md/whole_chips_test: alignment is
    // an invariant, not a rounding nicety.
  }

  /// The human is out (busted or railing): resolve the rest of the field with
  /// real hands — nobody is watching, but everyone else's actual finish still
  /// depends on how they really play it out, not a snapshot of chip counts at
  /// the instant the human happened to bust. This used to shortcut straight to
  /// [_settleByChips] whenever more than 72 players remained (a deep bust in a
  /// large field), which meant most tournaments never actually finished being
  /// played — the rest of the field's placings were just today's stack sizes
  /// re-sorted, with nobody's actual equity or skill in it.
  ///
  /// Runs the same [step] loop [runToCompletion] does. Publishes a fresh
  /// [TournamentSnapshot] (with [_resolvingHeadless] set) and yields to the
  /// event loop after *every* round — not batched — so the screen's banner
  /// updates with the true, live player count as the field shrinks and the UI
  /// never goes a visibly long stretch without repainting. Each round is a
  /// single heuristic-only hand per table (no search), so this is cheap
  /// enough to yield this often even for a several-thousand-table field.
  /// [_settleByChips] is kept only as a backstop against a pathological field
  /// that genuinely never terminates; the hand budget is generous enough that
  /// it should not actually fire for any real tournament.
  Future<void> _finishHeadless() async {
    _liveGame = null;
    // From here the rounds move the level clock. Left running, the real-time
    // ticker would overwrite it with wall-clock time.
    _realtimeTicker?.cancel();
    if (!_tableCtrl.isClosed) _tableCtrl.add(TableSnapshot.empty);
    _resolvingHeadless = true;
    _publishTournament(); // shows the banner immediately, before the loop
    // A background round may still be out with the workers; let it land first,
    // since only one can be in flight.
    while (_bgSimRunning) {
      await _bgSimFuture;
      if (_tourCtrl.isClosed) return;
    }
    const handBudget = 4000000;
    // Refresh the chip-leaders sort only on a round that actually busted
    // someone — a round where nobody at any table busted can't have changed
    // who's in the top 10, so re-sorting the whole remaining field for it
    // would be pure waste. This is tied to the thing the player actually
    // asked to see move (the leaderboard updating "as you remove players"),
    // not an arbitrary timer that could drift out of step with real busts.
    var playersBefore = state.playersRemaining;
    while (state.status != TournamentStatus.finished &&
        _handCounter < handBudget) {
      _stats = _RoundStats();
      final parallel = _canPlayInParallel(state.tables);
      var mode = parallel ? PacingMode.finishParallel : PacingMode.finishSerial;
      if (!parallel || !await _stepInParallel()) {
        if (parallel) mode = PacingMode.finishSerial;
        step();
      }
      if (_tourCtrl.isClosed) return;
      _logRound(mode);
      final bustsThisRound = playersBefore != state.playersRemaining;
      playersBefore = state.playersRemaining;
      _publishTournament(refreshChipLeaders: bustsThisRound);
      await Future<void>.delayed(Duration.zero);
      if (_tourCtrl.isClosed) return;
    }
    _resolvingHeadless = false;
    if (state.status != TournamentStatus.finished) {
      // `_settleByChips` calls `state.declareChampion()` directly rather than
      // going through `_maybeFinish()` (it isn't resolving a single hand's
      // bustouts, so there's no natural call site for that check) — which
      // means the one thing `_maybeFinish` also does, `_recordCareer()`, was
      // never getting called for a field settled this way.
      _settleByChips();
      _recordCareer();
    }
    _publishTournament();
  }

  /// Ends a still-running tournament immediately by ranking the remaining active
  /// players by chips: the shortest stacks take the worst open places and the
  /// chip leader is crowned champion. Only used as the budget backstop for a
  /// huge unobserved field (see [_finishHeadless]).
  void _settleByChips() {
    final active = state.activePlayers.toList()
      ..sort((a, b) => a.chips.compareTo(b.chips)); // worst (shortest) first
    if (active.length > 1) {
      state.recordBustouts([
        for (final p in active.take(active.length - 1)) p.id,
      ], removeFromTables: false);
    }
    state.declareChampion();
  }
}
