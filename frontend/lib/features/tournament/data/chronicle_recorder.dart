import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/hand_evaluator.dart';
import 'package:monte/core/domain/engine/player.dart';
import 'package:monte/core/domain/hand_history.dart';
import 'package:monte/core/domain/ai/trigger_observer.dart';
import 'package:monte/features/tournament/data/replay_builder.dart';
import 'package:monte/features/tournament/domain/chronicle/spot_story.dart';
import 'package:monte/features/tournament/domain/tournament_chronicle.dart';
import 'package:monte/features/tournament/domain/tournament_snapshot.dart';
import 'package:monte/features/tournament/domain/tournament_state.dart';

/// Translates finished engine hands into the factual records the
/// [TournamentChronicle] narrates from.
///
/// Split out of `TournamentController` because it is a distinct job: the
/// controller runs the tournament, this observes it. Everything here is real
/// engine output — hole cards and the full runout — so a recap of an *off-table*
/// pot honestly reports what was shown down.
///
/// Only active during interactive play ([enabled]); headless sims skip it so a
/// huge field stays fast.
class ChronicleRecorder {
  ChronicleRecorder({
    required this.chronicle,
    required this.enabled,
    required this.kindForSeat,
    required this.profileForSeat,
  });

  /// Null in a background worker, which only builds digests.
  final TournamentChronicle? chronicle;
  final bool enabled;

  /// Whether a seat is the human, a pro, or an amateur.
  final StandingKind Function(String seatId) kindForSeat;

  /// A seat's personality, or null for the human / untracked seats.
  final PlayerProfile? Function(String seatId) profileForSeat;

  /// Snapshots the active field as the start of a level: chips (to measure the
  /// level's swings and detect busts), names, kinds, and which seats are real
  /// chosen personalities rather than anonymous filler.
  void beginLevel(Iterable<TournamentPlayer> active) {
    if (!enabled) return;
    final chips = <String, int>{};
    final names = <String, String>{};
    final kinds = <String, StandingKind>{};
    final personalities = <String>{};
    final rebuysUsed = <String, int>{};
    for (final p in active) {
      chips[p.id] = p.chips;
      names[p.id] = p.name;
      kinds[p.id] = kindForSeat(p.id);
      rebuysUsed[p.id] = p.rebuysUsed;
      final prof = profileForSeat(p.id);
      if (prof != null && !prof.generated) personalities.add(p.id);
    }
    chronicle!.beginLevel(
      chips,
      names,
      kinds,
      personalities,
      rebuysUsed: rebuysUsed,
    );
  }

  /// Builds a [HandDigest] from a completed [game] (pre-hand chips in [pre]) and
  /// folds it into the chronicle. Returns the un-narrated replay it built (or
  /// null when the hand didn't qualify — see [ReplayBuilder.build]), so a
  /// caller wanting to show *this specific* hand later (independent of
  /// whether the chronicle ever picks it as the level's one feature hand)
  /// doesn't have to rebuild it from scratch.
  HandReplay? recordHand(
    PokerGame game, {
    required Map<String, int> pre,
    required int tableId,
    required Set<String> busted,
    required int levelIndex,
    required int averageStack,
    bool humanTable = false,
    List<String> notables = const [],
    List<ActionRecord> actions = const [],
    List<FiredTrigger> firedTriggers = const [],
  }) {
    if (!enabled) return null;
    final built = digest(
      game,
      pre: pre,
      tableId: tableId,
      busted: busted,
      levelIndex: levelIndex,
      humanTable: humanTable,
      notables: notables,
      actions: actions,
      firedTriggers: firedTriggers,
    );
    chronicle!.record(built, avgStack: averageStack);
    return built.replay;
  }

  /// The factual record of a completed hand, without recording it anywhere.
  HandDigest digest(
    PokerGame game, {
    required Map<String, int> pre,
    required int tableId,
    required Set<String> busted,
    required int levelIndex,
    bool humanTable = false,
    List<String> notables = const [],
    List<ActionRecord> actions = const [],
    List<FiredTrigger> firedTriggers = const [],
  }) {
    final showdown = _showdown(game, pre);
    final winners = [
      for (final r in game.results)
        if (r.netWon > 0) r.player.id,
    ];
    final pot = game.results.fold<int>(
      0,
      (a, r) => a + (r.netWon > 0 ? r.netWon : 0),
    );
    final replay = ReplayBuilder.build(
      game: game,
      actions: actions,
      preChips: pre,
      bigBlind: game.bigBlind,
      profileForSeat: profileForSeat,
      firedTriggers: firedTriggers,
    );

    final preflop = _humanPreflopFacts(game, actions);
    final story = _story(game, actions);

    return HandDigest(
      levelIndex: levelIndex,
      tableId: tableId,
      notables: notables,
      pot: pot,
      showdown: showdown,
      winners: winners,
      busted: busted.toList(),
      humanTable: humanTable,
      replay: replay,
      vpipHuman: preflop.vpip,
      rfiHuman: preflop.rfi,
      stealChanceHuman: preflop.stealChance,
      stealAttemptHuman: preflop.stealAttempt,
      moves: [for (final t in firedTriggers) _move(story, t)],
      participants: [
        for (final p in game.players)
          if (p.hole.isNotEmpty) p.id,
      ],
      feats: _feats(game, story, actions, showdown, winners),
    );
  }

  SpotStory _story(PokerGame game, List<ActionRecord> actions) {
    final byId = {for (final p in game.players) p.id: p};
    return SpotStory(
      streets: ReplayBuilder.streetsOf(game, actions),
      holes: {for (final p in game.players) p.id: p.hole},
      board: game.board,
      bigBlind: game.bigBlind,
      nameOf: (id) {
        final p = byId[id];
        return p == null ? id : (p.isHuman ? 'you' : p.name);
      },
      // A showdown is two or more players still in at the end.
      visible: {
        for (final p in game.players)
          if (p.isHuman ||
              (p.inHand && game.players.where((x) => x.inHand).length > 1))
            p.id,
      },
      valueOf: (id, n) {
        final p = byId[id];
        return p == null ? null : _valueAt(game, p, n);
      },
    );
  }

  static MoveFiring _move(SpotStory story, FiredTrigger t) {
    final spot = story.move(t.triggerId, t.playerId, t.street);
    return MoveFiring(
      t.triggerId,
      t.playerId,
      context: spot?.text,
      folded: spot?.folded ?? false,
    );
  }

  /// "king-high": the player's own highest hole card, not the board's.
  static String _highCardLabel(Player p) {
    final best = p.hole
        .map((c) => c.rank)
        .reduce((a, b) => a.value >= b.value ? a : b);
    return '${best.name}-high';
  }

  static int _boardCount(BettingRound r) => switch (r) {
    BettingRound.flop => 3,
    BettingRound.turn => 4,
    BettingRound.river => 5,
    _ => 0,
  };

  /// A player's made hand given the first [n] board cards, or null before a
  /// flop exists / when the hole is incomplete.
  static HandValue? _valueAt(PokerGame game, Player p, int n) {
    if (n < 3 || p.hole.length != game.gameType.holeCards) return null;
    final board = game.board.take(n).toList();
    return switch (game.gameType) {
      GameType.holdem => HandEvaluator.evaluate([...p.hole, ...board]),
      GameType.omahaHi => HandEvaluator.evaluateOmaha(p.hole, board),
    };
  }

  /// Showy moments, from the real cards: a pot won holding nothing (a bluff
  /// that worked), a strong hand laid down, and a bluff caught by a modest
  /// hand. Whether they were *big* enough to mention is the chronicle's call.
  List<HandFeat> _feats(
    PokerGame game,
    SpotStory story,
    List<ActionRecord> actions,
    List<ShowdownEntry> showdown,
    List<String> winners,
  ) {
    if (actions.isEmpty) return const [];
    final byId = {for (final p in game.players) p.id: p};
    final feats = <HandFeat>[];

    // Hero folds: two pair or better, thrown away postflop.
    for (final a in actions) {
      if (a.type != ActionType.fold || a.street == BettingRound.preflop) {
        continue;
      }
      final p = byId[a.playerId];
      if (p == null) continue;
      final r = _valueAt(game, p, _boardCount(a.street))?.rank;
      if (r != null && r.index >= HandRank.twoPair.index) {
        feats.add(
          HandFeat(
            kind: FeatKind.heroFold,
            playerId: p.id,
            handLabel: r.label,
            street: a.street.name,
            pot: a.potAfter,
            context: story.laydown(p.id, a.street),
          ),
        );
      }
    }

    if (winners.length != 1) return feats;
    final winner = byId[winners.single];
    final last = actions.last.street;
    final boardN = _boardCount(last);
    if (winner == null || boardN == 0) return feats;
    final wRank = _valueAt(game, winner, boardN)?.rank;
    final pot = actions.last.potAfter;

    // A bluff that worked: bet with nothing but a high card and everyone else
    // folded. A high card that was checked down and happened to be best is not
    // a bluff.
    if (wRank == HandRank.highCard &&
        game.players.where((p) => p.inHand).length == 1 &&
        actions.any(
          (a) =>
              a.playerId == winner.id &&
              a.street == last &&
              (a.type == ActionType.bet ||
                  a.type == ActionType.raise ||
                  a.type == ActionType.allIn),
        )) {
      feats.add(
        HandFeat(
          kind: FeatKind.bluff,
          playerId: winner.id,
          handLabel: _highCardLabel(winner),
          street: last.name,
          pot: game.results.fold<int>(
            0,
            (a, r) => a + (r.netWon > 0 ? r.netWon : 0),
          ),
          context: story.bluff(winner.id, last),
        ),
      );
    }

    // A hero call: called the river with a modest hand and caught a bluff.
    if (showdown.length >= 2 &&
        wRank != null &&
        wRank.index <= HandRank.pair.index &&
        actions.any(
          (a) =>
              a.playerId == winner.id &&
              a.street == BettingRound.river &&
              a.type == ActionType.call,
        )) {
      for (final s in showdown) {
        if (s.id == winner.id || s.rank != HandRank.highCard) continue;
        final bet = actions.any(
          (a) =>
              a.playerId == s.id &&
              a.street == BettingRound.river &&
              (a.type == ActionType.bet ||
                  a.type == ActionType.raise ||
                  a.type == ActionType.allIn),
        );
        if (!bet) continue;
        feats.add(
          HandFeat(
            kind: FeatKind.heroCall,
            playerId: winner.id,
            otherId: s.id,
            handLabel: wRank.label,
            street: 'river',
            pot: pot,
            context: story.heroCall(winner.id, s.id),
          ),
        );
        break;
      }
    }
    return feats;
  }

  /// The human's preflop play this hand, for "how you played this level" —
  /// derived from the ordered [actions] rather than tracked live, since
  /// nothing upstream needed this level of preflop detail before. Only the
  /// human's *first* preflop action is examined: what happens after they've
  /// already voluntarily entered the pot isn't a steal or an open anymore.
  ///
  /// Position is read off [PokerGame.buttonIndex] and the fixed seat order in
  /// [PokerGame.players] — the same button-relative rank every other seat/steal
  /// calculation in this codebase uses (`OpenRanges`, `ProfilePolicy`), not
  /// live fold state, which by the time a hand is fully recorded no longer
  /// reflects who was live when the human actually acted.
  ({bool vpip, bool rfi, bool stealChance, bool stealAttempt})
  _humanPreflopFacts(PokerGame game, List<ActionRecord> actions) {
    Player? human;
    for (final p in game.players) {
      if (p.isHuman) {
        human = p;
        break;
      }
    }
    if (human == null) {
      return (vpip: false, rfi: false, stealChance: false, stealAttempt: false);
    }

    final n = game.players.length;
    final heroIdx = game.players.indexOf(human);
    // Heads-up, the button posts the small blind — the same special case
    // `AmateurPolicy._isSmallBlind` already carries.
    final sbIndex = n == 2 ? game.buttonIndex : (game.buttonIndex + 1) % n;
    final rank = (heroIdx - sbIndex + n) % n; // 0 = SB … n-1 = button
    // A steal spot: the small blind (one player left to act) or the two seats
    // right before it (cutoff, button).
    final lateSeat = rank == 0 || rank == n - 1 || rank == n - 2;

    // Whether anyone — a raiser *or a limper* — has voluntarily entered the
    // pot ahead of the human. A raise over a live limper is an isolation
    // raise, not a steal, and isn't RFI either: both terms mean nobody had
    // acted before you, not merely "nobody has raised yet".
    var enteredYet = false;
    var vpip = false, rfi = false, stealChance = false, stealAttempt = false;
    var seenHuman = false;
    for (final a in actions) {
      if (a.street != BettingRound.preflop || seenHuman) continue;
      final isRaiseType =
          a.type == ActionType.raise ||
          a.type == ActionType.bet ||
          a.type == ActionType.allIn;
      final isVoluntary = isRaiseType || a.type == ActionType.call;
      if (a.playerId == human.id) {
        seenHuman = true;
        vpip = isVoluntary;
        rfi = !enteredYet && isRaiseType;
        if (!enteredYet && lateSeat) {
          stealChance = true;
          stealAttempt = isRaiseType;
        }
        continue;
      }
      if (isVoluntary) enteredYet = true;
    }
    return (
      vpip: vpip,
      rfi: rfi,
      stealChance: stealChance,
      stealAttempt: stealAttempt,
    );
  }

  /// What each contender held at showdown, including whether they were ahead on
  /// the flop — the marker that distinguishes a genuine suck-out from a hand
  /// that was simply best throughout. Empty when the hand ended before a river.
  List<ShowdownEntry> _showdown(PokerGame game, Map<String, int> pre) {
    final contenders = game.players.where((p) => p.inHand).toList();
    if (contenders.length < 2 || game.board.length < 5) return const [];

    // Reads the flop the same way `game.evaluateHole` reads the full board —
    // Hold'em's free best-5-of-7, or Omaha's exactly-2-hole rule — rather
    // than always scoring it as Hold'em, which would misjudge an Omaha hand.
    final flop = game.board.take(3).toList();
    HandValue evaluateOnFlop(List<Card> hole) => switch (game.gameType) {
      GameType.holdem => HandEvaluator.evaluate([...hole, ...flop]),
      GameType.omahaHi => HandEvaluator.evaluateOmaha(hole, flop),
    };
    HandValue? bestFlop;
    String? bestFlopId;
    for (final p in contenders) {
      if (!p.isAllIn) continue;
      final v = evaluateOnFlop(p.hole);
      if (bestFlop == null || v > bestFlop) {
        bestFlop = v;
        bestFlopId = p.id;
      }
    }

    return [
      for (final p in contenders)
        ShowdownEntry(
          id: p.id,
          name: p.name,
          kind: kindForSeat(p.id),
          wentAllIn: p.isAllIn,
          net: p.stack - (pre[p.id] ?? p.stack),
          rank: game.evaluateHole(p.hole).rank,
          aheadOnFlop: p.id == bestFlopId,
        ),
    ];
  }
}
