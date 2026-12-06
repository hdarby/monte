import 'package:flutter/material.dart';

import 'package:monte/core/domain/ai/player_read.dart';
import 'package:monte/core/domain/engine/card.dart' as poker;
import 'package:monte/core/presentation/player_kind_color.dart';
import 'package:monte/core/presentation/widgets/chip_stack_view.dart';
import 'package:monte/features/table/domain/table_snapshot.dart';
import 'package:monte/core/theme/app_theme.dart';
import 'package:monte/core/presentation/money_format.dart';
import 'package:monte/features/table/presentation/widgets/dealer_button.dart';
import 'package:monte/features/table/presentation/widgets/playing_card_widget.dart';
import 'package:monte/features/table/presentation/widgets/stand_up_badge.dart';

/// Where the dealer button sits relative to a seat box. Always the edge facing
/// the centre of the table, so the button unambiguously fronts one player.
enum ButtonPlacement { none, above, below, left, right }

/// One player's seat: name, stack, hole cards and live status.
class PlayerSeat extends StatefulWidget {
  const PlayerSeat({
    super.key,
    required this.seat,
    this.compact = false,
    this.buttonPlacement = ButtonPlacement.none,
    this.showBehavior = false,
    this.showChips = true,
    this.chipUnit = 1,
    this.denominations = const [1, 5, 25, 100, 500, 1000, 5000, 25000],
    this.onCoach,
    this.onTap,
    this.read,
    this.onReadHover,
    this.animateCardDeal = true,
    this.onChangePlayer,
    this.onShowStackHistory,
  });

  final SeatView seat;
  final bool compact;
  final bool animateCardDeal;

  /// Tapped to open the in-hand coach. Only shown on the human seat.
  final VoidCallback? onCoach;

  /// Tapped to open the "change player" picker for this seat. Only offered on
  /// bot seats — the human can't reassign their own seat.
  final VoidCallback? onChangePlayer;

  /// Tapped to open this seat's stack-vs-average-over-time chart. Offered on
  /// every seat (tournament only — a cash game has no "average stack" or
  /// level progression for the chart to show); null hides the button.
  final VoidCallback? onShowStackHistory;

  /// Tapped anywhere on the seat box (used for the opponent range read). Null
  /// disables the tap (e.g. the human's own seat, or in tournaments).
  final VoidCallback? onTap;

  /// Supplies the two-way read on this seat's player (for the centered HUD), or
  /// null to disable hover reads on this seat.
  final SeatRead? Function()? read;

  /// Called when the pointer enters this seat with its read (the player's name
  /// and whether it's the human's own seat), and with null on exit. The parent
  /// renders the single centered card.
  final void Function(SeatRead? read, String name, bool isSelf)? onReadHover;

  /// Which edge of this box the dealer button hugs. Only honoured when this
  /// seat actually has the button ([SeatView.isButton]).
  final ButtonPlacement buttonPlacement;

  /// Whether to show this seat's behavior model badge ([SeatView.behavior]).
  final bool showBehavior;

  /// Whether to draw the side-on chip stack above the numbers.
  final bool showChips;

  /// The smallest chip in play, so no seat draws a denomination that isn't on
  /// the table at this level.
  final int chipUnit;

  /// The denominations in play, ascending.
  final List<int> denominations;

  @override
  State<PlayerSeat> createState() => _PlayerSeatState();
}

class _PlayerSeatState extends State<PlayerSeat> {
  /// A small drop shadow for the numeric text drawn directly on the felt/card
  /// background (stacks, BB counts, bet/won tags) — seats shrink as the table
  /// fills up (see `_seatScale`), and the smaller a number gets the more a
  /// flat colour-on-colour render starts to disappear against whatever's
  /// behind it. A shadow buys back contrast without going back to a bigger,
  /// more crowded font.
  static const _numberShadow = [
    Shadow(color: Colors.black87, blurRadius: 2, offset: Offset(0, 1)),
  ];

  /// A black drop shadow does nothing for readability under text that's
  /// already black (the WON/CHOP banner, a raise-level-1 BET/CALL tag) — it
  /// just muddies the glyph edges. Only light text (white, gold) actually
  /// benefits from it.
  static List<Shadow>? _shadowFor(Color fg) =>
      fg.computeLuminance() > 0.5 ? _numberShadow : null;

  SeatView get seat => widget.seat;
  bool get compact => widget.compact;
  VoidCallback? get onCoach => widget.onCoach;
  VoidCallback? get onChangePlayer => widget.onChangePlayer;
  VoidCallback? get onShowStackHistory => widget.onShowStackHistory;
  VoidCallback? get onTap => widget.onTap;
  ButtonPlacement get buttonPlacement => widget.buttonPlacement;
  bool get showBehavior => widget.showBehavior;
  bool get showChips => widget.showChips;
  int get chipUnit => widget.chipUnit;
  List<int> get denominations => widget.denominations;

  /// One hole-card's width; the seat's whole footprint is derived from this so
  /// the box stays a fixed size regardless of name/badge/status text length.
  double get _cardWidth => compact ? 34.0 : 60.0;

  /// The seat's content width: two cards plus the gap between them. Names,
  /// badges and status tags are all bounded to this so they can't widen the box
  /// and make neighbouring seats overlap.
  double get _contentWidth => _cardWidth * 2 + 4;

  @override
  Widget build(BuildContext context) {
    final highlight = seat.isCurrent;
    final money = MoneyScope.of(context);

    // A dead (folded) hand fades back so it's obviously out of play.
    Widget box = AnimatedOpacity(
      duration: const Duration(milliseconds: 250),
      opacity: seat.folded ? 0.4 : 1,
      child: _seat(highlight, money),
    );
    if (onTap != null) {
      box = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: box,
      );
    }

    final showButton = seat.isButton && buttonPlacement != ButtonPlacement.none;
    final showCoach = seat.isHuman && onCoach != null;
    final showChangePlayer = !seat.isHuman && onChangePlayer != null;
    final showStackHistory = onShowStackHistory != null;
    final showStandUp = seat.onStandUpHook;
    final content =
        (!showButton &&
            !showCoach &&
            !showChangePlayer &&
            !showStackHistory &&
            !showStandUp)
        ? box
        // Overlays straddle the box edges (clipped none) so they read as attached.
        : Stack(
            clipBehavior: Clip.none,
            children: [
              box,
              if (showButton) _button(),
              if (showCoach) _coachIcon(),
              if (showChangePlayer) _changePlayerIcon(),
              if (showStackHistory) _stackHistoryIcon(),
              if (showStandUp) _standUpBadge(),
            ],
          );
    return _withReadHover(content);
  }

  /// Wraps the seat so hovering reports this seat's read (and name) up to the
  /// parent, which renders one centered reads card on the felt. No-op when no
  /// read is available. Centering avoids the per-seat clipping at the table edge.
  Widget _withReadHover(Widget content) {
    if (widget.read == null || widget.onReadHover == null) return content;
    return MouseRegion(
      onEnter: (_) =>
          widget.onReadHover!(widget.read!(), seat.name, seat.isHuman),
      onExit: (_) => widget.onReadHover!(null, seat.name, seat.isHuman),
      child: content,
    );
  }

  /// A small "?" coach button pinned just inside the seat's top-right corner.
  ///
  /// Inset, not a negative overhang: seats sit close together around the
  /// felt (closest at 8-9 handed — see `_seatScale`), and a corner hanging
  /// outside this card's own bounds gets painted over by the *next* seat
  /// clockwise (later in the per-seat paint order), silently eating taps
  /// meant for this button — the same bug already fixed once for
  /// [_stackHistoryIcon]/the stand-up badge, just on the unfixed top corner.
  Widget _coachIcon() => Positioned(
    top: 2,
    right: 2,
    child: Material(
      color: AppTheme.gold,
      shape: const CircleBorder(),
      elevation: 2,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onCoach,
        child: const Padding(
          padding: EdgeInsets.all(4),
          child: Icon(Icons.school, size: 16, color: Colors.black),
        ),
      ),
    ),
  );

  /// A small "swap" button pinned just inside the seat's top-left corner,
  /// opening the pro/amateur picker to reseat this bot with a different
  /// named player.
  ///
  /// Inset, not a negative overhang — see [_coachIcon]'s doc: this was the
  /// actual reported bug (unreachable for a left/right-edge seat, covered by
  /// the next seat clockwise), fixed the same way as [_stackHistoryIcon].
  Widget _changePlayerIcon() => Positioned(
    top: 2,
    left: 2,
    child: Material(
      color: AppTheme.surface,
      shape: const CircleBorder(),
      elevation: 2,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onChangePlayer,
        child: const Padding(
          padding: EdgeInsets.all(4),
          child: Icon(Icons.swap_horiz, size: 16, color: AppTheme.gold),
        ),
      ),
    ),
  );

  /// A small "chart" button pinned just inside the seat's bottom-right
  /// corner, opening this seat's stack-vs-average-over-time chart.
  ///
  /// Unlike the coach/change-player icons, this one must stay fully inside
  /// the seat's own box rather than straddling the edge (the usual
  /// `-10`/`-10` treatment): seats sit close together around the felt, and a
  /// corner hanging outside this card's bounds painted over the *next*
  /// seat's card in z-order, silently eating taps meant for that seat's own
  /// buttons underneath it. Inset, not negative.
  Widget _stackHistoryIcon() => Positioned(
    bottom: 2,
    right: 2,
    child: Material(
      color: AppTheme.surface,
      shape: const CircleBorder(),
      elevation: 2,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onShowStackHistory,
        child: const Padding(
          padding: EdgeInsets.all(4),
          child: Icon(Icons.show_chart, size: 16, color: AppTheme.gold),
        ),
      ),
    ),
  );

  /// A small triangular marker for a seat still on the hook in the stand-up
  /// side game. Bottom-left, inset (not straddling the edge like the coach/
  /// change-player icons) for the same reason as [_stackHistoryIcon]: a
  /// corner hanging outside the seat's own bounds paints over the *next*
  /// seat and can eat taps meant for it. Purely informational — no tap
  /// handler, like the dealer button itself.
  Widget _standUpBadge() => Positioned(
    bottom: 2,
    left: 2,
    child: StandUpBadge(size: compact ? 20 : 24),
  );

  Widget _button() {
    final button = DealerButton(size: compact ? 26 : 30);
    // Above/below seats clear the hole cards entirely (the disc sits on the felt
    // between the player and the board); side seats tuck just off the inner
    // edge, where there are no cards to hide behind.
    const edge = -34.0;
    const side = -18.0;
    switch (buttonPlacement) {
      case ButtonPlacement.above:
        return Positioned(
          top: edge,
          left: 0,
          right: 0,
          child: Center(child: button),
        );
      case ButtonPlacement.below:
        return Positioned(
          bottom: edge,
          left: 0,
          right: 0,
          child: Center(child: button),
        );
      case ButtonPlacement.left:
        return Positioned(
          left: side,
          top: 0,
          bottom: 0,
          child: Center(child: button),
        );
      case ButtonPlacement.right:
        return Positioned(
          right: side,
          top: 0,
          bottom: 0,
          child: Center(child: button),
        );
      case ButtonPlacement.none:
        return const SizedBox.shrink();
    }
  }

  Widget _seat(bool highlight, MoneyFormat money) {
    // The box shrink-wraps its widest child — the two hole cards. Names, badges
    // and status tags are each bounded to [_contentWidth], so none of them can
    // grow the box past the cards and overlap the next seat.
    final ms = _moneyStatus(money);
    // A bet/won amount can be far too long for the small compact tag, so on the
    // bot seats we render it over the card footprint — maximum room, so it rarely
    // has to shrink. The human keeps their live cards; their amount renders in
    // the tag below.
    //
    // While the cards are face down (backs carry no information) the banner fully
    // covers them; once they're revealed at showdown it becomes a translucent
    // strip so the actual hand stays readable underneath.
    final botMoney = ms != null && !seat.isHuman;
    final revealed = seat.holeCards != null;
    final Widget cardsChild = botMoney
        ? (revealed ? _revealedCardsWithMoney(ms) : _moneyBanner(ms))
        : _cards();
    // Pro / rec / human colour coding, from the same source as the tournament
    // standings. Layered *under* the acting-player highlight so whose turn it is
    // still reads first; the kind tint is identity, the gold is urgency.
    final kind = seat.kind;
    final tint = kind?.tint(generated: seat.generated, strength: 1.15);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: seat.isNewToTable
            ? Colors.white.withValues(alpha: 0.22)
            : (highlight
                  ? AppTheme.gold.withValues(alpha: 0.18)
                  : (tint ?? Colors.black26)),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: seat.isNewToTable
              ? Colors.white.withValues(alpha: 0.6)
              : (highlight
                    ? AppTheme.gold
                    : (kind == null
                          ? Colors.white10
                          : kind.accent.withValues(
                              alpha: seat.generated ? 0.3 : 0.5,
                            ))),
          width: highlight ? 2 : 1,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          cardsChild,
          const SizedBox(height: 6),
          _name(),
          if (showBehavior && seat.behavior != null) _behaviorBadge(),
          // Chips, drawn side-on. The numbers stay right below — this is
          // flavour and at-a-glance stack depth, not a replacement for them.
          if (showChips && seat.stack > 0) ...[
            const SizedBox(height: 4),
            ChipStackView(
              amount: seat.stack,
              denominations: denominations,
              minDenomination: chipUnit,
              maxHeight: compact ? 22 : 32,
              // `maxWidth` is the real width budget (`_contentWidth`) — the
              // view only compresses columns into overlap once it actually
              // needs to, so most stacks show every chip at full size and
              // only a 7-column monster pays for it in overlap. That's what
              // lets the chip itself be this much bigger than a layout that
              // had to hold seven full-width columns at once.
              maxWidth: _contentWidth,
              chipWidth: compact ? 14 : 20,
              chipHeight: compact ? 3.0 : 3.8,
            ),
          ],
          const SizedBox(height: 2),
          Text(
            money.format(seat.stack),
            style: TextStyle(
              color: AppTheme.gold,
              fontSize: compact ? 12 : 14,
              fontWeight: FontWeight.w500,
              shadows: _numberShadow,
            ),
          ),
          // The stack in the *other* unit, so both chips and big blinds are
          // always visible at a glance (BB is what actually drives decisions).
          if (money.bigBlind > 0)
            Text(
              money.showBigBlinds
                  ? '\$${seat.stack}'
                  : '${(seat.stack / money.bigBlind).round()} BB',
              style: TextStyle(
                color: Colors.white54,
                fontSize: compact ? 9 : 10,
                fontWeight: FontWeight.w400,
                shadows: _numberShadow,
              ),
            ),
          _statusLine(money, suppressMoney: botMoney),
        ],
      ),
    );
  }

  /// The player's name, scaled to fit the seat width without ellipsis. If the
  /// full name is too wide even at the base size, it collapses to a first
  /// initial + last name ("Jonathan Little" → "J. Little"); [FittedBox] then
  /// shrinks whatever remains just enough to fit, so a name is never truncated.
  Widget _name() {
    final base = compact ? 13.0 : 15.0;
    return SizedBox(
      width: _contentWidth,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.center,
        child: Text(
          _displayName(base),
          maxLines: 1,
          softWrap: false,
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: base),
        ),
      ),
    );
  }

  /// Full name if it fits at [fontSize]; otherwise "F. Lastname".
  String _displayName(double fontSize) {
    final full = seat.name.trim();
    if (_fits(full, fontSize)) return full;
    final parts = full.split(RegExp(r'\s+'));
    if (parts.length >= 2 && parts.first.isNotEmpty) {
      return '${parts.first[0]}. ${parts.last}';
    }
    return full;
  }

  /// Whether [text] fits within [_contentWidth] at [fontSize] on one line.
  bool _fits(String text, double fontSize) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    return tp.width <= _contentWidth;
  }

  /// The bet / won status as a `(text, bg, fg)` triple, or null when the seat
  /// has no monetary state to show. Shared by the over-card banner (bots) and
  /// the tag below (human) so both read the same colours and wording.
  ({String text, Color bg, Color fg})? _moneyStatus(MoneyFormat money) {
    if (seat.wonAmount > 0) {
      // The net figure, matching the winner banner — showing the pot here and
      // the gain there would put two different numbers for the same hand on
      // screen at once. No leading minus even on a net-loss chop — the badge
      // already says WON/CHOP, and a "−" right after that reads as a
      // contradiction.
      final gain = seat.wonNet;
      return (
        text:
            '${seat.wonIsChop ? 'CHOP' : 'WON'} '
            '${gain < 0 ? '' : '+'}${money.format(gain.abs())}',
        bg: AppTheme.gold,
        fg: Colors.black,
      );
    }
    if (seat.currentBet > 0) {
      // Escalate the colour with the raise level: blinds/limps stay neutral, the
      // initial raise is yellow, a 3-bet orange, a 4-bet+ red. A call takes the
      // colour of the level it called.
      final bg = switch (seat.raiseLevel) {
        >= 3 => AppTheme.alarmRed,
        2 => AppTheme.warnOrange,
        1 => AppTheme.betYellow,
        _ => AppTheme.feltEdge,
      };
      final fg = seat.raiseLevel == 1 ? Colors.black : Colors.white;
      // raiseLevel 0 with a non-call wager is never a voluntary first bet —
      // the engine always stamps a real bet/raise/aggressive-all-in with
      // raiseLevel >= 1 (see `PokerGame._applyRaiseTo`/`_applyAllIn`, which
      // increment `raiseCountThisRound` before recording it). The only wager
      // that can sit at level 0 is a forced blind post nobody has acted on
      // yet, so this combination is unambiguous without needing to also know
      // the street.
      final verb = seat.wagerIsCall
          ? 'CALL'
          : seat.raiseLevel == 0
          ? 'BLIND'
          : 'BET';
      return (text: '$verb ${money.format(seat.currentBet)}', bg: bg, fg: fg);
    }
    return null;
  }

  /// A bet/won amount painted across the whole card footprint, giving even long
  /// amounts room to render large; [FittedBox] shrinks only if truly necessary.
  Widget _moneyBanner(({String text, Color bg, Color fg}) ms) => Container(
    width: _contentWidth,
    height: _cardWidth * 1.4,
    alignment: Alignment.center,
    padding: const EdgeInsets.symmetric(horizontal: 6),
    decoration: BoxDecoration(
      color: ms.bg,
      borderRadius: BorderRadius.circular(8),
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        ms.text,
        maxLines: 1,
        softWrap: false,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: ms.fg,
          fontSize: 16,
          fontWeight: FontWeight.bold,
          shadows: _shadowFor(ms.fg),
        ),
      ),
    ),
  );

  /// Revealed hole cards with the bet/won amount as a translucent strip across
  /// their lower third, so the hand stays readable underneath at showdown (the
  /// top corners — where the rank and suit sit — stay clear).
  Widget _revealedCardsWithMoney(({String text, Color bg, Color fg}) ms) =>
      Stack(
        alignment: Alignment.bottomCenter,
        children: [
          _cards(),
          Container(
            width: _contentWidth,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: ms.bg.withValues(alpha: 0.8),
              borderRadius: BorderRadius.circular(6),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                ms.text,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  color: ms.fg,
                  fontSize: compact ? 11 : 13,
                  fontWeight: FontWeight.bold,
                  shadows: _shadowFor(ms.fg),
                ),
              ),
            ),
          ),
        ],
      );

  /// Orders a 4-card Omaha hand so suited cards sit together, ready to be
  /// paired into the same stacked column by [_cards] — e.g. a double-suited
  /// AhAcKhKc reads as its two flush draws, not an arbitrary deal order.
  ///
  /// Suits are ordered by group size (a suited pair before two lone offsuit
  /// cards), ties and within-group order broken by rank descending, so the
  /// strongest/most connected pair lands in the first column and a rainbow
  /// hand still reads high-to-low.
  static List<poker.Card> _groupedForDisplay(List<poker.Card> cards) {
    if (cards.length != 4) return cards;
    final bySuit = <poker.Suit, List<poker.Card>>{};
    for (final c in cards) {
      (bySuit[c.suit] ??= []).add(c);
    }
    final groups = bySuit.values.toList()
      ..forEach((g) => g.sort((a, b) => b.rank.value - a.rank.value))
      ..sort((a, b) {
        final bySize = b.length.compareTo(a.length);
        return bySize != 0 ? bySize : b.first.rank.value - a.first.rank.value;
      });
    return [for (final g in groups) ...g];
  }

  Widget _cards() {
    final faceDown = seat.holeCards == null;
    final rawCards = seat.holeCards ?? const [];
    final cards = faceDown ? rawCards : _groupedForDisplay(rawCards);
    final count = cards.isEmpty ? 2 : cards.length;
    if (count <= 2) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; i++) ...[
            PlayingCardWidget(
              card: faceDown ? null : (i < cards.length ? cards[i] : null),
              faceDown: faceDown,
              width: _cardWidth,
            ),
            if (i < count - 1) const SizedBox(width: 4),
          ],
        ],
      );
    }
    // Omaha's 4 cards: two columns of two, each a vertical stack rather than
    // 4 cards shrunk down side by side — the earlier layout scaled cards to
    // roughly half width to fit, which made every index too small to read at
    // a glance. Stacking keeps cards at the seat's normal (Hold'em) size; the
    // back card of each column peeks out just enough to show it exists,
    // while the front one — the higher-ranked of the pair, after
    // [_groupedForDisplay]'s descending sort within each suit group — stays
    // fully visible.
    // The top-left index (rank stacked over suit, see PlayingCardWidget._index)
    // runs from about 0.08x down to 0.58x of a card's height, so the peek has
    // to clear that whole span — anything less and the front card's top edge
    // slices through the suit glyph, leaving only the rank visible.
    const peek = 0.5; // fraction of a card's height the back card peeks above
    final height = _cardWidth * 1.4;
    Widget column(int front, int back) => SizedBox(
      width: _cardWidth,
      height: height * (1 + peek),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          PlayingCardWidget(
            card: back < cards.length ? cards[back] : null,
            faceDown: faceDown,
            width: _cardWidth,
          ),
          Positioned(
            top: height * peek,
            child: PlayingCardWidget(
              card: front < cards.length ? cards[front] : null,
              faceDown: faceDown,
              width: _cardWidth,
            ),
          ),
        ],
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        column(0, 1),
        const SizedBox(width: 4),
        column(2, 3),
      ],
    );
  }

  /// A small muted badge naming the bot's behavior model (brain + style),
  /// bounded to the seat width and ellipsised if a label is unusually long.
  Widget _behaviorBadge() => Container(
    margin: const EdgeInsets.only(top: 3),
    constraints: BoxConstraints(maxWidth: _contentWidth),
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.3),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: AppTheme.gold.withValues(alpha: 0.35)),
    ),
    child: Text(
      seat.behavior!,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: AppTheme.gold.withValues(alpha: 0.85),
        fontSize: compact ? 9.5 : 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.3,
      ),
    ),
  );

  /// The tag beneath the stack. When [suppressMoney] is set the bet/won amount
  /// is already shown as the over-card banner, so this only carries the
  /// remaining states (folded / all-in / made-hand label).
  Widget _statusLine(MoneyFormat money, {bool suppressMoney = false}) {
    final ms = suppressMoney ? null : _moneyStatus(money);
    // Won takes priority over everything else at showdown.
    if (ms != null && seat.wonAmount > 0) return _tag(ms.text, ms.bg, ms.fg);
    if (seat.folded) return _tag('FOLDED', Colors.white24, Colors.white);
    if (seat.allIn) return _tag('ALL-IN', AppTheme.chip, Colors.white);
    if (seat.handLabel != null) {
      return _tag(seat.handLabel!.toUpperCase(), Colors.white12, Colors.white);
    }
    if (ms != null) return _tag(ms.text, ms.bg, ms.fg);
    return const SizedBox(height: 22);
  }

  Widget _tag(String text, Color bg, Color fg) => Container(
    margin: const EdgeInsets.only(top: 4),
    constraints: BoxConstraints(maxWidth: _contentWidth),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(8),
    ),
    // Scale the text down to fit rather than ellipsising it, so amounts stay
    // fully legible even in the narrow compact seats.
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          color: fg,
          fontSize: 11,
          fontWeight: FontWeight.bold,
          shadows: _shadowFor(fg),
        ),
      ),
    ),
  );
}
