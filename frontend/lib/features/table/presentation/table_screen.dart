import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/presentation/money_format.dart';
import 'package:monte/core/theme/app_theme.dart';
import 'package:monte/core/domain/ai/opponent_range_read.dart';
import 'package:monte/core/domain/ai/player_read.dart';
import 'package:monte/features/table/domain/table_snapshot.dart';
import 'package:monte/features/table/presentation/widgets/opponent_range_dialog.dart';
import 'package:monte/features/table/presentation/widgets/action_bar.dart';
import 'package:monte/features/table/presentation/widgets/community_board.dart';
import 'package:monte/features/table/presentation/widgets/felt_texture.dart';
import 'package:monte/features/table/presentation/widgets/player_read_card.dart';
import 'package:monte/features/table/presentation/widgets/player_seat.dart';
import 'package:monte/core/presentation/widgets/table_loading_view.dart';

/// The winner-banner headline for a finished hand, or null if it's not over
/// or nobody won anything. Pure (no `BuildContext`) so it's unit-testable
/// without pumping a widget tree.
///
/// Reports what each winner *made* ([SeatView.wonNet]), not the pot they
/// scooped — most of a pot is a winner's own money coming back, so "wins
/// $200" after betting $100 into it overstates the result twofold and
/// doesn't match the stack change the player can see.
///
/// A genuine chop (every visible winner split an *equal* share of the same
/// pot — [SeatView.wonIsChop] on all of them) is the only case worded as a
/// split. Multiway pots routinely produce more than one real winner — a side
/// pot taken outright by whoever put in more money is not a chop with
/// whoever won the main pot — so that case names the hand's winner (the
/// biggest net winner) and reports the rest as money returned to the other
/// players, rather than falsely implying an equal split.
String? winnerBannerText(
  List<SeatView> seats,
  String Function(int) formatMoney,
) {
  final winners = seats.where((s) => s.wonAmount > 0).toList();
  if (winners.isEmpty) return null;

  // No leading minus even on a net-loss chop — this line reports who *won*,
  // and a "−" directly contradicts that.
  String net(int gain) => '${gain < 0 ? '' : '+'}${formatMoney(gain.abs())}';

  if (winners.length == 1) {
    final w = winners.first;
    // No hand label means nobody showed down: the pot was uncontested.
    if (w.handLabel == null) return '${w.name} won the pot ${net(w.wonNet)}';
    return '${w.name} wins ${net(w.wonNet)} with ${w.handLabel}';
  }
  if (winners.every((w) => w.wonIsChop)) {
    final parts = winners
        .map((w) => '${w.name} ${net(w.wonNet)}')
        .join('  ·  ');
    return 'Chop: $parts';
  }
  final sorted = [...winners]..sort((a, b) => b.wonNet.compareTo(a.wonNet));
  final primary = sorted.first;
  final withHand = primary.handLabel == null
      ? ''
      : ' with ${primary.handLabel}';
  final returned = sorted
      .skip(1)
      .map((w) => '${net(w.wonNet)} returned to ${w.name}')
      .join('  ·  ');
  return '${primary.name} wins ${net(primary.wonNet)}$withHand  ·  $returned';
}

/// The main game screen: felt table, seats, board, event log and controls.
///
/// A presentational View — it renders a [TableSnapshot] and reports intents via
/// callbacks. The [TableViewModel] supplies the snapshot and handles the
/// callbacks; this widget never touches a repository or provider.
class TableScreen extends StatefulWidget {
  const TableScreen({
    super.key,
    required this.snapshot,
    required this.isAllBots,
    required this.playerCount,
    required this.onAction,
    required this.onNewGame,
    required this.onNextHand,
    required this.onOpenSettings,
    required this.onOpenHistory,
    this.showBehavior = false,
    this.autoDeal = false,
    this.onToggleAutoDeal,
    this.onCoach,
    this.onOpenTournament,
    this.onOpenCareer,
    this.sidePanel,
    this.showOpponentRanges = false,
    this.readForSeat,
    this.humanName = 'You',
    this.isFinalTable = false,
    this.animateCardDeal = true,
    this.onChangePlayer,
    this.onBack,
    this.showHeader = true,
    this.onShowPreviousHand,
    this.showEndOfHandButtons = true,
    this.onDialogOpen,
    this.onDialogClose,
    this.onShowStackHistory,
    this.onOpenVariants,
    this.onDeclareStraddle,
    this.onForceBombPot,
    this.onSetRabbitHuntConsent,
  });

  final TableSnapshot snapshot;
  final bool isAllBots;
  final int playerCount;
  final bool animateCardDeal;

  /// Whether to show the title bar (game icon, "Texas Hold'em", player count,
  /// hand history). Off for a tournament table, whose own HUD sits in the
  /// same space and already carries the equivalent information.
  final bool showHeader;

  /// The human's display name, used where a read refers back to the hero (e.g.
  /// "⟨opponent⟩'s read of ⟨humanName⟩") instead of a bare "you".
  final String humanName;

  /// Whether this is the tournament's final table — dresses the felt
  /// distinctively (red felt, black rail) instead of the standard green.
  final bool isFinalTable;

  /// Whether to show each bot's behavior model (brain + style) on its seat.
  final bool showBehavior;
  final ValueChanged<GameAction> onAction;
  final VoidCallback onNewGame;
  final VoidCallback onNextHand;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenHistory;

  /// All-bots only: whether hands deal continuously until toggled off.
  final bool autoDeal;
  final ValueChanged<bool>? onToggleAutoDeal;

  /// Replaces the hand-log panel with a custom panel (tournament standings).
  /// Null keeps the default hand log.
  final Widget? sidePanel;

  /// Cash games only: tapping an opponent opens a read of their likely range.
  final bool showOpponentRanges;

  /// Returns the two-way read on a seat (by player id) for the hover HUD, or
  /// null when reads aren't kept / the seat is untracked.
  final SeatRead? Function(String seatId)? readForSeat;

  /// Opens the in-hand coach for the human seat. Null hides the coach icon.
  final VoidCallback? onCoach;

  /// Opens the tournament lobby. Null hides the trophy button (e.g. when the
  /// table is itself inside a tournament).
  final VoidCallback? onOpenTournament;

  /// Opens career winnings across every finished tournament. Null hides the
  /// button (e.g. when the table is itself inside a tournament — the
  /// tournament lobby's own appbar already has this).
  final VoidCallback? onOpenCareer;

  /// Opens the "change player" picker for a bot seat (by seat id). Cash games
  /// only — null hides the icon (e.g. in tournaments, where seats are the
  /// field you chose at the lobby).
  final ValueChanged<String>? onChangePlayer;

  /// Opens a seat's stack-vs-average-over-time chart (by seat id). Tournament
  /// only — null hides the icon on every seat (a cash game has no level
  /// progression or field average for the chart to show).
  final ValueChanged<String>? onShowStackHistory;

  /// Shows a replay of the hand the player just missed — the action bar
  /// resets for the next hand quickly enough that a player who looked away
  /// or was too slow to read the result can otherwise never see what
  /// happened. Null hides the button (no such record kept, e.g. a cash game
  /// without the tournament's per-hand chronicle).
  final VoidCallback? onShowPreviousHand;

  /// Freezes the human's shot clock while a modal this view opens (the
  /// opponent-range read) is on screen; [onDialogClose] resumes it. Null if
  /// the caller has no shot clock to freeze.
  final VoidCallback? onDialogOpen;
  final VoidCallback? onDialogClose;

  /// Whether "New Game"/"Deal Next Hand" appear once a hand ends. Off for a
  /// tournament table (see [ActionBar.showEndOfHandButtons]), which
  /// auto-advances on its own.
  final bool showEndOfHandButtons;

  /// Navigates back to the landing screen. Null hides the back arrow (e.g.
  /// inside a tournament, which has its own exit path).
  final VoidCallback? onBack;

  /// Opens the game-variants editor (bomb pots, straddles, 7-2, stand-up).
  /// Cash games only — null hides the button (tournaments don't carry cash
  /// table house rules).
  final VoidCallback? onOpenVariants;

  /// Declares (or withdraws) the human's wish to straddle next hand. Null, or
  /// [TableSnapshot.canDeclareStraddle] false, hides the checkbox.
  final ValueChanged<bool>? onDeclareStraddle;

  /// Forces the next hand to be a bomb pot. Null, or
  /// [TableSnapshot.canForceBombPot] false, hides the button.
  final VoidCallback? onForceBombPot;

  /// Records the human's opt-in to rabbit hunt *this hand* (see the rest of
  /// the board after folding, once the hand is over). Null, or
  /// [TableSnapshot.canRabbitHunt] false, hides the checkbox.
  final ValueChanged<bool>? onSetRabbitHuntConsent;

  @override
  State<TableScreen> createState() => _TableScreenState();
}

class _TableScreenState extends State<TableScreen> {
  /// The read currently hovered (rendered centered on the felt), or null.
  SeatRead? _hoverRead;
  String _hoverName = '';
  bool _hoverIsSelf = false;

  TableSnapshot get snapshot => widget.snapshot;
  bool get isAllBots => widget.isAllBots;
  int get playerCount => widget.playerCount;
  bool get showBehavior => widget.showBehavior;
  bool get autoDeal => widget.autoDeal;
  ValueChanged<bool>? get onToggleAutoDeal => widget.onToggleAutoDeal;
  Widget? get sidePanel => widget.sidePanel;
  bool get showOpponentRanges => widget.showOpponentRanges;
  SeatRead? Function(String seatId)? get readForSeat => widget.readForSeat;
  String get humanName => widget.humanName;
  bool get animateCardDeal => widget.animateCardDeal;
  VoidCallback? get onCoach => widget.onCoach;
  VoidCallback? get onOpenTournament => widget.onOpenTournament;
  VoidCallback? get onOpenCareer => widget.onOpenCareer;
  ValueChanged<String>? get onChangePlayer => widget.onChangePlayer;
  ValueChanged<String>? get onShowStackHistory => widget.onShowStackHistory;
  VoidCallback? get onBack => widget.onBack;
  ValueChanged<GameAction> get onAction => widget.onAction;
  VoidCallback get onNewGame => widget.onNewGame;
  VoidCallback get onNextHand => widget.onNextHand;
  VoidCallback? get onShowPreviousHand => widget.onShowPreviousHand;
  bool get showEndOfHandButtons => widget.showEndOfHandButtons;
  VoidCallback get onOpenSettings => widget.onOpenSettings;
  VoidCallback get onOpenHistory => widget.onOpenHistory;
  VoidCallback? get onOpenVariants => widget.onOpenVariants;
  ValueChanged<bool>? get onDeclareStraddle => widget.onDeclareStraddle;
  VoidCallback? get onForceBombPot => widget.onForceBombPot;
  ValueChanged<bool>? get onSetRabbitHuntConsent =>
      widget.onSetRabbitHuntConsent;

  void _onReadHover(SeatRead? read, String name, bool isSelf) {
    setState(() {
      _hoverRead = read;
      if (read != null) {
        _hoverName = name;
        _hoverIsSelf = isSelf;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (snapshot.seats.isEmpty) {
      return const TableLoadingView();
    }

    return Scaffold(
      // Darker than the header/side-log panels, on purpose — more contrast
      // between the table and what's around it than the single shared
      // surface colour gave, so the felt reads as the lit focal object.
      backgroundColor: AppTheme.tableBackdrop,
      body: SafeArea(
        child: Column(
          children: [
            if (widget.showHeader) _header(),
            if (_showVariantBar) _variantBar(),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _felt(context, snapshot.seats)),
                  sidePanel ?? _LogPanel(log: snapshot.log),
                ],
              ),
            ),
            ActionBar(
              snapshot: snapshot,
              onAction: onAction,
              onNewGame: onNewGame,
              onNextHand: onNextHand,
              onShowPreviousHand: onShowPreviousHand,
              showEndOfHandButtons: showEndOfHandButtons,
              scale: _chromeScale(snapshot.seats.length),
            ),
          ],
        ),
      ),
    );
  }

  bool get _showVariantBar =>
      snapshot.isBombPotHand ||
      (snapshot.canDeclareStraddle && onDeclareStraddle != null) ||
      (snapshot.canForceBombPot && onForceBombPot != null) ||
      snapshot.standUpSummary != null ||
      (snapshot.canRabbitHunt && onSetRabbitHuntConsent != null);

  /// A slim status/controls strip for whatever game variants are live right
  /// now — only rendered when there's actually something to show, so a table
  /// with every variant off looks exactly as it did before any of this
  /// existed.
  Widget _variantBar() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
    color: Colors.black12,
    child: Wrap(
      spacing: 16,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (snapshot.isBombPotHand)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.redAccent.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Text(
              'BOMB POT',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.5,
              ),
            ),
          ),
        if (snapshot.standUpSummary != null)
          Text(
            snapshot.standUpSummary!,
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
        if (snapshot.canDeclareStraddle && onDeclareStraddle != null)
          InkWell(
            onTap: () => onDeclareStraddle!(!snapshot.straddleDeclaredNextHand),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  value: snapshot.straddleDeclaredNextHand,
                  onChanged: (v) => onDeclareStraddle!(v ?? false),
                ),
                const Text(
                  'Straddle next hand',
                  style: TextStyle(fontSize: 13, color: Colors.white70),
                ),
              ],
            ),
          ),
        if (snapshot.canRabbitHunt && onSetRabbitHuntConsent != null)
          InkWell(
            onTap: () => onSetRabbitHuntConsent!(!snapshot.rabbitHuntConsented),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  value: snapshot.rabbitHuntConsented,
                  onChanged: (v) => onSetRabbitHuntConsent!(v ?? false),
                ),
                const Text(
                  'Rabbit hunt if I fold',
                  style: TextStyle(fontSize: 13, color: Colors.white70),
                ),
              ],
            ),
          ),
        if (snapshot.canForceBombPot && onForceBombPot != null)
          OutlinedButton(
            onPressed: onForceBombPot,
            child: const Text('Deal bomb pot next'),
          ),
      ],
    ),
  );

  Widget _header() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    color: AppTheme.surface,
    child: Row(
      children: [
        if (onBack != null)
          IconButton(
            tooltip: 'Back to home',
            icon: const Icon(Icons.arrow_back, color: Colors.white70),
            onPressed: onBack,
          ),
        const Icon(Icons.style, color: AppTheme.gold),
        const SizedBox(width: 10),
        const Text(
          "Texas Hold'em",
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.black26,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            isAllBots
                ? '$playerCount bots · evaluation'
                : '$playerCount players · client-only',
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
        ),
        if (isAllBots && onToggleAutoDeal != null) ...[
          const SizedBox(width: 12),
          const Text(
            'Auto-deal',
            style: TextStyle(fontSize: 13, color: Colors.white70),
          ),
          Switch(
            value: autoDeal,
            activeThumbColor: AppTheme.gold,
            onChanged: onToggleAutoDeal,
          ),
        ],
        const SizedBox(width: 8),
        IconButton(
          tooltip: 'Hand history',
          icon: const Icon(Icons.history, color: Colors.white70),
          onPressed: onOpenHistory,
        ),
        if (onOpenVariants != null)
          IconButton(
            tooltip: 'Game variants',
            icon: const Icon(Icons.casino, color: Colors.white70),
            onPressed: onOpenVariants,
          ),
      ],
    ),
  );

  /// A prominent "who won" banner shown above the board once the hand is over,
  /// so the result reads at a glance without scanning seats or the log. Null
  /// mid-hand or when there are no recorded winners.
  Widget? _winnerBanner(BuildContext context) {
    if (!snapshot.isHandOver) return null;
    final text = winnerBannerText(
      snapshot.seats,
      MoneyScope.of(context).format,
    );
    if (text == null) return null;
    return Align(
      alignment: const Alignment(0, -0.62),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
        decoration: BoxDecoration(
          color: AppTheme.gold,
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [
            BoxShadow(
              color: Colors.black54,
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.emoji_events, color: Colors.black, size: 18),
            const SizedBox(width: 8),
            Text(
              text,
              style: const TextStyle(
                color: Colors.black,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The felt with the community board centred and seats arranged around an
  /// ellipse — the human at the bottom, opponents filling the rest of the ring.
  /// Opens the likely-range read for a tapped opponent, built from the hero's
  /// cards, the board, and the opponent's this-hand action (see
  /// [OpponentRangeDialog]). No-op if the hero isn't holding cards.
  void _showOpponentRange(BuildContext context, SeatView seat) {
    final hero = snapshot.human?.holeCards;
    if (hero == null || hero.length < 2) return;
    widget.onDialogOpen?.call();
    showDialog<void>(
      context: context,
      builder: (_) => OpponentRangeDialog(
        opponentName: seat.name,
        heroHole: hero,
        board: snapshot.board,
        vpip: seat.vpip,
        preflopRaiseLevel: seat.preflopRaiseLevel,
        raisedPostflop: seat.raisedPostflop,
        position: _positionOf(seat),
      ),
    ).then((_) => widget.onDialogClose?.call());
  }

  /// Classifies a seat's position from the dealer button, to tighten an
  /// unraised/opening range (early is tightest, the blinds play wide + capped).
  RangePosition _positionOf(SeatView seat) {
    final seats = snapshot.seats;
    final n = seats.length;
    final btn = seats.indexWhere((s) => s.isButton);
    final idx = seats.indexWhere((s) => s.id == seat.id);
    if (n <= 3 || btn < 0 || idx < 0) return RangePosition.unknown;
    final afterBtn = (idx - btn) % n; // 1 = SB, 2 = BB, ...
    if (afterBtn == 1 || afterBtn == 2) return RangePosition.blinds;
    final beforeBtn = (btn - idx) % n; // 0 = button, 1 = cutoff, ...
    if (beforeBtn <= 1) return RangePosition.late;
    if (beforeBtn <= 3) return RangePosition.middle;
    return RangePosition.early;
  }

  Widget _felt(BuildContext context, List<SeatView> seats) {
    final winner = _winnerBanner(context);
    return Container(
      margin: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        // No fill or border here any more — the rail and the felt are both
        // painted by FeltTexture below, from one shape, so there's no
        // second rounded-rect geometry that could ever drift out of step
        // with it and leave a sliver of the scaffold showing at a corner.
        // This decoration exists only to give the drop shadow a shape.
        borderRadius: BorderRadius.circular(180),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: FeltTexture(
              isFinalTable: widget.isFinalTable,
              railWidth: widget.isFinalTable ? 22 : 14,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Stack(
              alignment: Alignment.center,
              children: [
                CommunityBoard(snapshot: snapshot),
                for (var i = 0; i < seats.length; i++)
                  Align(
                    alignment: _seatAlignment(i, seats.length),
                    // Seats sit at a fixed ellipse radius regardless of how many
                    // there are, so more seats means a smaller angular gap
                    // between adjacent centres — at 8-9 handed, cards at their
                    // natural size genuinely overlapped (and swallowed whichever
                    // neighbour's buttons ended up underneath). Scaling the
                    // whole card down as the count rises keeps every seat's
                    // footprint inside its own slice of the ellipse instead of
                    // spilling into the next one.
                    child: Transform.scale(
                      scale: _seatScale(seats.length),
                      child: PlayerSeat(
                        seat: seats[i],
                        compact: !seats[i].isHuman,
                        buttonPlacement: _buttonPlacement(i, seats.length),
                        showBehavior: showBehavior,
                        // Real denominations for this level, so a 100/100 table draws
                        // no 25 chips.
                        chipUnit: snapshot.chipUnit,
                        denominations: snapshot.denominations,
                        onCoach: seats[i].isHuman ? onCoach : null,
                        onTap:
                            (showOpponentRanges &&
                                !seats[i].isHuman &&
                                !seats[i].folded)
                            ? () => _showOpponentRange(context, seats[i])
                            : null,
                        animateCardDeal: animateCardDeal,
                        read: readForSeat == null
                            ? null
                            : () => readForSeat!(seats[i].id),
                        onReadHover: readForSeat == null ? null : _onReadHover,
                        // Between hands only — reseating a bot that's already
                        // committed chips to the current pot would hand it a fresh
                        // starting stack on top of what it's already wagered,
                        // conjuring chips out of nowhere.
                        onChangePlayer:
                            (onChangePlayer != null &&
                                !seats[i].isHuman &&
                                snapshot.isHandOver)
                            ? () => onChangePlayer!(seats[i].id)
                            : null,
                        onShowStackHistory: onShowStackHistory == null
                            ? null
                            : () => onShowStackHistory!(seats[i].id),
                      ),
                    ),
                  ),
                // One reads card, centered on the felt, for the hovered seat — no
                // per-seat floating that clips against the table edges.
                if (_hoverRead != null)
                  Align(
                    alignment: const Alignment(0, 0.05),
                    child: IgnorePointer(
                      child: PlayerReadCard(
                        name: _hoverName,
                        seatRead: _hoverRead!,
                        humanName: humanName,
                        selfView: _hoverIsSelf,
                      ),
                    ),
                  ),
                ?winner,
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Distributes seats evenly around an ellipse, seat 0 (the human) at the
  /// bottom centre and the rest going clockwise around the table.
  /// The biggest stack at the table — the reference every seat's chip graphic
  /// is scaled against, so the tallest stack on the felt is the chip leader.
  Alignment _seatAlignment(int index, int total) {
    final theta = math.pi / 2 + index * (2 * math.pi / total);
    // Pushed almost to the rail (was 0.95/0.96, then 0.98/0.99) to clear
    // room for the racetrack inlay between the seats and the board — cards
    // sit right at the rail's inner edge instead of crowding toward the
    // centre.
    final x = math.cos(theta);
    // A plain ellipse's y keeps changing noticeably all the way from the
    // pole to the equator, which on a *wide* table (x-radius much bigger
    // than y-radius) packs the left/right-side seats close together in
    // actual pixels — the table is short top-to-bottom, so that's exactly
    // where the real vertical room runs out first. Top/bottom-centre seats
    // are fine as-is (their spacing comes from x, which this doesn't touch).
    //
    // Reshaping y to `sign(sin θ)·|sin θ|^p` with p < 1 turns the curve into
    // a stadium rather than a true ellipse: it rises toward ±1 (and stays
    // there) over a *wider* swing of θ near the top/bottom, and only does
    // its actual climbing in a *narrower* swing near the sides — so two
    // adjacent seats that both land near a side pole are pushed further
    // apart in y than a true ellipse would ever place them, while a seat
    // already near the top/bottom barely moves (dy/dθ there is small either
    // way). A smooth function of angle, not a per-seat stagger — every seat
    // at a given θ always lands in the same place, there's no alternating
    // up/down between neighbours.
    const p = 0.6;
    final rawY = math.sin(theta);
    final y = rawY.sign * math.pow(rawY.abs(), p);
    return Alignment(x, y.clamp(-1.0, 1.0));
  }

  /// How much to shrink each seat's card so adjacent seats never overlap.
  ///
  /// [_seatAlignment]'s stadium-shaped seat ring already recovers most of
  /// the room that used to force a hard shrink at 7-9 handed — the seats
  /// that actually run short on space are specifically the ones wrapping
  /// around the left/right ends at 9-10 handed, so this only tapers there,
  /// and modestly (at most ~18% off that baseline). The flat 0.9 on top is
  /// a straight size preference, not a spacing fix — confirmed good at
  /// every seat count before this was added.
  double _seatScale(int total) {
    final base = total <= 8
        ? 1.1
        : total == 9
        ? 1.0
        : 0.9; // 10-handed
    return base * 0.9;
  }

  /// The same idea as [_seatScale], for the action bar's controls — much
  /// gentler, because these are tap targets rather than read-only cards and
  /// can't shrink as aggressively without hurting usability. Without this,
  /// the bar was the one fixed-size thing on a screen where every seat
  /// visibly adapts to how crowded the table is.
  double _chromeScale(int total) {
    if (total <= 6) return 1.0;
    if (total <= 8) return 0.95;
    return 0.90;
  }

  /// Which edge of the button seat's box the dealer button hugs — always the
  /// one facing the centre of the table. Bottom-row seats get it above, top-row
  /// below, and side seats on their inner side, so it clearly fronts one player.
  ButtonPlacement _buttonPlacement(int index, int total) {
    final theta = math.pi / 2 + index * (2 * math.pi / total);
    final dx = math.cos(theta);
    final dy = math.sin(theta);
    if (dy.abs() >= dx.abs()) {
      return dy > 0 ? ButtonPlacement.above : ButtonPlacement.below;
    }
    return dx > 0 ? ButtonPlacement.left : ButtonPlacement.right;
  }
}

class _LogPanel extends StatefulWidget {
  const _LogPanel({required this.log});

  final List<String> log;

  @override
  State<_LogPanel> createState() => _LogPanelState();
}

class _LogPanelState extends State<_LogPanel> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Show the whole log (no arbitrary cap that leaves the panel half-empty),
    // and after layout keep it pinned to the newest line at the bottom so the
    // box fills top-to-bottom with the latest action always in view.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_controller.hasClients) {
        _controller.jumpTo(_controller.position.maxScrollExtent);
      }
    });
    return Container(
      width: 240,
      margin: const EdgeInsets.only(right: 16, top: 16, bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black26,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'HAND LOG',
            style: TextStyle(
              color: Colors.white54,
              fontSize: 12,
              letterSpacing: 2,
              fontWeight: FontWeight.bold,
            ),
          ),
          const Divider(color: Colors.white12),
          Expanded(
            child: ListView(
              controller: _controller,
              children: [
                for (final line in widget.log)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      line,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Colors.white70,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
