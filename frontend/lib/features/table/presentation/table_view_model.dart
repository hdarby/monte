import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:monte/core/di/game_providers.dart';
import 'package:monte/core/domain/ai/bot_spec.dart';
import 'package:monte/core/domain/ai/personality.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/game_type.dart';
import 'package:monte/features/table/domain/game_repository.dart';
import 'package:monte/features/table/domain/table_snapshot.dart';

/// Presentation ViewModel for the table: mirrors the repository's snapshot
/// stream into [state] and exposes the player's intents. The View talks only
/// to this, never to the repository directly.
class TableViewModel extends Notifier<TableSnapshot> {
  GameRepository get _repo => ref.read(gameRepositoryProvider);

  @override
  TableSnapshot build() {
    StreamSubscription<TableSnapshot>? sub;

    void bind(GameRepository repo) {
      sub?.cancel();
      sub = repo.watch().listen((snapshot) => state = snapshot);
      Future.microtask(repo.newGame);
    }

    // React to a repository swap (player count / bot settings change) WITHOUT
    // rebuilding this notifier synchronously: ref.listen + a deferred state
    // write keeps the change out of the widget build/flush window, which avoids
    // a "setState during build" on the startup settings-load race.
    ref.listen(gameRepositoryProvider, (_, next) {
      Future.microtask(() {
        state = next.snapshot;
        bind(next);
      });
    });
    ref.onDispose(() => sub?.cancel());

    bind(_repo);
    return _repo.snapshot;
  }

  bool get isAllBots => _repo.isAllBots;
  List<BotSpec> get currentSeatBots => _repo.currentSeatBots;

  Future<void> submitAction(GameAction action) => _repo.submitAction(action);
  Future<void> newGame() => _repo.newGame();

  /// Freezes/resumes the human's shot clock while a modal dialog is open.
  void pauseTurnClock() => _repo.pauseTurnClock();
  void resumeTurnClock() => _repo.resumeTurnClock();

  /// Declares/withdraws the human's wish to straddle next hand, and forces
  /// the next hand to be a bomb pot — see [GameRepository] for both.
  void declareStraddleNextHand(bool wantsStraddle) =>
      _repo.declareStraddleNextHand(wantsStraddle);
  void forceBombPotNextHand() => _repo.forceBombPotNextHand();
  void setRabbitHuntConsent(bool value) => _repo.setRabbitHuntConsent(value);

  /// Starts a fresh game, assigning each bot seat the behavior model (brain +
  /// style) at the matching index of [bots] (seat order, human excluded).
  Future<void> newGameWithBots(List<BotSpec> bots, {GameFormat? gameFormat}) =>
      _repo.newGameWithBots(bots, gameFormat: gameFormat);

  Future<void> startNextHand() => _repo.startNextHand();

  /// Refills a busted seat's bankroll, keeping the same player.
  void reloadPlayer(String id) => _repo.reloadPlayer(id);

  /// Replaces a busted bot with a fresh opponent of [archetype].
  void replacePlayer(String id, PersonalityArchetype archetype) =>
      _repo.replacePlayer(id, archetype);

  /// Reseats a bot with a specific named [profile] (pro or home-game).
  void replacePlayerWithProfile(String id, PlayerProfile profile) =>
      _repo.replacePlayerWithProfile(id, profile);
}

final tableViewModelProvider = NotifierProvider<TableViewModel, TableSnapshot>(
  TableViewModel.new,
);
