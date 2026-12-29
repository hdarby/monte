import 'dart:async';
import 'dart:developer' as developer;
import 'dart:math';

import 'package:monte/core/util/format.dart';
import 'package:monte/features/tournament/data/background_table_simulator.dart';
import 'package:monte/features/tournament/data/seat_brain.dart';
import 'package:monte/features/tournament/data/table_worker.dart';
import 'package:monte/core/domain/ai/decider_factory.dart';
import 'package:monte/core/domain/ai/icm_adjusted_decider.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/ai/player_read.dart';
import 'package:monte/core/domain/ai/player_stats.dart';
import 'package:monte/core/domain/ai/profile_decider.dart';
import 'package:monte/core/domain/ai/trigger_observer.dart';
import 'package:monte/core/domain/decision_clock.dart';
import 'package:monte/core/domain/hand_history.dart';
import 'package:monte/features/coach/domain/hand_coach.dart';
import 'package:monte/features/eval_history/domain/eval_hand.dart';
import 'package:monte/features/tournament/data/tournament_result_store.dart';
import 'package:monte/features/tournament/data/tournament_save_store.dart';
import 'package:monte/features/tournament/domain/tournament_result.dart';
import 'package:monte/features/reads/data/player_stats_store.dart';
import 'package:monte/core/domain/ai/tournament_context.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/decision_policy.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'dart:math' as math;

import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/game_format_schedule.dart';
import 'package:monte/core/domain/engine/player.dart';
import 'package:monte/features/tournament/data/chronicle_recorder.dart';
import 'package:monte/features/tournament/domain/tournament_chronicle.dart';
import 'package:monte/features/table/data/table_snapshot_projection.dart';
import 'package:monte/features/table/domain/table_snapshot.dart';
import 'package:monte/features/tournament/domain/chip_set.dart';
import 'package:monte/features/tournament/domain/icm.dart';
import 'package:monte/features/tournament/domain/pacing_log.dart';
import 'package:monte/features/tournament/domain/payout_structure.dart';
import 'package:monte/features/tournament/domain/seat_manager.dart';
import 'package:monte/features/tournament/domain/pre_tournament.dart';
import 'package:monte/features/tournament/domain/tournament_snapshot.dart';
import 'package:monte/core/domain/ai/home_game_profiles.dart';
import 'package:monte/core/domain/ai/mental_state.dart';
import 'package:monte/core/domain/ai/player_profiles.dart';
import 'package:monte/features/tournament/domain/field_builder.dart';
import 'package:monte/features/tournament/domain/tournament_save.dart';
import 'package:monte/features/tournament/domain/tournament_state.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';

part 'tournament_controller_live.dart';
part 'tournament_controller_background.dart';
part 'tournament_controller_standings.dart';

/// Drives a full multi-table tournament on top of the single-table [PokerGame]
/// engine. It owns one engine [Player] per entrant (the chip source of truth
/// during a hand), builds a fresh [PokerGame] per table per hand from the current
/// roster + blind level (so rising blinds/antes and seat moves never touch a hand
/// in progress or `clone()`), records bustouts into the [TournamentState], and
/// rebalances tables between hands — running hand-for-hand on the money bubble.
///
/// This layer is headless and deterministic (seeded): the live/human table facade
/// and the UI come later (M5/M6). Everything here is framework-free.
///
/// The implementation is split by concern across `part` files, but all as
/// **extensions** on this one class rather than a literal multi-file class
/// body — Dart has no way to split a single class declaration's braces across
/// files. `part`/`part of` still buys the thing that mattered here (this class
/// carries a lot of tightly-coupled private state — see CLAUDE.md's live/
/// background notes — and a real mixin-per-concern split would have forced
/// exposing most of it as protected-ish getters/setters, which is worse than
/// one file): every part below shares this file's *library* scope, so an
/// extension in `tournament_controller_live.dart` can call a private method or
/// field declared in `tournament_controller_background.dart` exactly as if
/// they were still in one file. All instance *fields* stay here (extensions
/// can't declare them); [_TournamentControllerLive] (human hand flow + bot
/// loop), [_TournamentControllerBackground] (background table simulation,
/// chip-drift reconciliation, the level clock) and
/// [_TournamentControllerStandings] (reads/HUD, standings, publishing
/// snapshots) hold the methods.
class TournamentController {
  TournamentController._({
    required this.state,
    required this.seatManager,
    required this.tableSize,
    required this.seed,
    required this.humanId,
    required Map<String, DecisionPolicy> deciders,
    required Map<String, Player> enginePlayers,
    this.statsService,
    this.onEvalHandRecorded,
    this.resultStore,
    this.saveStore,
    this.buyIn = 0,
    this._identityBySeat = const {},
    this._profileBySeat = const {},
    this._yieldToFrame,
    this._icmAware = true,
    FieldBuilder? fieldBuilder,
    Set<String>? usedNames,
    TriggerLog? triggerLog,
    MentalTable? mental,
    String? tournamentId,
  }) : _deciders = Map.of(deciders),
       _fieldBuilder = fieldBuilder ?? FieldBuilder(humanName: ''),
       _usedNames = usedNames ?? {},
       _mental = mental ?? MentalTable(),
       _enginePlayers = Map.of(enginePlayers),
       _triggerLog = triggerLog ?? TriggerLog(),
       tournamentId =
           tournamentId ??
           'E${seed}_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}' {
    // Seed the "which table is each player already at" map from the initial
    // seating (fresh draw or restored save) before any hand plays. Without
    // this, `_updateNewToTableTracking`'s first call ever sees every seat as
    // having no prior table on record, which reads identically to a genuine
    // arrival — so the very first hand of a fresh tournament, or the first
    // hand after restoring a save, lit up every seat as "new to the table"
    // even though nobody actually moved.
    for (final t in state.tables) {
      for (final seatId in t.playerIds) {
        _playerTableMap[seatId] = t.id;
      }
    }
  }

  final TournamentState state;
  final SeatManager seatManager;
  final int tableSize;
  final int seed;

  /// The human entrant's id, or null for an all-bots (headless) tournament.
  final String? humanId;

  /// Persistent per-opponent reads (present only in interactive play). Fed the
  /// human's-table hands and consulted by the exploitative pros.
  final OpponentStatsService? statsService;

  /// Full-information tuning/coaching record for the human's table.
  ///
  /// The single-table repository has always written these; the tournament path
  /// never did, so the hands the player actually cares about produced no record
  /// at all and no review was possible for them.
  final void Function(EvalHand hand)? onEvalHandRecorded;

  /// Career record: one row per finished event. The hand log cannot answer a
  /// career question — it knows nothing about buy-ins, places or prizes.
  final TournamentResultStore? resultStore;

  /// Where saved tournaments live — used only at completion, to purge any
  /// lingering save of *this* tournament (see [tournamentId]) so it can't be
  /// reloaded and replayed for a second shot at the same prize/career credit.
  final TournamentSaveStore? saveStore;

  /// Identifies this tournament — stable across every save/restore of the
  /// same sitting (a restored controller is given the save's own id rather
  /// than generating a new one), unlike [_sessionId] which is meant to be
  /// unique per *controller instance*. This is what [_recordCareer] and
  /// [restore] use to refuse crediting or replaying the same event twice.
  final String tournamentId;

  /// What each seat paid to enter, for ROI.
  final int buyIn;

  /// Identifies this sitting, so a review can separate one tournament from the
  /// next.
  final String _sessionId =
      'T${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';

  /// Seat id (`e0`, `e3`, …) → the stable identity its stats accumulate under:
  /// `'human'` for the human, else the personality's `profile.id`.
  final Map<String, String> _identityBySeat;
  String? _identityOf(String seatId) => _identityBySeat[seatId];

  /// Seat id → its personality, for computing how that opponent (through their
  /// own style bias) reads the human.
  final Map<String, PlayerProfile> _profileBySeat;

  /// Seat id → the personality seated there, for saving and restoring a field.
  Map<String, PlayerProfile> get profileBySeat =>
      Map.unmodifiable(_profileBySeat);

  /// Whether every decider is wrapped for ICM/ladder awareness — stored so a
  /// mid-tournament re-entry can rebuild a decider identically to how
  /// [TournamentController.create] built it originally.
  final bool _icmAware;

  /// Draws fresh generated-filler profiles for a re-entering anonymous seat
  /// (see `_maybeReenterBot`) — the same pools/weighting the initial field
  /// was built from, just reused one profile at a time instead of in bulk.
  final FieldBuilder _fieldBuilder;

  /// Profile ids of the personalities the player has starred. Set by the view
  /// model after construction (a restored tournament gets them the same way),
  /// and read when a level recap is built so it can report on them.
  Set<String> favoriteIds = const {};

  /// Every name in play this tournament (initial field + every replacement
  /// so far), so a fresh generated re-entrant never collides with a name
  /// already seated or already retired.
  final Set<String> _usedNames;

  /// Seeded once and reused for every re-entry roll — deterministic given
  /// [seed], same as every other per-tournament RNG here.
  Random? _reentryRng;

  /// Re-entries (bot or human) since the last level recap — drained into
  /// the recap's intro and reset once read, the same pattern
  /// [ChronicleRecorder.beginLevel] uses for other per-level counters.
  int _reentriesThisLevel = 0;

  /// Every seat's stack at the end of each level so far, recorded by
  /// [_recordStackHistory] — the data behind the per-seat "stack over time"
  /// chart. Index-aligned with [_historyLevels]/[_averageStackHistory].
  final Map<String, List<int>> _stackHistory = {};

  /// The field's average stack at the same points [_stackHistory] records.
  final List<int> _averageStackHistory = [];

  /// The level number each index of [_stackHistory]/[_averageStackHistory]
  /// corresponds to.
  final List<int> _historyLevels = [];

  /// The human's own hand count, for the stack-history recording cadence
  /// (every 10) — see `_endHumanHand`.
  int _humanHandsPlayed = 0;

  /// Hands played so far at each background table, keyed by table id —
  /// compared against [_humanHandsPlayed] in `_simulateBackgroundTables` to
  /// keep every background table within about 10% of the player's own pace,
  /// rather than just running flat-out. The human's own table isn't in this
  /// map; its count is [_humanHandsPlayed]. Pruned in `_noteTableBreak` when a
  /// table empties out, or its frozen count would linger here forever and
  /// drag down any average taken over it.
  final Map<int, int> _bgTableHands = {};

  /// Snapshots of [_humanHandsPlayed]/[_bgTableHands] taken at the start of
  /// the current level, so `_buildRecap` can report *this level's* pacing
  /// (the delta) rather than the lifetime-cumulative totals — a cumulative
  /// total only ever grows and says nothing about whether pacing is healthy
  /// right now. See `LevelRecap.debugAvgHandsPerTable`.
  int _humanHandsAtLevelStart = 0;
  Map<int, int> _bgTableHandsAtLevelStart = {};

  /// [seatId]'s recorded stack at the end of every level so far, oldest
  /// first. Empty before the first level completes.
  List<int> stackHistoryFor(String seatId) =>
      List.unmodifiable(_stackHistory[seatId] ?? const []);

  /// The field's average stack at the same points [stackHistoryFor] records.
  List<int> get averageStackHistory => List.unmodifiable(_averageStackHistory);

  /// The level number behind each point in [stackHistoryFor]/
  /// [averageStackHistory].
  List<int> get stackHistoryLevels => List.unmodifiable(_historyLevels);

  /// Captures the tournament so it can be resumed later.
  ///
  /// Taken at a hand boundary: the hand in flight is not part of the save (see
  /// [TournamentSave]), so a reload deals fresh from these chip counts.
  TournamentSave saveAs(String name, {DateTime? at, String? structureName}) =>
      TournamentSave.from(
        name: name,
        savedAt: at ?? DateTime.now(),
        state: state,
        seed: seed,
        tableSize: tableSize,
        humanId: humanId,
        humanName: humanId == null
            ? 'You'
            : (state.players[humanId!]?.name ?? 'You'),
        structureName: structureName ?? _presetNameFor(state.structure),
        profileIds: {for (final e in _profileBySeat.entries) e.key: e.value.id},
        generatedSeatIds: {
          for (final e in _profileBySeat.entries)
            if (e.value.generated) e.key,
        },
        tournamentId: tournamentId,
      );

  /// Which preset a structure came from, by matching its name.
  static String _presetNameFor(TournamentStructure s) {
    for (final key in const ['turbo', 'standard', 'deep', 'circuit', 'wsop']) {
      if (TournamentStructure.presetByName(key)?.name == s.name) return key;
    }
    return 'standard';
  }

  final Map<String, DecisionPolicy> _deciders;

  /// The policy driving [seatId], for a replay that needs the same opponents.
  DecisionPolicy? deciderFor(String seatId) => _deciders[seatId];

  /// Signature moves fired during the hand in progress. Drained into each
  /// recorded hand so the recap can name the move a player made, then cleared.
  /// Session-scoped and in-memory: it describes one hand, never persisted.
  ///
  /// Created in [create] rather than here because the deciders that write into
  /// it are built before the controller exists.
  final TriggerLog _triggerLog;

  /// Per-tournament tilt, fed every finished hand.
  final MentalTable _mental;
  final Map<String, Player> _enginePlayers;

  /// Metagame chronicle powering the post-level recap. Only fed during
  /// interactive play (there's a human watching) — headless sims skip it so a
  /// huge field stays fast.
  final TournamentChronicle chronicle = TournamentChronicle();
  bool get _chronicling => humanId != null;

  /// Turns finished engine hands into the chronicle's factual records.
  late final ChronicleRecorder _recorder = ChronicleRecorder(
    chronicle: chronicle,
    enabled: _chronicling,
    kindForSeat: _kindForSeat,
    profileForSeat: (id) => _profileBySeat[id],
  );

  /// The recap for the level that just ended, surfaced once on the next
  /// tournament snapshot (mirrors [lastColorUp]).
  LevelRecap? lastRecap;

  StandingKind _kindForSeat(String id) {
    if (state.players[id]?.isHuman ?? false) return StandingKind.human;
    final prof = _profileBySeat[id];
    return (prof != null && isAmateurProfile(prof))
        ? StandingKind.amateur
        : StandingKind.pro;
  }

  /// Snapshots the current active field into the chronicle as a level's start.
  /// Per-table button seat (survives roster changes via modulo).
  final Map<int, int> _button = {};
  int _handCounter = 0;

  /// Per-table [GameFormatSchedule] — a table's own orbit position depends on
  /// its own active-player count, which can differ table to table as the
  /// field shrinks, so this can't be a single tournament-wide scheduler (see
  /// [_scheduleFor]). Populated lazily rather than seeded for every table up
  /// front, since tables can appear mid-run (a rebalance can split a table
  /// in two, each getting a fresh id).
  final Map<int, GameFormatSchedule> _formatSchedules = {};

  /// [table]'s format scheduler, created on first use. A no-arg
  /// `GameFormatSchedule` always starts a Mixed table on Hold'em — fine for a
  /// brand-new table, and an accepted simplification on resume from a save
  /// (see `TournamentSave.gameFormat`'s doc): the tournament-wide format
  /// choice is persisted, but which hand of the current orbit a table was on
  /// is not, so a resumed Mixed tournament restarts each table's orbit count
  /// rather than picking up mid-orbit.
  GameFormatSchedule _scheduleFor(int tableId) => _formatSchedules.putIfAbsent(
    tableId,
    () => GameFormatSchedule(state.structure.gameFormat),
  );

  // ---- Live play (M5) -------------------------------------------------------
  final _tableCtrl = StreamController<TableSnapshot>.broadcast();
  final _tourCtrl = StreamController<TournamentSnapshot>.broadcast();
  final _simCtrl = StreamController<SimProgress>.broadcast();
  PokerGame? _liveGame;
  bool _awaitingHuman = false;

  /// The shot clock for this sitting — a distinct, per-decision mechanism
  /// from [_awayTimeout]/[_checkAwayPause] below, which is a whole-field-
  /// pausing, per-*hand*-scoped concern keyed off [_humanHandStartedAt]. This
  /// one times a single decision and auto-acts on it; it never pauses the
  /// background field.
  final DecisionClock _clock = DecisionClock();
  DateTime? _turnDeadline;
  Timer? _turnTimer;

  /// Whether the time-bank refill for reaching the money/final table has
  /// already fired — each is a one-time reset on the transition, not
  /// something that re-fires on every subsequent bust. Seeded from the
  /// current state rather than `false` so a restored save that's already
  /// past either milestone doesn't hand out a free refill it already had.
  late bool _reachedMoney = state.inMoney;
  late bool _reachedFinalTable =
      state.tables.length <= 1 && state.playersRemaining > 1;

  /// True while the shuffle-up-and-deal banner is still on screen for a
  /// fresh tournament's first hand — the shot clock must not be running
  /// (or timing out) underneath a screen the player hasn't dismissed yet.
  /// Never set for a restored tournament, which never shows that banner.
  bool _turnClockHeld = false;

  /// True while [_finishHeadless] is grinding out the rest of the field after
  /// the human busted — surfaced on [TournamentSnapshot.resolvingRestOfField]
  /// so the screen can show a dedicated banner instead of a frozen table.
  bool _resolvingHeadless = false;
  Duration _botDelay = const Duration(milliseconds: 300);

  /// How long the player sees the showdown before the next hand deals in.
  /// Separate from [_botDelay] (which paces individual bot actions within a
  /// hand) and independently configurable so tests can zero it out the same
  /// way they already zero out [_botDelay] for speed.
  Duration _nextHandDelay = const Duration(seconds: 2);

  /// How many background tables to simulate between event-loop yields when no
  /// [_yieldToFrame] is supplied (headless/batch simulation) — small enough
  /// that the UI stays responsive and repaints the progress bar even with
  /// hundreds of tables, large enough to avoid excessive yield overhead.
  ///
  /// When [_yieldToFrame] *is* supplied (live play), this is bypassed
  /// entirely and every table yields — see [_simulateBackgroundTables].
  static const int _simYieldEvery = 8;

  /// A real "wait for a frame to actually render" yield, supplied by the
  /// presentation layer (`SchedulerBinding.instance.endOfFrame`) for live
  /// play. Null in headless/batch contexts (`runToCompletion`, tests,
  /// `tool/bench_*.dart`), which fall back to `Future.delayed(Duration.zero)`
  /// — a *microtask* yield, not a frame yield, and the wrong tool for keeping
  /// a real UI responsive: it only queues a continuation, it doesn't wait for
  /// anything to paint. Kept as a plain closure (not a direct
  /// `flutter/scheduler.dart` import) so this data-layer controller stays
  /// framework-free and usable from a pure-Dart script.
  final Future<void> Function()? _yieldToFrame;

  /// The human's live table state (seats/board/action).
  Stream<TableSnapshot> get tableStream => _tableCtrl.stream;

  /// The tournament-wide state (level/clock/players-left/payouts/results).
  Stream<TournamentSnapshot> get tournamentStream => _tourCtrl.stream;

  /// Progress of the between-hands background-table simulation, so the UI can
  /// show "simulating table N of M" instead of a bare spinner.
  Stream<SimProgress> get simProgressStream => _simCtrl.stream;
  int get handsPlayed => _handCounter;

  /// Called after each round of hands — a hook for progress logging / snapshots.
  void Function()? onRound;

  // ---- Live play (M5): state used by _TournamentControllerLive --------------

  /// Real time the current level began (live play only) — lets the minutes
  /// clock read actual elapsed time rather than a nominal per-hand estimate,
  /// and lets the real-time timer (see [_startRealtimeTicker]) advance the
  /// level even if the human never acts (a real tournament's clock doesn't
  /// wait for a distracted player).
  DateTime? _levelStartedAt;

  /// Wall-clock time the human's current hand began — read by the away-pause
  /// check (see [_checkAwayPause]).
  DateTime? _humanHandStartedAt;

  /// True from the moment the human's hand is dealt until `_endHumanHand`
  /// finishes settling its results — the window a rebalance must stay out
  /// of, since moving players between tables mid-hand could disturb the
  /// table a live `PokerGame` already fixed.
  ///
  /// **Not** the same as `_liveGame == null`: `_liveGame` is only ever nulled
  /// once the human busts entirely (`_finishHeadless`) — between ordinary
  /// hands it just holds the *previous* hand's finished game, so checking it
  /// for "no hand in progress" was true almost never, and silently blocked
  /// rebalancing (and therefore table breaking) for the rest of the
  /// tournament after the very first hand.
  bool _humanHandActive = false;

  /// Ticks the level clock and the away-pause check in real time, completely
  /// independent of the human's own hand cadence or background simulation —
  /// deliberately the *only* thing on a timer, since it never touches
  /// `state.tables`/`state.players` (see [_startRealtimeTicker]).
  Timer? _realtimeTicker;

  /// The human's graded decisions in the hand in progress.
  List<EvalDecision> _liveDecisions = [];

  Map<String, int> _preChipsLive = const {};
  List<HandPlayer> _livePlayers = [];
  List<ActionRecord> _liveActions = [];
  int _liveHandNumber = 0;

  // ---- Background simulation state used by _TournamentControllerBackground --

  /// Background table simulator for parallel table simulation.
  /// Initialized when tournament starts.
  late final BackgroundTableSimulator _bgSimulator = BackgroundTableSimulator();

  /// The level the sitting started on, and how much level clock had run when
  /// the human finished their latest hand — with [humanHandsPlayed], their pace.
  int _startLevelIndex = 0;
  Duration _humanClockPlayed = Duration.zero;

  /// Fewer hands than this is too small a sample to set a pace from.
  static const int _paceSampleHands = 10;

  /// How far the level clock moves for one round once the human is out, in
  /// minutes mode: the time one of their own hands took on average, so a level
  /// holds as many hands after the bust as it did while they were playing.
  /// Before there is a sample, the structure's own hands per level; with no
  /// human at all, a nominal two minutes.
  Duration get _headlessClockStep {
    if (humanId == null) return const Duration(minutes: 2);
    if (_humanHandsPlayed >= _paceSampleHands &&
        _humanClockPlayed > Duration.zero) {
      // Rounded up, so a level never needs one hand more than the average.
      return Duration(
        microseconds: (_humanClockPlayed.inMicroseconds / _humanHandsPlayed)
            .ceil(),
      );
    }
    final level = state.structure.levelAt(state.levelIndex);
    final minutes = state.structure.durationOf(state.levelIndex);
    return Duration(
      microseconds:
          (minutes *
                  Duration.microsecondsPerMinute /
                  (level.durationHands ?? 12))
              .ceil(),
    );
  }

  /// Where per-round pacing diagnostics go; null records nothing. Set by the
  /// view model, like [favoriteIds].
  PacingLog? pacingLog;

  /// Counters for the round in progress, and the human hands that found one
  /// already running.
  _RoundStats _stats = _RoundStats();
  int _roundsSkipped = 0;

  /// Background rounds with at least this many tables are spread across the
  /// worker isolates; smaller ones are cheap enough to play in-thread.
  int parallelMinTables = 24;

  /// Background hands played on a worker and applied, for tests and debugging.
  int get parallelHandsApplied => _parallelHandsApplied;
  int _parallelHandsApplied = 0;

  /// Hands the human's own table has completed.
  int get humanHandsPlayed => _humanHandsPlayed;

  /// Mean hands played so far at the background tables still running.
  double get averageBackgroundHands {
    final counts = [
      for (final t in state.tables)
        if (t.id != _humanTableId && t.size >= 2) _bgTableHands[t.id] ?? 0,
    ];
    return counts.isEmpty ? 0 : counts.reduce((a, b) => a + b) / counts.length;
  }

  /// Tracks background table simulation so player table doesn't wait for it.
  Future<bool>? _bgSimFuture;

  /// Guards against two overlapping background-simulation rounds mutating
  /// `state.tables`/`state.players` concurrently — see `_endHumanHand`.
  bool _bgSimRunning = false;

  /// Rolling average wall-clock time the human's own hands take, in
  /// milliseconds — an exponential moving average so one unusually long or
  /// short hand doesn't swing it. Used to pace background hands (see
  /// `_simulateBackgroundTables`) so a table nobody is watching doesn't just
  /// run at CPU speed while the player is still thinking about theirs.
  /// Seeded at a plausible default rather than 0 so the very first background
  /// round (before any human hand has finished) still gets *some* pacing.
  double _avgHumanHandMs = 6000;

  /// A background round finished with busts to rebalance while the human was
  /// already mid-hand again — deferred to the start of the *next* hand rather
  /// than dropped. In a large field a background round (every other table
  /// playing a hand) can take longer than the human's own hand + the next-
  /// hand delay, so the round's completion callback landing while
  /// `_humanHandActive` is true again isn't rare — it's the common case once
  /// the field is big enough. Silently skipping it there (the original
  /// behaviour) meant tables could go a full orbit or more without ever
  /// breaking, since nothing retried.
  bool _rebalancePending = false;

  /// Writes the finished event to the career store, once.
  bool _careerRecorded = false;

  /// The feature table chosen for the level in progress — see
  /// `_pickFeatureTable`. Null before the first pick, or once nothing
  /// qualifies.
  int? _pinnedFeatureTableId;

  /// Past-event bracelets/rings by identity (`'human'` or profile id), for
  /// the standings' decorations. [TournamentResultStore.loadAll] is async
  /// and file-backed, but `standings()` is called synchronously on every
  /// redraw — loaded once in the background at [startLive] and cached here,
  /// rather than making every standings read touch disk. Empty (not null)
  /// until that load resolves, so a standings read before then just shows
  /// no decorations yet instead of throwing.
  Map<String, WinDecorations> _winDecorations = const {};

  /// The human's most recently completed hand, cached so a "show me the
  /// previous hand" button can display it on demand — see [_endHumanHand].
  /// Null before the human's first hand, or when the hand didn't qualify
  /// for a full replay (see [ReplayBuilder.build]), in which case
  /// [lastHandFallbackSummary] carries a plain-text description instead.
  HandReplay? _lastHandReplay;
  int _lastHandBigBlind = 0;
  String? _lastHandFallbackSummary;

  /// The last hand's replay: board, roster and street-by-street action only
  /// — no narration. The "previous hand" dialog shows exactly what happened,
  /// not commentary on it.
  HandReplay? get lastHandReplay => _lastHandReplay;
  int get lastHandBigBlind => _lastHandBigBlind;

  /// Set instead of [lastHandReplay] when the hand ended before two players
  /// saw a flop (a walk, or folded around) — too little happened for a full
  /// street-by-street replay, but the player still asked to see it.
  String? get lastHandFallbackSummary => _lastHandFallbackSummary;

  /// A one-line description for a hand [ReplayBuilder.build] declined to
  /// replay — nobody contested the flop, so there's no board/street of
  /// interest, only who took the blinds/antes and from whom.
  String _summarizeUnreplayedHand(PokerGame game, List<ActionRecord> actions) {
    final winner = game.results.where((r) => r.netWon > 0).firstOrNull;
    if (winner == null) return 'No pot was won this hand.';
    final folded = actions
        .where((a) => a.type == ActionType.fold)
        .map(
          (a) =>
              game.players.where((p) => p.id == a.playerId).firstOrNull?.name,
        )
        .whereType<String>()
        .toList();
    final pot = winner.netWon;
    return folded.isEmpty
        ? '${winner.player.name} wins the blinds and antes uncontested.'
        : '${folded.join(', ')} fold${folded.length == 1 ? 's' : ''} — '
              '${winner.player.name} takes the pot ($pot chips) uncontested.';
  }

  /// Loads [_winDecorations] from [resultStore] once, then republishes so
  /// the standings panel picks up any hardware already on record. Fire-
  /// and-forget: nothing in the live flow needs to wait on it.
  void _loadWinDecorations() {
    final store = resultStore;
    if (store == null) return;
    store.loadAll().then((results) {
      _winDecorations = WinDecorations.fromResults(results);
      _publishTournament();
    });
  }

  /// Everyone who has shared a table with the human at any point. A field-wide
  /// record is more complete; this is what makes it meaningful, since these are
  /// the only players actually played against.
  final Set<String> _facedHuman = {};

  /// The most recent color-up (chip race), for the snapshot/UI to display once.
  ColorUpEvent? lastColorUp;

  /// Net chips created (+) or dropped (−) by chip races so far. Each table's
  /// leftover odd chips are rounded to the nearest new chip at that table, so
  /// the field's total is `entrants × startingStack + colorUpDrift`.
  int colorUpDrift = 0;

  /// The physical chips in play. Every wager is snapped to `_chipUnitFor` the
  /// current level, and a color-up (chip race) runs when that unit rises.
  final ChipSet chips = ChipSet.wsop();

  /// The smallest denomination the *display* should still draw, right now.
  /// A color-up retires a denomination for good — real chips don't un-retire
  /// — so this only ever rises, tracked in `_maybeColorUp`. `_chipUnitFor`
  /// alone is not monotonic (e.g. the WSOP Circuit ladder needs a 500 unit at
  /// 500/1000 but only a 100 unit at the very next level, 600/1200/1200,
  /// since 600 isn't divisible by 500), which let a level like that draw an
  /// already-retired denomination back onto the felt one level after the
  /// color-up race removed it. Deliberately display-only: betting granularity
  /// itself (`_chipUnitFor`, used for `game.chipUnit`) still follows the raw,
  /// non-monotonic value, which is separately load-bearing behaviour (see
  /// `whole_chips_test.dart`).
  ///
  /// Seeded from every level up to and including the current one (not just the
  /// current one) so a restored save recovers the same running high-water mark
  /// a tournament played straight through would have reached, rather than
  /// whatever the current level alone computes to.
  late int _displayChipUnit = state.structure.levels
      .where((l) => l.level <= state.currentLevel.level)
      .map(_chipUnitFor)
      .fold(1, (a, b) => a > b ? a : b);

  Random? _driftRng;

  // ---- Standings/HUD state used by _TournamentControllerStandings -----------

  /// Rolling chip swing per seat over the last few orbits, for the heater read.
  final Map<String, int> _recentNet = {};
  final Map<String, List<int>> _recentHands = {};

  /// Players who are new to their current table (for first-hand highlight).
  /// Cleared after they play their first hand at the table.
  final Set<String> _newToTablePlayers = {};

  /// Which table each player is at, for detecting when they move to a new table.
  final Map<String, int> _playerTableMap = {};

  /// A table that has just broken, for the next publish. One-shot.
  TableBreakDisplay? _lastTableBreak;

  /// The most recently computed chip-leaders list, reused between the
  /// (throttled) recomputations in [_publishTournament] — see [_finishHeadless].
  List<StandingRow> _cachedTopChipLeaders = const [];

  /// Builds a tournament: seats [entrants] players across tables of [tableSize],
  /// each with a decider (defaults to the fast heuristic brain). Seat 0 is the
  /// human if [humanSeat] (still bot-played until the live facade lands).
  /// Resumes a saved tournament.
  ///
  /// The personalities are looked up by id so the same field comes back, rather
  /// than a fresh random one wearing the saved names. Anyone whose profile has
  /// since been deleted is seated with the default brain rather than dropping
  /// the save — an unreadable save is worse than an approximate one.
  factory TournamentController.restore(
    TournamentSave save, {
    OpponentStatsService? statsService,
    void Function(EvalHand hand)? onEvalHandRecorded,
    TournamentResultStore? resultStore,
    TournamentSaveStore? saveStore,
    bool icmAware = true,
    Future<void> Function()? yieldToFrame,
  }) {
    final structure = save.structure;
    if (structure == null) {
      throw StateError('unknown blind structure "${save.structureName}"');
    }
    final byId = {
      for (final p in [...builtInProfiles, ...homeGameProfiles]) p.id: p,
    };
    // Seats are `e0`, `e1`, ... so they must be ordered *numerically*. Sorting
    // the ids as strings puts `e10` before `e2` and hands every seat past the
    // ninth somebody else's personality.
    int seatIndex(String id) =>
        int.tryParse(id.replaceFirst(RegExp('^[^0-9]*'), '')) ?? 0;
    final humanFirst = [...save.players]
      ..sort((a, b) => seatIndex(a.id).compareTo(seatIndex(b.id)));
    final hasHuman = humanFirst.isNotEmpty && humanFirst.first.isHuman;
    final bots = <PlayerProfile>[
      for (final p in humanFirst.skip(hasHuman ? 1 : 0))
        // The catalog template is never itself marked generated — that's a
        // per-seat fact about *this* field, not the profile — so it has to
        // be re-applied from the save rather than read off the template.
        // Restoring the raw template silently turned every filler seat
        // "bright" again, which is what made a restored large field look
        // like the pro/rec distinction had been lost.
        (byId[save.profileIds[p.id]] ?? builtInProfiles.first).renamed(
          p.name,
          generated: save.generatedSeatIds.contains(p.id),
        ),
    ];
    final restored = TournamentController.create(
      structure: structure,
      entrants: save.players.length,
      buyIn: save.buyIn,
      seed: save.seed,
      tableSize: save.tableSize,
      names: [for (final p in humanFirst) p.name],
      botProfiles: bots,
      humanSeat: hasHuman,
      icmAware: icmAware,
      statsService: statsService,
      onEvalHandRecorded: onEvalHandRecorded,
      resultStore: resultStore,
      saveStore: saveStore,
      restoreFrom: save,
      yieldToFrame: yieldToFrame,
    );
    // Chip races before the save moved the field's total off
    // entrants × stack; carry that forward instead of "correcting" it.
    restored.colorUpDrift =
        restored.state.players.values.fold<int>(0, (a, p) => a + p.chips) -
        restored.state.entrants * restored.state.structure.startingStack;
    return restored;
  }

  factory TournamentController.create({
    required TournamentStructure structure,
    required int entrants,
    required int buyIn,
    required int seed,
    int tableSize = 9,
    List<String>? names,
    List<PlayerProfile>? botProfiles,
    bool humanSeat = false,
    bool icmAware = true,
    DecisionPolicy Function(String id, int index)? deciderBuilder,
    OpponentStatsService? statsService,
    void Function(EvalHand hand)? onEvalHandRecorded,
    TournamentResultStore? resultStore,
    TournamentSaveStore? saveStore,
    TournamentSave? restoreFrom,
    Future<void> Function()? yieldToFrame,
  }) {
    // One log per tournament: the deciders write signature moves into it, the
    // recorder drains it per hand so the recap can name them.
    final triggerLog = TriggerLog();
    // One mental table per tournament: seats accumulate tilt across the whole
    // event, which is the only timescale on which it means anything.
    final mental = MentalTable();
    final players = <String, TournamentPlayer>{};
    final engine = <String, Player>{};
    if (restoreFrom != null) {
      // Rebuild the field exactly as it was left: chips, seats, who is out.
      for (final sp in restoreFrom.players) {
        final p = sp.toPlayer();
        players[p.id] = p;
        engine[p.id] = Player(
          id: p.id,
          name: p.name,
          stack: p.chips,
          isHuman: p.isHuman,
        );
      }
    } else {
      for (var i = 0; i < entrants; i++) {
        final id = 'e$i';
        final name = (names != null && i < names.length)
            ? names[i]
            : 'P${i + 1}';
        final isHuman = humanSeat && i == 0;
        players[id] = TournamentPlayer(
          id: id,
          name: name,
          isHuman: isHuman,
          chips: structure.startingStack,
        );
        engine[id] = Player(
          id: id,
          name: name,
          stack: structure.startingStack,
          isHuman: isHuman,
        );
      }
    }
    // Built in one go rather than mutated afterwards: the active-player count is
    // derived at construction, so restoring statuses after the fact would leave
    // it stale and every "players remaining" reading wrong.
    final state = restoreFrom == null
        ? TournamentState(
            structure: structure,
            payouts: PayoutStructure.forFieldSize(entrants),
            buyIn: buyIn,
            players: players,
            tables: const [],
          )
        : TournamentState(
            structure: structure,
            payouts: restoreFrom.payouts,
            buyIn: buyIn,
            players: players,
            tables: [
              for (final t in restoreFrom.tables)
                TournamentTable(id: t.id, playerIds: List.of(t.playerIds)),
            ],
            levelIndex: restoreFrom.levelIndex,
            handsThisLevel: restoreFrom.handsThisLevel,
            clockElapsed: Duration(milliseconds: restoreFrom.clockElapsedMs),
            finishOrder: List.of(restoreFrom.finishOrder),
            prizePool: restoreFrom.prizePool,
            status: TournamentStatus.values.firstWhere(
              (v) => v.name == restoreFrom.status,
              orElse: () => TournamentStatus.running,
            ),
          );
    // Stable identity per seat (for accumulating/reading opponent stats): the
    // human is 'human'; a profiled bot is its personality's profile.id (so the
    // same personality pools reads across seats and events).
    final identityBySeat = <String, String>{};
    final profileBySeat = <String, PlayerProfile>{};
    for (var i = 0; i < entrants; i++) {
      final id = 'e$i';
      if (humanSeat && i == 0) {
        identityBySeat[id] = 'human';
      } else if (botProfiles != null) {
        final prof = botProfiles[humanSeat ? i - 1 : i];
        // A real personality is tracked under its durable profile.id (reads
        // persist across sessions). An anonymous field-filler is a one-off
        // instance: tracked this session under an ephemeral `gen:<seat>` key so
        // it still builds and shows reads, but nothing about it is persisted.
        identityBySeat[id] = prof.generated ? 'gen:$id' : prof.id;
        profileBySeat[id] = prof;
      }
    }
    String? identityOfSeat(String seat) => identityBySeat[seat];

    // Whether [seatId] is currently seated at the human's own live table
    // (rather than off at a background table) — local rather than an
    // instance method, since this closure is captured before the instance
    // exists (factory constructor).
    bool isAtHumanTable(String seatId) {
      if (!humanSeat) return false;
      final t = state.tables.firstWhere(
        (t) => t.playerIds.contains('e0'),
        orElse: () => state.tables.first,
      );
      return t.playerIds.contains(seatId);
    }

    // Deciders are built after the state so each can be wrapped with tournament
    // awareness (ICM/bubble discipline + short-stack push-fold), reading the live
    // state at decision time.
    final deciders = <String, DecisionPolicy>{};
    for (var i = 0; i < entrants; i++) {
      final id = 'e$i';
      final isHuman = humanSeat && i == 0;
      final profile = (!isHuman && botProfiles != null)
          ? botProfiles[humanSeat ? i - 1 : i]
          : null;
      // Each bot reads from its own perspective: its impression of the human is
      // built only from the hands it shared (see [OpponentStatsService.readsFor]).
      final reads = statsService?.readsFor(
        identityOfSeat,
        observerId: identityBySeat[id],
      );
      TournamentContext context(PokerGame g, Player p) =>
          contextOf(state, p.stack, p.id);
      if (profile != null) {
        deciders[id] = buildSeatDecider(
          profile,
          random: Random(seed * 1000 + i),
          icmRandom: Random(seed * 977 + i),
          icmAware: icmAware,
          context: context,
          reads: reads,
          triggers: triggerLog,
          mental: mental,
          // Read live, not captured here: the cutover to the search evaluator
          // activates the moment the field consolidates to the true final table
          // (`tableCount <= 1`), including through `_finishHeadless`.
          tableCount: () => state.tables.length,
          // The opponents seated at the human's own table always reason at full
          // resolution; only background seats get the field-size-scaled count.
          equityTableCount: () => isAtHumanTable(id) ? 1 : state.tables.length,
        );
      } else {
        final base =
            deciderBuilder?.call(id, i) ??
            buildDecider(BotType.heuristic, random: Random(seed * 1000 + i));
        deciders[id] = icmAware
            ? IcmAdjustedDecider(
                base,
                context,
                triggers: triggerLog,
                random: Random(seed * 977 + i),
              )
            : base;
      }
    }
    final seatManager = SeatManager(Random(seed ^ 0x5f3759df));
    // A restored tournament already has its seating; drawing again would
    // reshuffle everyone and throw away the table dynamics that were saved.
    if (restoreFrom == null) seatManager.seatDraw(state, tableSize);
    return TournamentController._(
      state: state,
      seatManager: seatManager,
      tableSize: tableSize,
      seed: seed,
      humanId: humanSeat ? 'e0' : null,
      deciders: deciders,
      enginePlayers: engine,
      statsService: statsService,
      onEvalHandRecorded: onEvalHandRecorded,
      resultStore: resultStore,
      saveStore: saveStore,
      buyIn: buyIn,
      triggerLog: triggerLog,
      mental: mental,
      identityBySeat: identityBySeat,
      profileBySeat: profileBySeat,
      yieldToFrame: yieldToFrame,
      icmAware: icmAware,
      fieldBuilder: FieldBuilder(
        humanName: humanSeat && names != null && names.isNotEmpty
            ? names[0]
            : '',
      ),
      usedNames: {for (final p in players.values) p.name},
      tournamentId: restoreFrom == null || restoreFrom.tournamentId.isEmpty
          ? null
          : restoreFrom.tournamentId,
    );
  }

  /// Builds the tournament context for a decision: the acting player's stack in
  /// big blinds (from the live engine [stack]) and the ICM bubble factor across
  /// every remaining player's chips. Static so the decider closures can be built
  /// before the controller instance exists.
  static TournamentContext contextOf(
    TournamentState state,
    int stack,
    String playerId,
  ) => fieldViewOf(state).contextFor(
    playerId,
    stack,
    reentryAvailable: reentryAvailableTo(state, playerId),
  );

  /// The whole-field facts behind a decision. Remaining stacks are only
  /// gathered once exact ICM applies, which avoids an O(field) scan on every
  /// bot decision in a large field.
  static FieldView fieldViewOf(TournamentState state) {
    final left = state.playersRemaining;
    final exact = left > 1 && left <= Icm.exactLimit;
    return FieldView(
      bigBlind: state.currentLevel.bigBlind,
      playersLeft: left,
      paidPlaces: state.paidPlaces,
      inMoney: state.inMoney,
      stacksById: exact
          ? {for (final a in state.activePlayers) a.id: a.chips}
          : const {},
      payouts: exact ? state.payoutTable : const [],
    );
  }

  static bool reentryAvailableTo(TournamentState state, String playerId) {
    final player = state.players[playerId];
    return player != null &&
        state.structure.allowsRebuys &&
        player.rebuysUsed < state.structure.maxRebuys &&
        state.currentLevel.level <= state.structure.reentryLevelCutoff;
  }

  void dispose() {
    _realtimeTicker?.cancel();
    _turnTimer?.cancel();
    _bgSimulator.dispose();
    _tableCtrl.close();
    _tourCtrl.close();
    _simCtrl.close();
  }
}

/// What the round in progress has cost so far (see [PacingRound]).
class _RoundStats {
  final Stopwatch total = Stopwatch()..start();
  final Stopwatch paused = Stopwatch();
  final Stopwatch play = Stopwatch();
  final Stopwatch apply = Stopwatch();
  int applied = 0;
  int stale = 0;
  int failed = 0;
}
