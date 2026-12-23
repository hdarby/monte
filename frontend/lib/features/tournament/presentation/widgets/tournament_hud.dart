import 'package:material_ui/material_ui.dart';
import 'package:monte/core/util/format.dart';
import 'package:monte/features/tournament/domain/tournament_snapshot.dart';
import 'package:monte/features/tournament/presentation/widgets/hud_detail_dialogs.dart';

/// How many more bustouts until the payout for whoever's left next steps up
/// from the current tier, and what that next amount is — or null once
/// already in the money if there's no higher tier left (heads-up has nowhere
/// further to jump but 1st, which only resolves on the very last hand).
///
/// Pure (no `BuildContext`/widget) so it's unit-testable directly. Only
/// meaningful once [playersLeft] is already paid — reaching the money at all
/// is a different, already-surfaced event (the HUD's "Next" chip pre-ITM).
({int bustsUntilJump, int newAmount})? nextPayJump(
  List<int> payouts,
  int playersLeft,
) {
  if (payouts.isEmpty || playersLeft < 1 || playersLeft > payouts.length) {
    return null;
  }
  // Whoever busts next finishes in `playersLeft`th place.
  final current = payouts[playersLeft - 1];
  for (var place = playersLeft - 1; place >= 1; place--) {
    final amount = payouts[place - 1];
    if (amount > current) {
      return (bustsUntilJump: playersLeft - place, newAmount: amount);
    }
  }
  return null;
}

/// A compact banner showing the tournament state. Every stat is tappable and
/// opens a popup with more detail (see `hud_detail_dialogs.dart`) — e.g. the
/// level chip shows the full blind ladder with the active level highlighted.
class TournamentHud extends StatelessWidget {
  const TournamentHud({
    super.key,
    required this.tour,
    required this.standings,
    required this.humanName,
  });

  final TournamentSnapshot tour;
  final String humanName;

  /// Builds a window of standings around the human on demand — the field can
  /// be thousands of players, so the HUD only materialises them (and only the
  /// neighbourhood around the human) when a popup is opened.
  final List<StandingRow> Function() standings;

  @override
  Widget build(BuildContext context) {
    final ante = tour.ante > 0 ? '+${tour.ante}' : '';
    // Before the money, "Nth = bubble" only restated the place already shown
    // beside it. What a player actually needs to know is how far off a cash is
    // and what it is worth, so name the last paid place and its prize.
    final minCash = tour.payouts.isEmpty ? 0 : tour.payouts.last;
    final nextPay = tour.nextPayoutAmount > 0
        ? '${ordinal(tour.nextPayoutPlace)} \$${tour.nextPayoutAmount}'
        : 'none until ${ordinal(tour.paidPlaces)} (\$$minCash)';
    // Once paid, the question changes from "when's my first cash" (above) to
    // "when does my payout next step up" — previously only answerable by
    // scrolling the full Payouts dialog looking for where the dollar figure
    // changes.
    final jump = tour.inMoney
        ? nextPayJump(tour.payouts, tour.playersLeft)
        : null;

    return Material(
      color: Colors.black.withValues(alpha: 0.72),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: DefaultTextStyle(
          style: const TextStyle(color: Colors.white, fontSize: 12),
          // Six tappable chips plus the hand-clock text overflowed a plain
          // Row on a normal-width screen — the last child (the hand counter)
          // was simply clipped off past the edge with nothing to indicate it.
          // Scrolling guarantees everything stays reachable. The level clock
          // itself moved out of here entirely (see LevelClockBadge, now next
          // to the pause button) — it was too easy to miss buried in this
          // scrollable row alongside six other chips.
          //
          // Centered when it fits (the usual case, now that the top bar has
          // real room either side): the `ConstrainedBox(minWidth: ...)` makes
          // the scroll view's content at least as wide as the viewport, so
          // `Center` has room to center the row rather than pinning it to the
          // scroll origin. Falls back to plain left-aligned scrolling the
          // moment the chips are actually wider than the bar.
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _HudChip(
                        label: 'L${tour.level}',
                        value: '${tour.smallBlind}/${tour.bigBlind}$ante',
                        detail: () => BlindStructureDialog(tour: tour),
                      ),
                      _HudChip(
                        label: 'Left',
                        value: '${tour.playersLeft}/${tour.entrants}',
                        detail: () => FieldDialog(tour: tour),
                      ),
                      _HudChip(
                        label: 'Avg',
                        value: '${tour.averageStack}',
                        detail: () => StacksDialog(tour: tour),
                      ),
                      _HudChip(
                        label: humanName,
                        value:
                            '${tour.yourChips} · ${ordinal(tour.yourPlace)}'
                            '${tour.yourTable > 0 ? " · T${tour.yourTable}" : ""}',
                        detail: () => YourStandingDialog(
                          tour: tour,
                          standings: standings(),
                        ),
                      ),
                      _HudChip(
                        label: 'Pool',
                        value: '\$${tour.prizePool}',
                        detail: () => PayoutsDialog(tour: tour),
                      ),
                      _HudChip(
                        label: tour.inMoney ? 'ITM' : 'Next',
                        value: nextPay,
                        detail: () => PayoutsDialog(tour: tour),
                      ),
                      if (tour.inMoney)
                        _HudChip(
                          label: 'Jump',
                          value: jump != null
                              ? '${jump.bustsUntilJump} '
                                    '${jump.bustsUntilJump == 1 ? 'bust' : 'busts'} '
                                    '→ \$${jump.newAmount}'
                              : 'none left',
                          detail: () => PayoutsDialog(tour: tour),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One tappable label/value stat in the HUD, opening [detail] when pressed.
class _HudChip extends StatelessWidget {
  const _HudChip({
    required this.label,
    required this.value,
    required this.detail,
  });

  final String label;
  final String value;
  final Widget Function() detail;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(6),
    onTap: () => showDialog<void>(context: context, builder: (_) => detail()),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(color: Colors.white54, fontSize: 10),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(width: 2),
              const Icon(Icons.info_outline, size: 10, color: Colors.white38),
            ],
          ),
        ],
      ),
    ),
  );
}
