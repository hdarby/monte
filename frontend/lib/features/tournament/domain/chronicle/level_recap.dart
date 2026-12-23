import 'package:monte/core/util/format.dart';

/// The generated recap shown between levels, and its constituent lines.

/// A headline pot from a level, with the hands that were shown down.
class NotablePot {
  const NotablePot({
    required this.levelIndex,
    required this.tableId,
    required this.pot,
    required this.winnerName,
    required this.winnerHand,
    required this.loserName,
    required this.loserHand,
    required this.allIn,
    required this.suckout,
    required this.humanTable,
    this.uncontested = false,
  });
  final int levelIndex;
  final int tableId;
  final int pot;

  /// Won on a fold: nobody showed down, so there is no loser and no hand to
  /// name — [winnerHand] / [loserName] are placeholders.
  final bool uncontested;
  final String winnerName;
  final String winnerHand;
  final String loserName;
  final String loserHand;
  final bool allIn;
  final bool suckout;
  final bool humanTable;

  /// Narrates the pot as a sentence, e.g. "Ann's flush beat Bo's straight for
  /// 250,000 (125 BB) at your table. Ann got there on the river."
  ///
  /// Lives here rather than in the recap widget so *all* recap prose is
  /// generated in the domain and stays testable without Flutter.
  String describe(int bigBlind) {
    if (uncontested) {
      return '$winnerName took down ${formatChipsWithBb(pot, bigBlind)}'
          '${humanTable ? ' at your table' : ''} without a showdown.';
    }
    final buf = StringBuffer()
      ..write(
        '$winnerName\'s ${winnerHand.toLowerCase()} '
        'beat $loserName\'s ${loserHand.toLowerCase()} '
        'for ${formatChipsWithBb(pot, bigBlind)}',
      );
    if (humanTable) buf.write(' at your table');
    buf.write('.');
    if (suckout) {
      buf.write(' $winnerName got there on the river.');
    } else if (allIn) {
      buf.write(' All in.');
    }
    return buf.toString();
  }
}

/// One line of the chip-leader board in a recap.
class ChipLeaderLine {
  const ChipLeaderLine({
    required this.name,
    required this.chips,
    required this.delta,
    required this.isHuman,
  });
  final String name;
  final int chips;
  final int delta;
  final bool isHuman;
}

/// One of the player's favorites, as the level left them: still in with a stack
/// (and how it moved), or busted this level with their finish and any payout.
class FavoriteLine {
  const FavoriteLine({
    required this.name,
    required this.place,
    required this.chips,
    required this.delta,
    required this.busted,
    this.prize = 0,
  });

  final String name;

  /// Chip-count rank among those still in, or the finishing place if [busted].
  final int place;

  /// Zero once busted.
  final int chips;

  /// Chips gained or lost over the level (zero once busted).
  final int delta;
  final bool busted;

  /// Payout, when busted inside the money.
  final int prize;

  /// "Daniel Negreanu — 12th, 85,400 (+20,000)" or "Dan Smith — out in 40th,
  /// paid $900". Generated here, with the rest of the recap prose, so it is
  /// testable without Flutter.
  String describe() {
    if (busted) {
      final paid = prize > 0 ? ', paid \$${formatChips(prize)}' : '';
      return '$name — out in ${ordinal(place)}$paid';
    }
    final move = delta == 0
        ? 'no change'
        : '${delta > 0 ? '+' : '-'}${formatChips(delta.abs())}';
    return '$name — ${ordinal(place)}, ${formatChips(chips)} ($move)';
  }
}

/// A generated recap for one completed level — everything the UI needs to draw
/// the "level N in the books" card. All content is derived from real results.
class LevelRecap {
  const LevelRecap({
    required this.levelJustFinished,
    required this.playersLeft,
    required this.eliminatedThisLevel,
    this.reentriesThisLevel = 0,
    required this.averageStack,
    required this.bigBlind,
    required this.intro,
    required this.bubbleLine,
    required this.chipLeaders,
    required this.biggestPots,
    required this.eliminations,
    required this.risers,
    required this.fallers,
    required this.leaderFollowUp,
    required this.bountyLine,
    required this.notables,
    required this.yourStory,
    this.yourPlayStyle = const [],
    this.favorites = const [],
    this.highlights = const [],
    this.rivalries = const [],
    this.temperature = const [],
    this.yourTable,
    this.ladderLine,
    this.debugAvgHandsPerTable = 0,
    this.debugHumanHands = 0,
  });
  final int levelJustFinished;
  final int playersLeft;
  final int eliminatedThisLevel;

  /// The average number of hands dealt **this level** at each currently-live
  /// background table (see `TournamentController._bgTableHands`), for
  /// checking background simulation is actually keeping pace with the
  /// player's own table — not part of the narrated recap itself.
  ///
  /// Deliberately **not** a lifetime-cumulative total (the original version of
  /// this figure, twice over): neither "hands dealt across the whole
  /// tournament so far" nor "divided by every table id that has ever
  /// existed, including ones that broke levels ago" says anything about
  /// whether pacing is healthy *right now* — both numbers only ever grow (or,
  /// for a dead table's frozen count, never move again), so the reported
  /// average drifted further from reality the longer the tournament ran, even
  /// once the per-round ±10% pacing band (`_simulateBackgroundTables`) was
  /// correctly holding every live table level. This is the per-level delta:
  /// hands dealt at each table *since the last recap*, over tables still live
  /// *now*. Compare against [debugHumanHands] for the number the pacing band
  /// actually targets.
  final double debugAvgHandsPerTable;

  /// The human's own hand count **this level**, for comparison against
  /// [debugAvgHandsPerTable] — the pacing band keeps the two within ~10% of
  /// each other.
  final int debugHumanHands;

  /// How many bust-outs bought back in this level (see
  /// `TournamentController.attemptHumanReentry`/`_maybeReenterBot`) — already
  /// folded into [intro]'s prose, exposed separately too for anything that
  /// wants the raw count.
  final int reentriesThisLevel;
  final int averageStack;

  /// The big blind of the level recapped (for expressing stacks in BBs).
  final int bigBlind;

  /// Lead line: field size + this level's eliminations.
  final String intro;

  /// Money-bubble tension, or null when it's not near.
  final String? bubbleLine;
  final List<ChipLeaderLine> chipLeaders;
  final List<NotablePot> biggestPots;

  /// Named personalities who busted this level (with cash notes when ITM).
  final List<String> eliminations;

  /// Named personalities running deep (top 100), hyped.
  final List<String> risers;

  /// Named personalities on short stacks, struggling.
  final List<String> fallers;

  /// A follow-up on the previous level's chip leader, or null.
  final String? leaderFollowUp;

  /// The remaining knockout (bounty) leader, or null.
  final String? bountyLine;

  /// Table-bully / comeback / hand-driven storylines (hot / coolered / KO).
  final List<String> notables;
  final String? yourStory;

  /// Concrete, numbers-included lines about how the human played this level
  /// (VPIP rate, steal rate, luck) — see `TournamentChronicle._yourPlayStyleLines`.
  final List<String> yourPlayStyle;

  /// The player's favorites still in, plus any who busted this level: alive by
  /// place first, then the busted by finish. Empty when none are entered.
  final List<FavoriteLine> favorites;

  /// Bubble bullies, signature moves that fired, bluffs and hero plays.
  final List<String> highlights;

  /// Repeat showdowns between the same two players.
  final List<String> rivalries;

  /// Tilt, long-quiet players and win streaks.
  final List<String> temperature;

  /// Who the human is sitting with now (and whether they just moved).
  final String? yourTable;

  /// The pay ladder: what's at stake for the next bust.
  final String? ladderLine;
}
