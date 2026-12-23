part of 'local_game_repository.dart';

/// Snapshot building/publishing, split out of [LocalGameRepository] because
/// it's the one seam that only ever *reads* game/seat state to project a
/// [TableSnapshot] — it never mutates anything.
extension LocalGameRepositorySnapshot on LocalGameRepository {
  void _publish() {
    _snapshot = _buildSnapshot();
    if (!_controller.isClosed) _controller.add(_snapshot);
  }

  TableSnapshot _buildSnapshot() => projectTableSnapshot(
    _game!,
    // In all-bots mode there's no human to protect, so reveal everyone.
    revealAll: config.allBots,
    behaviorLabels: {
      for (final e in _specByPlayer.entries) e.key: e.value.label,
    },
    // Colour each seat pro vs recreational, matching the tournament table.
    seatProfiles: {
      for (final e in _specByPlayer.entries)
        if (e.value.profile != null) e.key: e.value.profile!,
    },
    // Flag busted seats only in human-vs-bots play (all-bots tops up).
    flagBusted: !config.allBots,
    turnDeadline: _turnDeadline,
    timeBankRemaining: _clock.bankRemaining,
    turnDuration: _clock.baseDuration,
    turnClockPaused: _turnClockPaused,
    isBombPotHand: _isBombPotHand,
    canDeclareStraddle:
        config.variants.straddle.enabled &&
        !config.allBots &&
        _game!.prospectiveStraddleSeatId ==
            _game!.players.where((p) => p.isHuman).firstOrNull?.id,
    straddleDeclaredNextHand: _humanWantsStraddleNextHand,
    canForceBombPot: config.variants.bombPot.enabled,
    standUpSummary: standUpSummaryText,
    // No badges once the bet is settled (at most one on-hook) — that lone
    // remaining identity is the decided loser, not still "in suspense", so
    // leaving their badge up read as the game endlessly continuing with
    // only them marked instead of actually being over.
    standUpSeatIds: {
      if (_standUp != null && !_standUp!.isResolved)
        for (final p in _game!.players)
          if (_standUp!.onHook.contains(_identityOf(p.id))) p.id,
    },
    canRabbitHunt:
        config.allowRabbitHunt && !config.allBots && !_game!.isHandOver,
    rabbitHuntConsented: _rabbitHuntConsent,
    rabbitHuntBoard: _rabbitHuntBoard,
  );
}
