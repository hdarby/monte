import 'package:monte/core/domain/engine/hand_evaluator.dart';
import 'package:monte/features/tournament/domain/chronicle/hand_replay.dart';
import 'package:monte/features/tournament/domain/tournament_snapshot.dart'
    show StandingKind;

/// What the controller hands the chronicle after every completed hand.

/// One player's showing at a completed hand, as observed at the table (the
/// engine knows every hole card, so a recap of an *off-table* hand can honestly
/// report what was shown down). [aheadOnFlop] is true when this player held the
/// best hand among the all-in contenders as of the flop — used to tell a genuine
/// suck-out/bad-beat from a hand that was simply best throughout.
class ShowdownEntry {
  const ShowdownEntry({
    required this.id,
    required this.name,
    required this.kind,
    required this.wentAllIn,
    required this.net,
    required this.rank,
    this.aheadOnFlop = false,
  });

  final String id;
  final String name;
  final StandingKind kind;
  final bool wentAllIn;

  /// Chips won (+) or lost (-) this hand.
  final int net;

  /// The player's made hand at showdown, or null if they folded before it.
  final HandRank? rank;
  final bool aheadOnFlop;
}

/// A signature move that fired during a hand (see `TriggerLog`).
class MoveFiring {
  const MoveFiring(
    this.triggerId,
    this.playerId, {
    this.context,
    this.folded = false,
  });
  final String triggerId;
  final String playerId;

  /// The spot the move was made in (see `SpotStory.move`).
  final String? context;

  /// The move was a fold, so the pot going elsewhere says nothing about it.
  final bool folded;
}

enum FeatKind { bluff, heroFold, heroCall }

/// A showy moment worth a line in the recap, found from the real cards and
/// action: a winner who held nothing, a strong hand laid down, a bluff caught.
class HandFeat {
  const HandFeat({
    required this.kind,
    required this.playerId,
    required this.handLabel,
    required this.street,
    required this.pot,
    this.otherId,
    this.context,
  });
  final FeatKind kind;
  final String playerId;

  /// The other party (the bluffer a hero call caught), if any.
  final String? otherId;

  /// The hand the player held at that moment, e.g. "High Card".
  final String handLabel;

  /// "flop" / "turn" / "river".
  final String street;
  final int pot;

  /// Board, bet size and lines that make the moment make sense (see
  /// `SpotStory`).
  final String? context;
}

/// A compact, fully-factual summary of one completed hand, handed to the
/// [TournamentChronicle]. Everything here is real engine output — no invention.
class HandDigest {
  const HandDigest({
    required this.levelIndex,
    required this.tableId,
    this.notables = const [],
    required this.pot,
    required this.showdown,
    required this.winners,
    required this.busted,
    this.humanTable = false,
    this.replay,
    this.vpipHuman = false,
    this.rfiHuman = false,
    this.stealChanceHuman = false,
    this.stealAttemptHuman = false,
    this.moves = const [],
    this.participants = const [],
    this.feats = const [],
  });

  final int levelIndex;
  final int tableId;

  /// Signature moves that fired this hand.
  final List<MoveFiring> moves;

  /// Everyone dealt into the hand (for win streaks).
  final List<String> participants;

  /// Showy moments found in this hand.
  final List<HandFeat> feats;

  /// Named personalities sitting at this table — the ones with a real player
  /// behind them, as opposed to the anonymous profiles that fill out a field.
  ///
  /// Two or more of them makes it a **feature table**: the one a broadcast
  /// would put cameras on, and the one whose hands are worth showing.
  final List<String> notables;

  /// Total chips contested (won from opponents) this hand.
  final int pot;

  /// Players who reached showdown (empty when the hand ended on a fold).
  final List<ShowdownEntry> showdown;

  /// Ids of the winner(s).
  final List<String> winners;

  /// Ids eliminated this hand (busted).
  final List<String> busted;
  final bool humanTable;

  /// Full hand detail for a showdown (hole cards, board, street action), so the
  /// recap can replay the level's biggest pot. Null for folds / uncontested pots.
  final HandReplay? replay;

  // ---- human preflop play-style facts, for "how you played this level" ----
  //
  // Scoped to the human only, not every seat — the same boundary this file
  // already draws for `notables`: an anonymous filler at a huge field doesn't
  // get individual treatment, only named personalities and the human do, and
  /// only the human's play style is ever narrated back to them.

  /// The human voluntarily put money in preflop (called, bet, raised, or
  /// shoved) — VPIP for this hand.
  final bool vpipHuman;

  /// The human's first preflop action was a raise/bet, and nobody — a raiser
  /// *or a limper* — had voluntarily entered the pot before it. A raise over
  /// a live limper is an isolation raise, not this.
  final bool rfiHuman;

  /// The human's first preflop action came with the pot genuinely folded to
  /// them (no raise, no limp yet) and their seat late enough (button/cutoff/
  /// small blind) that raising would be a steal attempt — whether or not they
  /// actually raised.
  final bool stealChanceHuman;

  /// A [stealChanceHuman] where the human's action was in fact a raise.
  final bool stealAttemptHuman;
}
