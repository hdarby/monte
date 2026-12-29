import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:monte/core/di/game_providers.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/ai/player_read.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/features/table/domain/table_snapshot.dart';
import 'package:monte/features/tournament/data/tournament_controller.dart';
import 'package:monte/features/tournament/domain/tournament_snapshot.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';
import 'package:monte/features/eval_history/presentation/eval_history_provider.dart';

/// The immutable state a tournament view renders: the human's live table, the
/// tournament-wide snapshot, and background-simulation progress (null when no
/// sim is running).
class TournamentUiState {
  const TournamentUiState({
    this.table,
    this.tour,
    this.sim,
    this.simPaused = false,
    this.standings = const [],
    this.favorites = const [],
  });

  final TableSnapshot? table;
  final TournamentSnapshot? tour;
  final SimProgress? sim;
  final bool simPaused;

  /// A window of standings around the human, recomputed only when [tour]
  /// itself changes (already throttled to every 10 hands + important events)
  /// — not on every rebuild the table/sim streams also trigger. Recomputing a
  /// thousands-deep sort on every action/sim tick was the actual cost behind
  /// the standings panel's stutter.
  final List<StandingRow> standings;

  /// Standings for just the player's favorites who are in this field, best
  /// place first. Recomputed with [standings]; empty when none are entered.
  final List<StandingRow> favorites;

  /// True once both streams have produced a value and the table can be drawn.
  bool get isReady => table != null && tour != null;

  TournamentUiState copyWith({
    TableSnapshot? table,
    TournamentSnapshot? tour,
    SimProgress? sim,
    bool clearSim = false,
    bool? simPaused,
    List<StandingRow>? standings,
    List<StandingRow>? favorites,
  }) => TournamentUiState(
    table: table ?? this.table,
    tour: tour ?? this.tour,
    sim: clearSim ? null : (sim ?? this.sim),
    simPaused: simPaused ?? this.simPaused,
    standings: standings ?? this.standings,
    favorites: favorites ?? this.favorites,
  );
}

/// The configuration that defines one tournament run.
class TournamentArgs {
  const TournamentArgs({
    required this.structure,
    required this.field,
    required this.buyIn,
    required this.tableSize,
    required this.humanName,
    this.favoriteIds = const {},
  });

  final TournamentStructure structure;

  /// One profile per non-human seat. The human takes the remaining seat.
  final List<PlayerProfile> field;
  final int buyIn;
  final int tableSize;
  final String humanName;

  /// Profile ids of the personalities the player has starred.
  final Set<String> favoriteIds;

  /// Entrants including the human.
  int get entrants => field.length + 1;

  /// Seat names, human first — the order [TournamentController] expects.
  List<String> get names => [humanName, ...field.map((p) => p.name)];
}

/// Owns the [TournamentController] lifecycle and projects its three streams into
/// a single immutable [TournamentUiState].
///
/// This is the seam that keeps the View out of the data layer: widgets never
/// touch the controller directly, they watch this. Swapping the local controller
/// for a remote/WebSocket one is a change here and nowhere else.
class TournamentViewModel extends Notifier<TournamentUiState> {
  TournamentViewModel(this.args, {this.createController});

  final TournamentArgs args;

  /// Injection seam for tests: supply a fake or seeded controller instead of
  /// the live one.
  final TournamentController Function()? createController;

  late final TournamentController _controller;

  /// The live controller, for the few things the View genuinely needs it for —
  /// capturing a save is a snapshot of the whole tournament, not a projection.
  TournamentController get controller => _controller;
  final List<StreamSubscription<void>> _subs = [];

  @override
  TournamentUiState build() {
    final isFresh = createController == null;
    _controller = createController?.call() ?? _defaultController();
    // A restored tournament never shows the shuffle-up-and-deal banner, so
    // only a fresh one holds the shot clock until [confirmReady] releases it.
    _controller.favoriteIds = args.favoriteIds;
    _controller.pacingLog = ref.read(pacingLogProvider);
    if (isFresh) _controller.holdTurnClock();

    _subs.addAll([
      _controller.tableStream.listen((s) => state = state.copyWith(table: s)),
      _controller.tournamentStream.listen(
        (s) => state = state.copyWith(
          tour: s,
          standings: _controller.standings(),
          favorites: _controller.favoriteStandings(args.favoriteIds),
          // Reflects every pause reason (manual, recap, hand-for-hand, away),
          // not just the manual toggle `toggleSimulationPause` itself flips —
          // otherwise a recap/away pause would leave `simPaused` reporting
          // "running" while the clock is actually frozen underneath it.
          simPaused: _controller.isPaused,
        ),
      ),
      _controller.simProgressStream.listen(
        (s) => state = s.isRunning
            ? state.copyWith(sim: s)
            : state.copyWith(clearSim: true),
      ),
    ]);

    ref.onDispose(() {
      for (final sub in _subs) {
        sub.cancel();
      }
      _controller.dispose();
    });

    _controller.startLive();
    return const TournamentUiState();
  }

  TournamentController _defaultController() => TournamentController.create(
    structure: args.structure,
    entrants: args.entrants,
    buyIn: args.buyIn,
    tableSize: args.tableSize,
    seed: DateTime.now().millisecondsSinceEpoch % 1000000,
    humanSeat: true,
    names: args.names,
    botProfiles: args.field,
    statsService: ref.read(opponentStatsServiceProvider),
    // Tournament hands are the ones the player actually cares about, so they
    // are the ones a post-session review needs; until this was wired they were
    // the only hands that produced no record at all.
    onEvalHandRecorded: ref.read(evalHistoryStoreProvider).record,
    resultStore: ref.read(tournamentResultStoreProvider),
    saveStore: ref.read(tournamentSaveStoreProvider),
    yieldToFrame: () => SchedulerBinding.instance.endOfFrame,
  );

  /// A window of standings around the human, built on demand — see
  /// [TournamentController.standings].
  List<StandingRow> standings() => _controller.standings();

  /// The two-way read on a seat for the table HUD, or null when untracked.
  SeatRead? readForSeat(String seatId) => _controller.readForSeat(seatId);

  /// Submits the human's action for the hand in progress.
  Future<void> submitLiveAction(GameAction action) =>
      _controller.submitLiveAction(action);

  /// The player dismissed the shuffle-up-and-deal banner — releases the shot
  /// clock hold (see `TournamentViewModel.build`/`holdTurnClock`) so it can
  /// start timing the already-dealt first hand now that it's actually on
  /// screen.
  void confirmReady() => _controller.releaseTurnClock();

  // ---- Pause reasons ------------------------------------------------------
  //
  // `state.simPaused` is normally kept current by the `tournamentStream`
  // listener above, but that stream only emits when something happens in the
  // tournament — and pausing is exactly the thing that stops those events.
  // Calling `_controller.pauseForRecap()` (etc.) directly left `simPaused`
  // showing stale "still running" state for as long as the pausing dialog
  // was on screen, since nothing was left to publish a fresh snapshot that
  // would have picked up the new value. These wrappers update `state`
  // synchronously in the same call, instead of waiting on a snapshot that
  // pausing itself prevents from ever arriving.

  void pauseForRecap() {
    _controller.pauseForRecap();
    state = state.copyWith(simPaused: _controller.isPaused);
  }

  void resumeAfterRecap() {
    _controller.resumeAfterRecap();
    state = state.copyWith(simPaused: _controller.isPaused);
  }

  void pauseForDialog() {
    _controller.pauseForDialog();
    state = state.copyWith(simPaused: _controller.isPaused);
  }

  void resumeAfterDialog() {
    _controller.resumeAfterDialog();
    state = state.copyWith(simPaused: _controller.isPaused);
  }

  /// Toggle pause/resume on background table simulation.
  void toggleSimulationPause() {
    final currentPaused = state.simPaused;
    if (currentPaused) {
      _controller.resumeSimulation();
    } else {
      _controller.pauseSimulation();
    }
    state = state.copyWith(simPaused: !currentPaused);
  }
}

/// Builds a provider scoped to a single tournament run. The screen creates one
/// in `initState` and holds it for its lifetime, so the controller is torn down
/// with the screen.
NotifierProvider<TournamentViewModel, TournamentUiState>
tournamentViewModelProvider(
  TournamentArgs args, {
  TournamentController Function()? createController,
}) => NotifierProvider<TournamentViewModel, TournamentUiState>(
  () => TournamentViewModel(args, createController: createController),
  isAutoDispose: true,
);
