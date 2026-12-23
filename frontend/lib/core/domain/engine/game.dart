import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'package:monte/core/domain/engine/game_type.dart';
import 'package:monte/core/domain/engine/hand_evaluator.dart';
import 'package:monte/core/domain/engine/player.dart';

export 'package:monte/core/domain/engine/game_type.dart';

/// The streets of a Texas Hold'em hand.
enum BettingRound {
  preflop('Pre-Flop'),
  flop('Flop'),
  turn('Turn'),
  river('River'),
  showdown('Showdown'),
  handComplete('Hand Complete');

  const BettingRound(this.label);
  final String label;
}

/// The outcome for one player at showdown / hand end.
class HandResult {
  HandResult({
    required this.player,
    required this.amountWon,
    this.handValue,
    this.isSplit = false,
    this.uncalledReturn = 0,
  });

  final Player player;
  final int amountWon;

  /// Null when the player won uncontested (everyone else folded).
  final HandValue? handValue;

  /// True when this win was a *split* pot — tied with another player of equal
  /// hand strength (a chop).
  final bool isSplit;

  /// The part of [amountWon] that is the player's own over-bet coming back
  /// because an all-in opponent couldn't match it — not chips won from anyone.
  /// Their genuine winnings from opponents are [netWon].
  final int uncalledReturn;

  /// Chips actually won from opponents this hand (excludes a returned uncalled
  /// bet). Zero when the player only got their own uncalled money back.
  int get netWon => amountWon - uncalledReturn;

  /// What the player actually **made** on the hand: everything they took out of
  /// the pot, less everything they put in. Exactly the change in their stack.
  ///
  /// [amountWon] is the pot they collected, most of which is usually their own
  /// money coming back — winning a 200 pot after betting 100 into it is a gain
  /// of 100, not 200. This is the number to show a player, since it is the one
  /// they can check against their own stack.
  ///
  /// Can be zero or negative: a player who wins a chop, or takes a side pot
  /// while losing the main, can collect chips and still be down on the hand.
  int get netGain => amountWon - player.totalContributed;
}

/// A self-contained No-Limit Texas Hold'em hand engine.
///
/// The engine is *pure* and synchronous: callers drive it by inspecting
/// [currentPlayer] and calling [applyAction]. It knows nothing about UI,
/// networking, or bots — which is what lets the same engine run client-side
/// today and (re-validated) server-side later.
class PokerGame {
  PokerGame({
    required this.players,
    this.smallBlind = 5,
    this.bigBlind = 10,
    this.ante = 0,
    this.chipUnit = 1,
    this.rotateButton = true,
    this.gameType = GameType.holdem,
    Deck? deck,
  }) : assert(chipUnit >= 1),
       _deck = deck ?? Deck();

  final List<Player> players;
  final int smallBlind;
  final int bigBlind;

  /// Which variant this hand is — Hold'em or Pot-Limit Omaha. Governs hole
  /// card count, showdown evaluation (free best-5-of-7 vs Omaha's exactly-2-
  /// from-hole), and the betting cap (no-limit vs pot-limit).
  ///
  /// Mutable, not a per-game constant: a single [PokerGame] instance is
  /// reused hand after hand (see `startHand`), and a mixed-format table needs
  /// to change which variant the *next* hand deals without reconstructing
  /// the whole game (which would drop the live [Player] objects other
  /// features hold references to). Set this before calling [startHand] for
  /// the next hand; it takes effect from that deal onward.
  GameType gameType;

  /// Big-blind ante for the table (0 = none). Posted by the big blind as dead
  /// money — it funds the main pot but isn't part of anyone's live bet. Blinds
  /// stay `final`; rising tournament levels are realised by reconstructing the
  /// game between hands, so `clone()`/determinism is unaffected.
  final int ante;

  /// The smallest chip denomination in play: every voluntary bet/raise is
  /// rounded to a multiple of this (1 = no constraint, the cash-game default).
  /// In tournaments the controller sets it from the level's color-up state, so
  /// bots and the human can't wager an amount no chip stack could actually make.
  final int chipUnit;

  final Deck _deck;

  /// Dead money in the pot this hand (antes) — not attributed to any player's
  /// [Player.totalContributed], so it can't form a solo side-pot layer.
  int _deadMoney = 0;

  /// Whether the dealer button advances each hand. Normally true; an evaluation
  /// run can pin it to one seat to isolate positional effects.
  final bool rotateButton;

  /// Community cards (0, 3, 4, or 5).
  final List<Card> board = [];

  /// Human-readable event feed for the UI.
  final List<String> log = [];

  /// Index of the dealer button.
  int buttonIndex = 0;

  BettingRound round = BettingRound.preflop;

  /// Highest per-round contribution any player has made this street.
  int currentBet = 0;

  /// Minimum legal raise *increment* for the current street.
  int minRaise = 0;

  /// Voluntary bets/raises so far this betting round (blinds excluded). Preflop:
  /// 0 = unraised, 1 = facing an open, 2 = facing a 3-bet, 3+ = 4-bet+. Lets a
  /// policy tighten as the betting escalates instead of re-raising forever.
  int raiseCountThisRound = 0;

  int _actorIndex = 0;
  bool _handOver = false;
  List<HandResult> results = [];

  // ---- Public query surface -------------------------------------------------

  bool get isHandOver => _handOver;

  /// Total chips in the pot across all contributions this hand, including dead
  /// money (antes).
  int get pot =>
      players.fold(0, (sum, p) => sum + p.totalContributed) + _deadMoney;

  /// The player whose turn it is, or null when no action is pending.
  Player? get currentPlayer {
    if (_handOver || round == BettingRound.showdown) return null;
    final p = players[_actorIndex];
    return p.canAct ? p : null;
  }

  /// Chips the current player must add to call.
  int callAmount(Player p) => (currentBet - p.currentBet).clamp(0, p.stack);

  /// Whether the current player may check (nothing to call).
  bool canCheck(Player p) => callAmount(p) == 0;

  /// Smallest total "to" amount for a legal raise (capped by the stack).
  int minRaiseTo(Player p) {
    final target = currentBet + (minRaise == 0 ? bigBlind : minRaise);
    // Capped at maxRaiseTo too, not just the stack — under a pot-limit cap a
    // short pot can legally make the "minimum" raise the same as the (smaller)
    // maximum, i.e. only one raise size is legal at all. Without this, a
    // pot-limit min bigger than the pot-limit max would hand `.clamp` an
    // invalid (min > max) range further down in `applyAction`.
    return target.clamp(0, maxRaiseTo(p));
  }

  /// Largest total "to" amount the player can legally put out.
  ///
  /// No-limit: their entire stack. Pot-limit (Omaha): capped at the size of
  /// the pot *after* calling — the standard rule is that a raise can never
  /// exceed the pot, where the pot for this purpose already includes the
  /// call the raiser is about to make. [pot] already sums every contribution
  /// this hand (all streets), so the max raise-to is simply the current bet
  /// level plus (pot + what it costs this player to call).
  int maxRaiseTo(Player p) {
    final allIn = p.currentBet + p.stack;
    if (gameType.bettingLimit == BettingLimit.noLimit) return allIn;
    final potLimitTarget = currentBet + pot + callAmount(p);
    return potLimitTarget.clamp(0, allIn);
  }

  /// The seat that would be the straddle seat (immediately left of the big
  /// blind) if a hand were dealt right now, given the current button and
  /// which seats are funded — or null with fewer than three funded seats
  /// (no distinct UTG seat to straddle from). Read-only: doesn't deal or
  /// mutate anything, so the table layer can decide whether a declared
  /// straddle actually applies *before* calling [startHand].
  String? get prospectiveStraddleSeatId {
    final fundedCount = players.where((p) => p.stack > 0).length;
    if (fundedCount < 3) return null;
    // A dedicated, pre-deal occupancy walk rather than [_nextOccupied]:
    // that helper also treats `totalContributed > 0` as occupied, which is
    // right *mid-hand* (an all-in player has `stack == 0` but must stay in
    // seat-order math for the hand still in progress) and wrong *between*
    // hands, where `totalContributed` is stale from the hand that just
    // ended — reusing it here could name a seat that busted last hand and
    // would disagree with what `_postBlinds` computes moments later, once
    // `resetForHand` has actually zeroed it.
    int nextFunded(int from) {
      var idx = from;
      do {
        idx = _advance(idx);
      } while (players[idx].stack <= 0);
      return idx;
    }

    final sbIndex = nextFunded(buttonIndex);
    final bbIndex = nextFunded(sbIndex);
    final straddleIndex = nextFunded(bbIndex);
    return players[straddleIndex].id;
  }

  /// Replaces the undealt cards (the future board) with [dealOrder], dealt
  /// front-to-back. Used by the search determinizer to inject a sampled future
  /// onto a cloned game.
  void loadRemainingDeck(List<Card> dealOrder) =>
      _deck.loadRemaining(dealOrder);

  /// A deep copy of the entire game state, including a position-preserving copy
  /// of the deck, so the clone can be played forward without affecting this
  /// game. This is the forward model the search relies on.
  PokerGame clone() {
    final clonedPlayers = [for (final p in players) p.clone()];
    final g =
        PokerGame(
            players: clonedPlayers,
            smallBlind: smallBlind,
            bigBlind: bigBlind,
            ante: ante,
            chipUnit: chipUnit,
            rotateButton: rotateButton,
            gameType: gameType,
            deck: _deck.copy(),
          )
          .._deadMoney = _deadMoney
          ..board.addAll(board)
          ..log.addAll(log)
          ..buttonIndex = buttonIndex
          ..round = round
          ..currentBet = currentBet
          ..minRaise = minRaise
          ..raiseCountThisRound = raiseCountThisRound
          .._actorIndex = _actorIndex
          .._handOver = _handOver;
    g.results = [
      for (final r in results)
        HandResult(
          player: clonedPlayers[players.indexOf(r.player)],
          amountWon: r.amountWon,
          handValue: r.handValue,
          isSplit: r.isSplit,
          uncalledReturn: r.uncalledReturn,
        ),
    ];
    return g;
  }

  // ---- Hand lifecycle -------------------------------------------------------

  /// Deals a new hand: rotates the button, posts blinds, deals hole cards.
  ///
  /// [bombPot] skips blinds and the entire preflop betting round: every
  /// active player antes [bombPotAnte] as dead money and the hand starts
  /// betting on the flop instead — see `_startBombPot`. [straddlePlayerId]/
  /// [straddleAmount] are ignored when [bombPot] is true (a bomb pot has no
  /// preflop action for a straddle to buy into).
  ///
  /// [straddlePlayerId], when it names the seat immediately left of the big
  /// blind (the standard "UTG straddle" — no button/Mississippi straddle from
  /// any other seat is modeled), posts [straddleAmount] as a forced bet that
  /// raises the preflop bet and buys that seat last action preflop, in place
  /// of the big blind — see `_postBlinds`.
  void startHand({
    bool bombPot = false,
    int bombPotAnte = 0,
    String? straddlePlayerId,
    int straddleAmount = 0,
  }) {
    for (final p in players) {
      p.resetForHand();
    }
    board.clear();
    results = [];
    _handOver = false;
    round = BettingRound.preflop;
    raiseCountThisRound = 0;
    _deadMoney = 0;
    log.clear();

    _deck
      ..reset()
      ..shuffle();

    final active = players.where((p) => p.stack > 0).toList();
    if (active.length < 2) {
      _handOver = true;
      log.add('Not enough funded players to start a hand.');
      return;
    }

    // A busted player who hasn't been removed from the seat (cash tables
    // never remove a busted seat outright — see `StandUpTracker`) still gets
    // `resetForHand`'s `hasFolded = false` above, so without this they'd
    // read as `inHand` all hand despite never being dealt into it — a ghost
    // contender with an empty hole that `_showdown` would try to evaluate.
    // Hold'em's `HandEvaluator.evaluate` tolerated an empty hole (it just
    // scored the board), so this was a silent latent bug; Omaha's
    // `evaluateOmaha` asserts at least 2 hole cards and crashes on it.
    for (final p in players) {
      if (p.stack <= 0) p.hasFolded = true;
    }

    // Deal each active player their game's hole-card count (2 for Hold'em,
    // 4 for Omaha).
    for (var i = 0; i < gameType.holeCards; i++) {
      for (final p in active) {
        p.hole.add(_deck.deal());
      }
    }

    if (bombPot) {
      _startBombPot(active, bombPotAnte);
      return;
    }

    _postBlinds(
      active,
      straddlePlayerId: straddlePlayerId,
      straddleAmount: straddleAmount,
    );
    log.add('${BettingRound.preflop.label}: blinds posted.');

    // A short stack's blind (and, for the big blind, its ante) can consume
    // its *entire* stack before anyone has voluntarily acted — e.g. a big
    // blind so shallow that blind+ante alone puts it all-in. Ordinarily the
    // *other* blind still gets a genuine first decision (call or fold against
    // that all-in) via the normal `_afterAction` path once they act — this
    // check must not preempt that. It only needs to catch the narrower case
    // where *both* blinds are simultaneously all-in from forced bets alone
    // (heads-up, both stacks too short to cover blind+ante), leaving nobody
    // able to act at all: `_postBlinds`'s `_nextActorFrom` then falls back to
    // an arbitrary seat that can't act, `currentPlayer` returns null forever,
    // and the hand hangs — chips already committed to the pot, but never
    // awarded, because `_afterAction` (the only path that calls
    // `_advanceStreet`) is never reached when nobody ever gets to call
    // `applyAction`.
    //
    // Deliberately NOT the broader "fewer than two players can act" check
    // `_advanceStreet` uses for later streets — that one is only ever
    // reached *after* the sole non-all-in player already had their turn on
    // whichever street the all-in happened, so skipping their action on
    // later streets is correct (nothing left for them to decide). Applied
    // here, before the very first action of the hand, it would skip the
    // live blind's actual decision — the bug this replaced was originally
    // caught this way, then found *by* this over-broad version silently
    // freezing chip counts across an entire heads-up stretch instead of
    // ever asking the covering blind to call or fold.
    if (!players[_actorIndex].canAct) {
      _advanceStreet();
    }
  }

  void _postBlinds(
    List<Player> active, {
    String? straddlePlayerId,
    int straddleAmount = 0,
  }) {
    // Heads-up: button posts the small blind. Otherwise SB is left of button.
    final sbOffset = active.length == 2 ? 0 : 1;
    final sbIndex = _nextOccupied(buttonIndex, sbOffset);
    final bbIndex = _nextOccupied(sbIndex, 1);

    players[sbIndex].commit(smallBlind);
    players[bbIndex].commit(bigBlind);
    // Big-blind ante: posted from whatever the big blind has left after its
    // blind, as dead money (funds the main pot, not the BB's live bet).
    if (ante > 0) {
      _deadMoney += players[bbIndex].postDead(ante);
    }
    currentBet = bigBlind;
    minRaise = bigBlind;

    // Blinds are forced, not voluntary acts — the big blind keeps the option.
    players[sbIndex].hasActedThisRound = false;
    players[bbIndex].hasActedThisRound = false;

    // The seat the action closes on — normally the big blind. A straddle
    // moves this one more seat around the table, same mechanism: a forced
    // bet whose poster is marked as not having acted yet, so the natural
    // clockwise scan for who still needs to act (`_findNextActor`) revisits
    // them last, exactly as it already does for the big blind.
    var lastForcedIndex = bbIndex;
    final straddleIndex = straddlePlayerId == null
        ? -1
        : players.indexWhere((p) => p.id == straddlePlayerId);
    // Only the standard UTG straddle (the seat immediately left of the big
    // blind) is modeled — see `GameVariantSettings.StraddleSettings`'s doc.
    // Silently no-ops if the named seat isn't actually there (busted since
    // being chosen, or heads-up where there is no distinct UTG seat).
    if (straddleIndex >= 0 &&
        straddleAmount > bigBlind &&
        players[straddleIndex].stack > 0 &&
        straddleIndex == _nextOccupied(bbIndex, 1)) {
      final straddler = players[straddleIndex];
      straddler.commit(straddleAmount);
      currentBet = straddleAmount;
      minRaise = straddleAmount;
      straddler.hasActedThisRound = false;
      lastForcedIndex = straddleIndex;
      log.add('${straddler.name} straddles to $straddleAmount.');
    }

    // First voluntary action is left of whoever closes the action (heads-up:
    // the button/SB, since there's no distinct straddle seat there).
    _actorIndex = _nextActorFrom(_advance(lastForcedIndex));
  }

  /// Starts a bomb-pot hand: every active player antes [bombPotAnte] as dead
  /// money (no blinds, no preflop betting at all), then the board goes
  /// straight to a dealt flop and betting starts there — the defining shape
  /// of a bomb pot. Reuses [_dealFlop]/[_startBettingRound] unchanged; the
  /// only thing a bomb pot does differently is *how the pot gets seeded* and
  /// *which street betting opens on*, not how any later street plays out.
  void _startBombPot(List<Player> active, int bombPotAnte) {
    if (bombPotAnte > 0) {
      for (final p in active) {
        _deadMoney += p.postDead(bombPotAnte);
      }
    }
    log.add('Bomb pot: everyone antes $bombPotAnte.');
    currentBet = 0;
    minRaise = bigBlind;
    _dealFlop();
    round = BettingRound.flop;
    log.add('${round.label}: ${board.map((c) => c.code).join(' ')}');
    _startBettingRound();

    final canStillAct = players.where((p) => p.canAct).length;
    if (canStillAct < 2 || _findNextActor() == null) {
      _advanceStreet();
    }
  }

  /// Applies [action] for the [currentPlayer] and advances game state.
  void applyAction(GameAction action) {
    final p = currentPlayer;
    if (p == null) {
      throw StateError('No player is on action');
    }

    switch (action.type) {
      case ActionType.fold:
        p.hasFolded = true;
        p.hasActedThisRound = true;
        log.add('${p.name} folds.');
      case ActionType.check:
        if (!canCheck(p)) throw StateError('${p.name} cannot check');
        p.hasActedThisRound = true;
        p.checkedThisRound = true;
        log.add('${p.name} checks.');
      case ActionType.call:
        final paid = p.commit(callAmount(p));
        // A call takes on the current betting level, so its indicator matches
        // the raise it called (an unraised limp stays at level 0).
        p.betLevel = raiseCountThisRound;
        p.wagerIsCall = true;
        if (paid > 0 && round == BettingRound.flop) p.calledBetOnFlop = true;
        p.hasActedThisRound = true;
        // Voluntarily putting chips in preflop (a limp or a cold/flat call) is
        // VPIP; it does NOT set raisedPreflop, which is the whole point.
        if (paid > 0 && round == BettingRound.preflop) p.vpip = true;
        log.add('${p.name} calls $paid.');
      case ActionType.bet:
        _applyRaiseTo(p, action.amount, isBet: true);
      case ActionType.raise:
        _applyRaiseTo(p, action.amount, isBet: false);
      case ActionType.allIn:
        _applyAllIn(p);
    }

    _afterAction();
  }

  void _applyRaiseTo(Player p, int to, {required bool isBet}) {
    // Snap the requested "to" to a whole number of the smallest chip in play
    // before clamping. The bounds themselves derive from blinds/antes (already
    // chip-aligned), and going all-in (target == maxRaiseTo) stays exact even
    // if a stack isn't a clean multiple.
    final snapped = chipUnit <= 1 ? to : (to ~/ chipUnit) * chipUnit;
    final target = snapped.clamp(minRaiseTo(p), maxRaiseTo(p));
    final increment = target - currentBet;
    p.commit(target - p.currentBet);
    if (increment >= minRaise) minRaise = increment;
    currentBet = target;
    raiseCountThisRound++;
    p.betLevel = raiseCountThisRound;
    p.wagerIsCall = false;
    p.hasActedThisRound = true;
    _recordAggression(p);
    log.add('${p.name} ${isBet ? 'bets' : 'raises to'} $target.');
  }

  /// Notes a voluntary bet/raise for the range-read action summary. Called after
  /// [raiseCountThisRound] has been incremented, so it captures the escalation
  /// (1 = open, 2 = 3-bet, 3+ = 4-bet).
  void _recordAggression(Player p) {
    if (round == BettingRound.preflop) {
      p.vpip = true;
      p.raisedPreflop = true;
      p.preflopRaiseLevel = raiseCountThisRound;
    } else {
      p.raisedPostflop = true;
      switch (round) {
        case BettingRound.flop:
          p.betOnFlop = true;
        case BettingRound.turn:
          p.betOnTurn = true;
        case BettingRound.river:
          p.betOnRiver = true;
        case BettingRound.preflop:
        case BettingRound.showdown:
        case BettingRound.handComplete:
          break;
      }
    }
  }

  void _applyAllIn(Player p) {
    final before = p.currentBet;
    p.commit(p.stack);
    final increment = p.currentBet - currentBet;
    if (p.currentBet > currentBet) {
      // An aggressive all-in; treat as a raise if it clears the bar.
      if (increment >= minRaise) minRaise = increment;
      currentBet = p.currentBet;
      raiseCountThisRound++;
      p.betLevel = raiseCountThisRound;
      p.wagerIsCall = false;
      _recordAggression(p);
      log.add('${p.name} is all-in for ${p.currentBet}.');
    } else {
      // A non-aggressive (calling) all-in matches the current level.
      p.betLevel = raiseCountThisRound;
      p.wagerIsCall = true;
      if (round == BettingRound.flop) p.calledBetOnFlop = true;
      if (p.currentBet > before && round == BettingRound.preflop) p.vpip = true;
      log.add('${p.name} is all-in for ${p.currentBet - before} (call).');
    }
    p.hasActedThisRound = true;
  }

  void _afterAction() {
    // Everyone but one folded -> hand ends now.
    final live = players.where((p) => p.inHand).toList();
    if (live.length == 1) {
      _awardUncontested(live.first);
      return;
    }

    final next = _findNextActor();
    if (next != null) {
      _actorIndex = next;
      return;
    }
    _advanceStreet();
  }

  // ---- Street progression ---------------------------------------------------

  void _advanceStreet() {
    // If at most one player can still act, no more betting is possible: run it
    // out to the river and go to showdown.
    final canStillAct = players.where((p) => p.canAct).length;

    switch (round) {
      case BettingRound.preflop:
        _dealFlop();
        round = BettingRound.flop;
      case BettingRound.flop:
        _dealCard();
        round = BettingRound.turn;
      case BettingRound.turn:
        _dealCard();
        round = BettingRound.river;
      case BettingRound.river:
        _showdown();
        return;
      case BettingRound.showdown:
      case BettingRound.handComplete:
        return;
    }

    log.add('${round.label}: ${board.map((c) => c.code).join(' ')}');
    _startBettingRound();

    // No one can voluntarily act this street -> keep running it out.
    if (canStillAct < 2 || _findNextActor() == null) {
      _advanceStreet();
    }
  }

  void _startBettingRound() {
    for (final p in players) {
      p.resetForRound();
    }
    currentBet = 0;
    minRaise = bigBlind;
    raiseCountThisRound = 0;
    final first = _findNextActor(from: _advance(buttonIndex), inclusive: true);
    if (first != null) _actorIndex = first;
  }

  void _dealFlop() {
    _deck.burn();
    board.addAll(_deck.dealMany(3));
  }

  /// What the board *would* have been had the hand run to the river —
  /// "rabbit hunting". Purely a peek: never deals from [_deck] or mutates
  /// [board].
  ///
  /// Asserts [isHandOver]: this exists to satisfy curiosity about a hand
  /// that's already decided, never to preview a live one. The asserted-off
  /// (release) build still has no caller that would ever reach this before
  /// the hand ends — see `LocalGameRepository`'s gate — so this is a second,
  /// cheap line of defense, not the only one.
  ///
  /// Returns only the community cards for the streets that never happened
  /// (burns are skipped, same as a real rabbit hunt), in deal order. Null
  /// once the board already reached the river.
  List<Card>? rabbitHunt() {
    assert(
      isHandOver,
      'rabbitHunt must never be called before the hand is over',
    );
    if (board.length >= 5) return null;
    final upcoming = _deck.peekRemaining();
    var i = 0;
    Card next() => upcoming[i++];
    final extra = <Card>[];
    if (board.length < 3) {
      next(); // burn
      extra.addAll([next(), next(), next()]); // flop
    }
    if (board.length < 4) {
      next(); // burn
      extra.add(next()); // turn
    }
    next(); // burn
    extra.add(next()); // river
    return extra;
  }

  void _dealCard() {
    _deck.burn();
    board.add(_deck.deal());
  }

  // ---- Resolution -----------------------------------------------------------

  void _awardUncontested(Player winner) {
    final amount = pot;
    winner.stack += amount;
    results = [HandResult(player: winner, amountWon: amount)];
    log.add('${winner.name} wins $amount uncontested.');
    _finishHand();
  }

  /// Evaluates [hole] against [this.board] according to [gameType] — the
  /// free best-5-of-7 Hold'em reads, or Omaha's exactly-2-hole rule. The one
  /// place in the engine that decides who actually wins; callers outside the
  /// engine that need to show a hand's strength should go through this too
  /// rather than calling [HandEvaluator] directly, or they'll silently score
  /// an Omaha hand as if it were Hold'em.
  HandValue evaluateHole(List<Card> hole) => switch (gameType) {
    GameType.holdem => HandEvaluator.evaluate([...hole, ...board]),
    GameType.omahaHi => HandEvaluator.evaluateOmaha(hole, board),
  };

  void _showdown() {
    round = BettingRound.showdown;

    final contenders = players.where((p) => p.inHand).toList();
    final values = <Player, HandValue>{
      for (final p in contenders) p: evaluateHole(p.hole),
    };

    for (final p in contenders) {
      log.add(
        '${p.name} shows ${p.hole.map((c) => c.code).join(' ')} '
        '— ${values[p]!.description}',
      );
    }

    final dist = _distributeSidePots(contenders, values);
    results = [
      for (final entry in dist.winnings.entries)
        if (entry.value > 0)
          HandResult(
            player: entry.key,
            amountWon: entry.value,
            handValue: values[entry.key],
            isSplit: dist.chopped.contains(entry.key),
            uncalledReturn: dist.uncalled[entry.key] ?? 0,
          ),
    ]..sort((a, b) => b.amountWon - a.amountWon);

    for (final r in results) {
      r.player.stack += r.amountWon;
      log.add(
        '${r.player.name} wins ${r.amountWon} '
        'with ${r.handValue!.description}.',
      );
    }
    _finishHand();
  }

  /// Splits the pot into side pots by contribution level and awards each to the
  /// best eligible (non-folded) hand. Returns, per player: chips won
  /// ([winnings]); the part of that which is their own **uncalled** over-bet
  /// coming back ([uncalled] — a layer only they funded); and whether any layer
  /// they won was a **chop** ([chopped] — tied with another player).
  ({Map<Player, int> winnings, Map<Player, int> uncalled, Set<Player> chopped})
  _distributeSidePots(List<Player> contenders, Map<Player, HandValue> values) {
    final winnings = {for (final p in players) p: 0};
    final uncalled = {for (final p in players) p: 0};
    final chopped = <Player>{};

    // Distinct contribution levels across *all* players (folded chips count
    // toward pot size but folded players can't win).
    final levels =
        players
            .map((p) => p.totalContributed)
            .where((c) => c > 0)
            .toSet()
            .toList()
          ..sort();

    // Awards [potChunk] to the best hand(s) among [eligible] (ties chop),
    // crediting an uncalled return when exactly one player funded the layer.
    // Shared by every real contribution layer below *and* by the all-dead-
    // money case (a bomb pot with no further betting has none of the former
    // at all) — same award rule either way.
    void award(int potChunk, List<Player> eligible, {Player? soleContributor}) {
      if (eligible.isEmpty || potChunk <= 0) return;
      HandValue best = eligible
          .map((p) => values[p]!)
          .reduce((a, b) => a > b ? a : b);
      final winners = eligible
          .where((p) => values[p]!.compareTo(best) == 0)
          .toList();
      if (winners.length > 1) chopped.addAll(winners);

      // Split in whole chips of the smallest denomination in play, so no
      // stack can ever hold a fraction of a chip (e.g. at 25/50 every award
      // is a multiple of 25). potChunk is always a whole number of chips
      // because every contribution — blinds, antes, snapped bets — is.
      final unit = chipUnit <= 1 ? 1 : chipUnit;
      final units = potChunk ~/ unit;
      final shareUnits = units ~/ winners.length;
      var extraUnits = units - shareUnits * winners.length;
      final share = shareUnits * unit;
      // Award the even share, then the odd chip(s) by seat order left of the
      // button — the standard rule for who receives the indivisible remainder.
      final ordered = _orderFromButton(winners);
      for (final w in ordered) {
        winnings[w] = winnings[w]! + share + (extraUnits-- > 0 ? unit : 0);
      }

      // A layer only one player funded is uncalled — they simply get their own
      // over-bet back (the sole eligible winner is that contributor).
      if (soleContributor != null) {
        uncalled[soleContributor] = uncalled[soleContributor]! + potChunk;
      }
    }

    var previous = 0;
    var deadRemaining = _deadMoney; // dead money (antes) funds the main pot
    for (final level in levels) {
      final layer = level - previous;
      // Chips in this layer: one `layer` slice from every player who reached it.
      final contributors = players
          .where((p) => p.totalContributed >= level)
          .toList();
      var potChunk = layer * contributors.length;
      // Fold antes into the lowest (main) layer, contested by all who reached it,
      // so the best hand wins them rather than the big blind getting them back.
      if (deadRemaining > 0) {
        potChunk += deadRemaining;
        deadRemaining = 0;
      }

      // Eligible winners: still in the hand and reached this level.
      final eligible = contenders
          .where((p) => p.totalContributed >= level)
          .toList();
      award(
        potChunk,
        eligible,
        soleContributor: contributors.length == 1 ? eligible.firstOrNull : null,
      );
      previous = level;
    }

    // A hand with real betting always has at least the blinds, so `levels` is
    // never empty in ordinary play. A bomb pot's whole pot is dead money
    // (every player's `totalContributed` stays 0 if nobody bets further) —
    // without this, `levels` is empty, the loop above never runs once, and
    // the entire ante just vanishes rather than being contested by whoever's
    // still in. Every live contender is "in" this layer; there is no
    // per-player contribution to compare, so nobody is a sole contributor.
    if (deadRemaining > 0) {
      award(deadRemaining, contenders);
    }

    return (winnings: winnings, uncalled: uncalled, chopped: chopped);
  }

  void _finishHand() {
    _handOver = true;
    round = BettingRound.handComplete;
    if (rotateButton) buttonIndex = _advance(buttonIndex);
  }

  // ---- Seat-order helpers ---------------------------------------------------

  int _advance(int index) => (index + 1) % players.length;

  /// The index [steps] occupied seats clockwise from [from] (skipping busted
  /// players). [from] itself is seat 0 of the count.
  int _nextOccupied(int from, int steps) {
    var idx = from;
    var moved = 0;
    while (moved < steps) {
      idx = _advance(idx);
      if (players[idx].stack > 0 || players[idx].totalContributed > 0) moved++;
    }
    return idx;
  }

  /// Finds the next index needing to act, searching clockwise.
  int? _findNextActor({int? from, bool inclusive = false}) {
    final start = from ?? _advance(_actorIndex);
    for (var i = 0; i < players.length; i++) {
      final idx = (start + i) % players.length;
      if (i == 0 && !inclusive && idx == _actorIndex) continue;
      if (_needsToAct(players[idx])) return idx;
    }
    return null;
  }

  int _nextActorFrom(int index) {
    if (_needsToAct(players[index])) return index;
    return _findNextActor(from: _advance(index), inclusive: true) ?? index;
  }

  bool _needsToAct(Player p) =>
      p.canAct && (!p.hasActedThisRound || p.currentBet < currentBet);

  /// Orders [subset] starting from the first seat left of the button.
  List<Player> _orderFromButton(List<Player> subset) {
    final result = <Player>[];
    for (var i = 1; i <= players.length; i++) {
      final p = players[(buttonIndex + i) % players.length];
      if (subset.contains(p)) result.add(p);
    }
    return result;
  }
}
