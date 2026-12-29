import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/presentation/money_format.dart';
import 'package:monte/core/presentation/widgets/table_loading_view.dart';
import 'package:monte/core/theme/app_theme.dart';
import 'package:monte/features/table/domain/table_snapshot.dart';
import 'package:monte/features/table/presentation/table_screen.dart';
import 'package:monte/features/tournament/presentation/pacing_screen.dart';
import 'package:monte/features/tournament/domain/pre_tournament.dart';
import 'package:monte/features/tournament/domain/tournament_snapshot.dart';
import 'package:monte/features/tournament/presentation/favorites_controller.dart';
import 'package:monte/features/tournament/presentation/widgets/pre_tournament_briefing.dart';
import 'package:monte/features/tournament/presentation/widgets/table_seating_reveal.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';
import 'package:monte/features/tournament/presentation/tournament_view_model.dart';
import 'package:monte/features/tournament/presentation/widgets/chrome_button.dart';
import 'package:monte/features/tournament/presentation/widgets/color_up_dialog.dart';
import 'package:monte/features/tournament/presentation/widgets/recap_dialog.dart';
import 'package:monte/features/tournament/presentation/widgets/resolving_field_banner.dart';
import 'package:monte/features/tournament/presentation/widgets/results_overlay.dart';
import 'package:monte/features/tournament/presentation/widgets/shuffle_up_banner.dart';
import 'package:monte/features/tournament/presentation/widgets/sim_pause_button.dart';
import 'package:monte/core/di/game_providers.dart';
import 'package:monte/features/tournament/data/tournament_controller.dart';
import 'package:monte/features/tournament/domain/tournament_save.dart';
import 'package:monte/features/tournament/presentation/widgets/saved_tournaments_dialog.dart';
import 'package:monte/features/tournament/presentation/widgets/previous_hand_dialog.dart';
import 'package:monte/features/tournament/presentation/widgets/reentry_dialog.dart';
import 'package:monte/features/tournament/presentation/widgets/stack_history_dialog.dart';
import 'package:monte/features/tournament/presentation/widgets/standings_panel.dart';
import 'package:monte/features/tournament/presentation/widgets/tournament_hud.dart';
import 'package:monte/features/eval_history/domain/eval_hand.dart';
import 'package:monte/features/eval_history/domain/session_markdown.dart';
import 'package:monte/features/eval_history/domain/session_report.dart';
import 'package:monte/features/tournament/domain/tournament_result.dart';
import 'package:monte/features/eval_history/presentation/eval_history_provider.dart';
import 'package:monte/features/eval_history/presentation/session_review_screen.dart';

/// The player's choice from [_TournamentScreenState._confirmLeave]'s dialog.
enum _LeaveChoice { save, abandon }

/// The run of screens a fresh tournament opens with, in order. A restored save
/// skips straight to [done]: the field has already been dealt in for however
/// many levels.
enum _Intro { briefing, seating, shuffleUp, done }

/// The interactive tournament: the human plays their table live (via the reused
/// [TableScreen]) with a tournament HUD overlaid; other tables simulate between
/// hands.
///
/// This is a pure View — all state and the controller lifecycle live in
/// [TournamentViewModel]. Its only jobs are laying out the overlays and turning
/// one-shot events (color-up, level recap) into dialogs.
class TournamentScreen extends ConsumerStatefulWidget {
  const TournamentScreen({
    super.key,
    required this.structure,
    required this.field,
    required this.buyIn,
    required this.tableSize,
    required this.humanName,
    this.restore,
  });

  final TournamentStructure structure;

  /// The bot field (one profile per non-human seat), each playing its own
  /// personality. The human takes the remaining seat.
  final List<PlayerProfile> field;
  final int buyIn;
  final int tableSize;
  final String humanName;

  /// When set, the tournament resumes from this save instead of starting fresh.
  final TournamentSave? restore;

  @override
  ConsumerState<TournamentScreen> createState() => _TournamentScreenState();
}

class _TournamentScreenState extends ConsumerState<TournamentScreen> {
  /// Which of the opening screens is showing: the briefing popup (buy-in,
  /// prize pool, favorites), then the table-seating reveal, then the
  /// "Shuffle Up and Deal!" banner. Never shown for a restored save.
  late _Intro _intro = widget.restore == null ? _Intro.briefing : _Intro.done;

  /// The personalities the player has starred, read once when the tournament
  /// is created — the lobby is where they are changed.
  late final Set<String> _favoriteIds =
      ref.read(favoritesControllerProvider).value ?? const {};

  /// Career results, loaded once for the seating reveal. A failure to read the
  /// ledger must never keep the player out of their own tournament, so it falls
  /// back to an empty one (everyone "no results yet").
  late final Future<CareerLedger> _ledger = ref
      .read(tournamentResultStoreProvider)
      .loadAll()
      .then(CareerLedger.from)
      .catchError((Object _) => CareerLedger.empty);

  /// The human's table in reveal order, built when the seating screen opens.
  List<SeatingEntry> _seating = const [];

  /// Scoped to this screen: created once, torn down (with the underlying
  /// controller) when the screen is disposed.
  late final _vm = tournamentViewModelProvider(
    TournamentArgs(
      structure: widget.structure,
      field: widget.field,
      buyIn: widget.buyIn,
      tableSize: widget.tableSize,
      humanName: widget.humanName,
      favoriteIds: _favoriteIds,
    ),
    createController: widget.restore == null
        ? null
        : () => TournamentController.restore(
            widget.restore!,
            statsService: ref.read(opponentStatsServiceProvider),
            onEvalHandRecorded: ref.read(evalHistoryStoreProvider).record,
            resultStore: ref.read(tournamentResultStoreProvider),
            saveStore: ref.read(tournamentSaveStoreProvider),
            yieldToFrame: () => SchedulerBinding.instance.endOfFrame,
          ),
  );

  @override
  void initState() {
    super.initState();
    // Hold the background field (and the level clock) while the opening
    // screens are up: the seating reveal alone takes ~3 s a player.
    if (widget.restore == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _intro != _Intro.done) {
          ref.read(_vm.notifier).pauseForDialog();
        }
      });
    }
  }

  /// Briefing → seating: rank the human's table by career net.
  Future<void> _showSeating() async {
    final vm = ref.read(_vm.notifier);
    final ledger = await _ledger;
    if (!mounted) return;
    setState(() {
      _seating = SeatingBoard.build(
        roster: vm.controller.humanTableRoster(),
        ledger: ledger,
        favoriteIds: _favoriteIds,
      );
      _intro = _Intro.seating;
    });
  }

  /// The overlay for the current opening screen.
  Widget _introOverlay() => switch (_intro) {
    _Intro.briefing => PreTournamentBriefing(
      structureName: widget.structure.name,
      buyIn: widget.buyIn,
      entrants: widget.field.length + 1,
      favoritesInField: favoritesInField(widget.field, _favoriteIds),
      onContinue: _showSeating,
    ),
    _Intro.seating => TableSeatingReveal(
      entries: _seating,
      onContinue: () => setState(() => _intro = _Intro.shuffleUp),
    ),
    _Intro.shuffleUp || _Intro.done => ShuffleUpBanner(
      onOk: () {
        setState(() => _intro = _Intro.done);
        final vm = ref.read(_vm.notifier);
        vm.resumeAfterDialog();
        vm.confirmReady();
      },
    ),
  };

  /// Saves the tournament as it stands, prompting for a name.
  Future<void> _save() async {
    final controller = ref.read(_vm.notifier).controller;
    final name = await promptForSaveName(
      context,
      initial:
          '${widget.structure.name} · level '
          '${controller.state.levelIndex + 1}',
    );
    if (name == null || name.isEmpty || !mounted) return;
    final save = controller.saveAs(name);
    final store = ref.read(tournamentSaveStoreProvider);
    // Every manual save of the same sitting shares `tournamentId` but gets
    // its own save `id` (it's a fresh point-in-time snapshot each time), so
    // saving repeatedly through one tournament left every earlier save of
    // it sitting around as dead weight — only the most recent one is ever
    // useful to reload. Clear those before writing the new one.
    final existing = await store.list();
    for (final s in existing) {
      if (s.tournamentId == save.tournamentId) await store.delete(s.id);
    }
    await store.save(save);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('Saved "${save.name}"')));
  }

  /// Asks whether to save the in-progress tournament, abandon it, or stay —
  /// the only way out of a running tournament, since there's no other back
  /// navigation once it's started.
  Future<void> _confirmLeave() async {
    final nav = Navigator.of(context);
    final choice = await showDialog<_LeaveChoice>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Leave this tournament?'),
        content: const Text(
          "Save your spot to resume later, or abandon it — abandoning stops "
          "the tournament now, and this event won't be recorded in your "
          'career results.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Stay'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, _LeaveChoice.abandon),
            child: const Text('Abandon'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.gold,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.pop(ctx, _LeaveChoice.save),
            child: const Text('Save & Exit'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == _LeaveChoice.save) {
      await _save();
      if (!mounted) return;
    }
    // The reads book only saves on a debounced timer — leaving is exactly
    // the moment that timer is most likely to still be pending (a hand just
    // finished and the player immediately backed out), so flush explicitly
    // rather than trust the debounce to fire before the app might close.
    await ref.read(opponentStatsServiceProvider)?.flush();
    if (!mounted) return;
    nav.pop();
  }

  /// Guards against re-showing a dialog for an event we've already announced —
  /// the snapshot stream rebuilds on every tick, but each event fires once.
  Object? _lastColorUp;
  Object? _lastRecap;
  Object? _lastTableBreak;

  /// Whether the reentry dialog has already been shown for the human's
  /// current bust — cleared once they're active again (whether by
  /// reentering or starting a fresh tournament), so a later bust in the
  /// same session prompts again.
  bool _reentryPromptShown = false;

  /// Shows the session review, then returns to the lobby.
  ///
  /// On the way out rather than on demand: the moment a tournament ends is the
  /// only one where the player is certain to look, and a review nobody opens is
  /// a review that does not exist.
  Future<void> _reviewThenLeave() async {
    final nav = Navigator.of(context);
    // The pacing post-mortem first: how far to trust the rest of the field.
    final rounds =
        ref
            .read(pacingLogProvider)
            ?.roundsFor(ref.read(_vm.notifier).controller.tournamentId) ??
        const [];
    if (rounds.isNotEmpty) {
      await nav.push(
        MaterialPageRoute<void>(builder: (_) => PacingScreen(rounds: rounds)),
      );
      if (!mounted) return;
    }
    try {
      final hands = await ref.read(evalHistoryStoreProvider).loadAll();
      // The sitting that just finished: the newest session id in the store.
      final latest = hands
          .where((h) => h.sessionId != null)
          .fold<EvalHand?>(
            null,
            (best, h) =>
                best == null || (h.timestampMs ?? 0) > (best.timestampMs ?? 0)
                ? h
                : best,
          );
      final mine = hands
          .where((h) => h.sessionId == latest?.sessionId)
          .toList();
      final seat = mine
          .expand((h) => h.players)
          .where((p) => p.modelId == 'human')
          .firstOrNull
          ?.id;
      if (mine.isNotEmpty && seat != null) {
        final report = SessionReport.of(mine, seat);
        final worst = [
          for (final h in mine)
            for (final d in h.decisions)
              if (d.playerId == seat) (d, h),
        ]..sort((a, b) => b.$1.evLost.compareTo(a.$1.evLost));
        // Page two: the career, across every event ever finished — including
        // the stretches played out headless after the human busted.
        final career = CareerRow.from(
          await ref.read(tournamentResultStoreProvider).loadAll(),
        );
        // This event's own finish — separate from the career aggregate above,
        // and previously shown nowhere but the results overlay the player
        // taps past to reach this screen.
        final tour = ref.read(_vm).tour;
        final you = tour?.finalResults?.where((f) => f.isHuman).firstOrNull;
        final md = SessionMarkdown.of(
          report,
          worst: worst.take(5).toList(),
          bands: SessionReport.byTableSize(mine, seat),
          career: career,
          place: you?.place,
          entrants: tour?.entrants,
        );
        if (mounted) {
          await nav.push(
            MaterialPageRoute<void>(
              builder: (_) => SessionReviewScreen(markdown: md),
            ),
          );
        }
      }
    } catch (_) {
      // A review must never trap the player in a finished tournament.
    }
    // Same reasoning as `_confirmLeave`: don't trust the debounced save to
    // have fired before the player closes the app right after finishing.
    await ref.read(opponentStatsServiceProvider)?.flush();
    nav.pop();
  }

  void _announce(TournamentUiState state) {
    // Once the human is out, the field plays out headless (see
    // `_ResolvingFieldBanner`) — none of these mid-tournament interruptions
    // (color-ups, table breaks, level recaps) are yours to see anymore, and
    // popping a dialog on top of that banner for someone else's chip race
    // would just be confusing. The only thing left to show is the final
    // standings once it's done.
    if (state.tour?.resolvingRestOfField ?? false) return;
    final colorUp = state.tour?.colorUp;
    if (colorUp != null && !identical(colorUp, _lastColorUp)) {
      _lastColorUp = colorUp;
      final vm = ref.read(_vm.notifier);
      vm.pauseForDialog();
      showDialog<void>(
        context: context,
        builder: (_) => ColorUpDialog(colorUp: colorUp),
      ).then((_) => vm.resumeAfterDialog());
    }
    // A break is a banner rather than a dialog: it is orienting information, not
    // something to stop the game and read. A dialog every time the field
    // consolidates would be intolerable in a large event.
    //
    // Arrivals (someone else joining your table) no longer get a banner at
    // all — the arriving seat turns white for its first hand instead (see
    // `SeatView.isNewToTable`/`PlayerSeat`), which says the same thing without
    // interrupting play. Only your *own* table breaking (you move somewhere
    // else) is still worth a banner, since that's something you need to
    // orient to, not just notice.
    final brk = state.tour?.tableBreak;
    if (brk != null && !identical(brk, _lastTableBreak)) {
      _lastTableBreak = brk;
      if (brk.broke) {
        final you = brk.moves.where((m) => m.isHuman).firstOrNull;
        final others = brk.moves.where((m) => !m.isHuman).toList();
        final title =
            'Your table has broken. '
            '${you == null ? '' : 'You move to table ${you.toTable}, '
                      'seat ${you.toSeat + 1}.'}';
        final detail = others.isEmpty
            ? null
            : others
                      .take(9)
                      .map((m) => '${m.name} → T${m.toTable}')
                      .join('   ') +
                  (others.length > 9 ? '   +${others.length - 9} more' : '');
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 6),
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (detail != null)
                    Text(detail, style: const TextStyle(fontSize: 11)),
                ],
              ),
            ),
          );
      }
    }
    final recap = state.tour?.recap;
    if (recap != null && !identical(recap, _lastRecap)) {
      _lastRecap = recap;
      final vm = ref.read(_vm.notifier);
      vm.pauseForRecap();
      showDialog<void>(
        context: context,
        builder: (_) => RecapDialog(recap: recap),
      ).then((_) => vm.resumeAfterRecap());
    }

    final tour = state.tour;
    if (tour != null && !tour.youBusted) {
      _reentryPromptShown = false;
    } else if (tour != null && tour.canReenter && !_reentryPromptShown) {
      _reentryPromptShown = true;
      final controller = ref.read(_vm.notifier).controller;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ReentryDialog(
          buyIn: tour.buyIn,
          onReenter: () {
            Navigator.of(context).pop();
            controller.attemptHumanReentry();
          },
          onDecline: () {
            Navigator.of(context).pop();
            controller.declineHumanReentry();
          },
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(_vm, (_, next) => _announce(next));

    final state = ref.watch(_vm);
    final table = state.table;
    final tour = state.tour;
    if (table == null || tour == null) {
      return const TableLoadingView();
    }
    // The human is out and the rest of the field is being played out for
    // real (see `TournamentController._finishHeadless`) — no live table to
    // show, so a dedicated banner takes over instead of the generic loading
    // animation. `tour` keeps arriving fresh every round, so the remaining
    // count genuinely counts down rather than sitting on one stale number.
    final controller = ref.read(_vm.notifier);
    if (tour.resolvingRestOfField) {
      return ResolvingFieldBanner(
        playersLeft: tour.playersLeft,
        topChipLeaders: tour.topChipLeaders,
        yourPlace: tour.yourPlace,
        yourPrize: tour.yourPrize,
        favorites: state.favorites,
        onShowBustHand: () => _showPreviousHand(context, controller),
      );
    }

    // Intercepts the system back gesture/button too, not just the explicit
    // "Leave tournament" chrome button — otherwise it popped straight out
    // without ever offering to save, silently abandoning a running event.
    return PopScope(
      canPop: tour.finished,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: _body(tour, table, controller, state),
    );
  }

  Widget _body(
    TournamentSnapshot tour,
    TableSnapshot table,
    TournamentViewModel controller,
    TournamentUiState state,
  ) {
    // Tournament stacks are chips, not real money — no "$" — and the seat's
    // BB readout needs the *current level's* big blind, not the
    // cash-settings default.
    return MoneyScope(
      format: MoneyFormat(
        showBigBlinds: false,
        bigBlind: tour.bigBlind,
        currencySymbol: '',
      ),
      // A real Column, not an overlay: the top bar's height is whatever it
      // actually renders at, and the felt below gets the rest via Expanded.
      // The previous version anchored the top bar and the felt to the same
      // Stack (both `Positioned(top: 0, ...)`), guessing the bar's height to
      // avoid the felt drawing underneath it — a Positioned.fill(right:...)
      // on the final-table banner and a hand-tuned `top: 44` on the
      // clock/pause row were both fallout from that guess. Real layout means
      // there's no guess left to get wrong.
      child: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Leave — the only way out of an in-progress tournament,
                  // since the cash table's own back arrow is hidden here
                  // (`showHeader: false`) and the HUD has none of its own.
                  if (!tour.finished)
                    ChromeButton(
                      icon: Icons.arrow_back,
                      tooltip: 'Leave tournament',
                      onPressed: _confirmLeave,
                    ),
                  Expanded(
                    child: TournamentHud(
                      tour: tour,
                      standings: controller.standings,
                      humanName: widget.humanName,
                    ),
                  ),
                  if (!tour.finished)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LevelClockBadge(tour: tour, paused: state.simPaused),
                        const SizedBox(width: 8),
                        SimPauseButton(
                          isPaused: state.simPaused,
                          onPauseToggle: controller.toggleSimulationPause,
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                TableScreen(
                  snapshot: table,
                  isAllBots: false,
                  humanName: widget.humanName,
                  // The nominated feature table gets the same treatment as
                  // the final table — it's the one with "the cameras on it".
                  isFinalTable: tour.atFinalTable || tour.atFeatureTable,
                  // Tournament tables use a fixed 9-seat layout so
                  // consolidation doesn't redraw. Empty seats appear as
                  // players are eliminated.
                  playerCount: 9,
                  // Standings fill the height; the favorites box sits under
                  // it at its own (capped) height.
                  sidePanel: SizedBox(
                    width: StandingsPanel.width + 16,
                    child: Column(
                      children: [
                        Expanded(
                          child: StandingsPanel(
                            rows: state.standings,
                            total: tour.entrants,
                          ),
                        ),
                        FavoritesPanel(rows: state.favorites),
                      ],
                    ),
                  ),
                  readForSeat: controller.readForSeat,
                  onAction: controller.submitLiveAction,
                  onShowPreviousHand: () =>
                      _showPreviousHand(context, controller),
                  onDialogOpen: controller.pauseForDialog,
                  onDialogClose: controller.resumeAfterDialog,
                  onShowStackHistory: (seatId) =>
                      _showStackHistory(context, controller, table, seatId),
                  // Hands auto-advance in a tournament, and the table's own
                  // chrome is replaced by the tournament HUD above.
                  onNewGame: _noop,
                  onNextHand: _noop,
                  onOpenSettings: _noop,
                  onOpenHistory: _noop,
                  showHeader: false,
                  showEndOfHandButtons: false,
                ),
                // Final table and hand-for-hand are independent conditions
                // (hand-for-hand starts near the bubble, often across
                // several *still-separate* tables, well before the field
                // consolidates to one) — gating this whole badge on
                // `atFinalTable` alone made the "HAND FOR HAND" branch below
                // unreachable: it only ever ran once already inside
                // `if (tour.atFinalTable)`, at which point the ternary had
                // already committed to "FINAL TABLE" instead. That's why the
                // label disappeared exactly when it mattered most — nearing
                // the bubble, before the final table.
                if (tour.atFinalTable || tour.handForHand)
                  // Anchored near the top of the felt, not the bottom — the
                  // bottom edge is where the action bar's call/raise/fold
                  // buttons live. Excludes the standings panel's width on the
                  // right so it centers over the felt itself, not the whole
                  // row (panel + felt).
                  Positioned.fill(
                    right: StandingsPanel.width,
                    child: IgnorePointer(
                      child: Align(
                        alignment: const Alignment(0, -0.88),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color:
                                  (tour.atFinalTable
                                          ? const Color(0xFFFFC107)
                                          : const Color(0xFFFF8A50))
                                      .withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 4,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    tour.atFinalTable
                                        ? Icons.emoji_events
                                        : Icons.timer_outlined,
                                    size: 15,
                                    color: tour.atFinalTable
                                        ? const Color(0xFFFFC107)
                                        : const Color(0xFFFF8A50),
                                  ),
                                  const SizedBox(width: 7),
                                  Text(
                                    tour.atFinalTable
                                        ? 'FINAL TABLE'
                                        : 'HAND FOR HAND — '
                                              '${tour.playersLeft - tour.paidPlaces} '
                                              'from the money',
                                    style: TextStyle(
                                      color: tour.atFinalTable
                                          ? const Color(0xFFFFC107)
                                          : const Color(0xFFFF8A50),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (tour.finished)
                  ResultsOverlay(tour: tour, onBackToLobby: _reviewThenLeave),
                // A fresh tournament (never shown for a restored save — the
                // field has already been dealt in for however many levels)
                // waits here until the player confirms they're ready. The
                // first hand is already dealt underneath and awaiting the
                // human's action same as any other hand; this just keeps it
                // out of view until dismissed.
                if (widget.restore == null && _intro != _Intro.done)
                  Positioned.fill(child: _introOverlay()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static void _noop() {}

  void _showPreviousHand(BuildContext context, TournamentViewModel vm) {
    vm.pauseForDialog();
    final controller = vm.controller;
    showDialog<void>(
      context: context,
      builder: (_) => PreviousHandDialog(
        hand: controller.lastHandReplay,
        bigBlind: controller.lastHandBigBlind,
        fallbackSummary: controller.lastHandFallbackSummary,
      ),
    ).then((_) => vm.resumeAfterDialog());
  }

  void _showStackHistory(
    BuildContext context,
    TournamentViewModel vm,
    TableSnapshot table,
    String seatId,
  ) {
    final controller = vm.controller;
    final seatName =
        table.seats
            .where((s) => s.id == seatId)
            .map((s) => s.name)
            .firstOrNull ??
        seatId;
    vm.pauseForDialog();
    showDialog<void>(
      context: context,
      builder: (_) => StackHistoryDialog(
        seatName: seatName,
        levels: controller.stackHistoryLevels,
        seatStacks: controller.stackHistoryFor(seatId),
        averageStacks: controller.averageStackHistory,
      ),
    ).then((_) => vm.resumeAfterDialog());
  }
}
