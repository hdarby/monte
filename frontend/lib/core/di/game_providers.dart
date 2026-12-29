import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:monte/core/domain/ai/bot_spec.dart';
import 'package:monte/core/domain/ai/decider_factory.dart';
import 'package:monte/features/eval_history/presentation/eval_history_provider.dart';
import 'package:monte/features/settings/domain/game_settings.dart';
import 'package:monte/features/settings/presentation/settings_controller.dart';
import 'package:monte/features/reads/data/player_stats_store.dart';
import 'package:monte/features/table/data/local_game_repository.dart';
import 'package:monte/features/table/domain/game_repository.dart';
import 'package:monte/features/tournament/data/tournament_save_store.dart';
import 'package:monte/features/tournament/domain/pacing_log.dart';

/// The persistent per-opponent reads model, or null (no accumulation) in tests
/// and headless runs. `main` overrides it with a file-backed, loaded service.
final opponentStatsServiceProvider = Provider<OpponentStatsService?>(
  (ref) => null,
);

/// Where tournaments are saved. Defaults to a no-op so tests and headless runs
/// need no disk; `main` overrides it with a file-backed store.
final tournamentSaveStoreProvider = Provider<TournamentSaveStore>(
  (ref) => const NoopTournamentSaveStore(),
);

/// Pacing diagnostics; `main` binds the file log, tests record nothing.
final pacingLogProvider = Provider<PacingLog?>((ref) => null);

/// The human player's chosen display name. `main` seeds it with the value
/// persisted from the last session; changing it (a different player) is the
/// trigger to wipe the accumulated reads. Defaults to a neutral placeholder.
class PlayerName extends Notifier<String> {
  @override
  String build() => 'Player';
  void set(String name) => state = name;
}

final playerNameProvider = NotifierProvider<PlayerName, String>(PlayerName.new);

/// Composition root for the game.
///
/// Binds [GameRepository] to a concrete implementation, built from the current
/// settings. Rebuilds (disposing the old repository) only when the player count
/// or all-bots mode changes — display-unit changes don't restart the game.
///
/// This is the single place that picks the implementation: to move to
/// client/server, swap [LocalGameRepository] for a `RemoteGameRepository` here
/// and nothing else in the app changes.
final gameRepositoryProvider = Provider<GameRepository>((ref) {
  // Select only the fields that define the game itself, so a display-unit
  // toggle (dollars vs BB) doesn't restart the game — but a stake change does.
  //
  // Deliberately NOT watching seatBots here. It used to be included (keyed by
  // content) so a lineup change would rebuild the table — from back when
  // Settings had its own Bot Lineup editor and "Apply" was the only way to
  // change it. That editor is gone; today `seatBots` is written by
  // `main.dart`'s `_persistSeatBots` purely so the *next* rebuild (a real one,
  // triggered by one of the fields below, or an app relaunch) starts with
  // whatever lineup was actually live — not so that saving it destroys the
  // live table. Watching it here meant every reseat-one-bot action
  // immediately rebuilt the whole table (fresh deal, every stack reset to
  // starting), undoing the very thing it just did.
  final (
    playerCount,
    allBots,
    botType,
    botPersonality,
    smallBlind,
    bigBlind,
    startingStack,
    playPace,
    variants,
    allowRabbitHunt,
    gameFormat,
  ) = ref.watch(
    settingsControllerProvider.select((s) {
      final v = s.value ?? const GameSettings();
      return (
        v.playerCount,
        v.allBots,
        v.botType,
        v.botPersonality,
        v.smallBlind,
        v.bigBlind,
        v.startingStack,
        v.playPace,
        v.variants,
        v.allowRabbitHunt,
        v.gameFormat,
      );
    }),
  );
  // Each bot seat plays its own configured spec (brain + style, or a named pro),
  // padded with a usable Personality default when shorter than the table. Read
  // (not watched) so the persisted lineup seeds this rebuild without itself
  // triggering one.
  final lineup =
      ref.read(settingsControllerProvider).value?.seatBots ?? const [];
  final botCount = allBots ? playerCount : playerCount - 1;
  final seatBots = [
    for (var i = 0; i < botCount; i++)
      i < lineup.length ? lineup[i] : const BotSpec(brain: BotType.personality),
  ];
  final repo = LocalGameRepository(
    statsService: ref.watch(opponentStatsServiceProvider),
    config: TableConfig(
      humanName: ref.watch(playerNameProvider),
      playerCount: playerCount,
      allBots: allBots,
      botType: botType,
      personality: botPersonality.profile,
      defaultStyle: botPersonality,
      seatBots: seatBots,
      smallBlind: smallBlind,
      bigBlind: bigBlind,
      startingStack: startingStack,
      variants: variants,
      allowRabbitHunt: allowRabbitHunt,
      gameFormat: gameFormat,
      // All-bots evaluation keeps its own fast cadence; interactive play uses
      // the player's chosen pace (slower = deeper MCTS search, not idling).
      botThinkTime: allBots
          ? const Duration(milliseconds: 250)
          : playPace.budget,
      // Log each interactive hand to the run console (prefixed for grepping) so
      // played hands can be read back for diagnosis.
      onHandRecorded: (hand) {
        for (final line in hand.toReadable().trimRight().split('\n')) {
          // ignore: avoid_print
          print('HHLOG $line');
        }
      },
      // Every finished hand (live + simulated) is appended to the permanent
      // full-information tuning history. This record is never read by a bot.
      onEvalHandRecorded: ref.read(evalHistoryStoreProvider).record,
      // Swap in any tuned preflop baselines from the offline auto-tuner. Watched
      // so a tune rebuilds the table with the new personality parameters.
      overrideProfile: ref.watch(profileOverridesProvider).apply,
    ),
  );
  ref.onDispose(repo.dispose);
  return repo;
});
