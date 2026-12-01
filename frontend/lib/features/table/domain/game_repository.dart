import 'package:monte/core/domain/ai/bot_spec.dart';
import 'package:monte/core/domain/ai/personality.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/game_type.dart';
import 'package:monte/core/domain/hand_history.dart';
import 'package:monte/features/table/domain/table_snapshot.dart';

/// The boundary between the app and "where the game lives".
///
/// Framework-free (plain Dart, no Flutter/Riverpod): exposes the current
/// [snapshot], a [watch] stream of snapshots, and command methods. Today the
/// only implementation is `LocalGameRepository` (on-device engine + bots); a
/// future `RemoteGameRepository` will satisfy the same contract by streaming
/// table state from the Ktor `/ws/game` socket — so the swap is a stream-source
/// change, not a UI change.
abstract class GameRepository {
  /// The latest table view.
  TableSnapshot get snapshot;

  /// Emits a new [TableSnapshot] whenever table state changes.
  Stream<TableSnapshot> watch();

  /// Whether this is an all-bots evaluation game (no human seat).
  bool get isAllBots;

  /// The behavior model currently seated at each bot seat, in seat order
  /// (human excluded) — reflects any live changes (a fresh lineup from New
  /// Game, or an individual reseat), not just what the table started with.
  List<BotSpec> get currentSeatBots;

  /// Recorded hand histories accumulated this session, oldest first.
  List<HandHistory> get history;

  /// Starts a brand-new game (fresh stacks), then deals the first hand.
  Future<void> newGame();

  /// Starts a brand-new game where each bot seat is given the behavior model
  /// (brain + style) at the matching index in [bots] (seat order, excluding the
  /// human). Seats past the end fall back to the table's defaults.
  ///
  /// [gameFormat], when given, overrides the persisted settings default for
  /// this game only (what the New Game dialog's variant picker chose).
  Future<void> newGameWithBots(List<BotSpec> bots, {GameFormat? gameFormat});

  /// Deals the next hand at the existing table.
  Future<void> startNextHand();

  /// Whether the dealer button currently rotates each hand.
  bool get buttonRotates;

  /// Sets whether the dealer button rotates (normal) or stays pinned to one
  /// seat. Used by evaluation to isolate positional effects.
  void setButtonRotation(bool rotate);

  /// Submits the local human's action for the current hand.
  Future<void> submitAction(GameAction action);

  /// Plays [hands] hands to completion as fast as possible (no animation),
  /// recording each into [history]. Intended for all-bots evaluation runs.
  Future<void> simulate(int hands);

  /// Refills a busted seat's stack to the starting amount, keeping the same
  /// player. Used to rebuy between hands.
  void reloadPlayer(String id);

  /// Replaces a busted bot seat with a fresh opponent of the given
  /// [archetype], full bankroll and a new name.
  void replacePlayer(String id, PersonalityArchetype archetype);

  /// Reseats a bot with a specific named [profile] (pro or home-game), full
  /// bankroll and a new name. Unlike [replacePlayer] (archetype-only, for a
  /// busted seat) this lets the player swap in any catalog personality at any
  /// non-human seat, whether or not it's busted.
  void replacePlayerWithProfile(String id, PlayerProfile profile);

  /// Clears the recorded hand history.
  void clearHistory();

  /// Wipes in-session memory used for tuning — recorded history and accumulated
  /// opponent reads — so a changed model isn't judged on stale observations.
  void resetMemory();

  /// Releases resources (closes the snapshot stream).
  void dispose();

  /// Freezes the human's shot clock (see `DecisionClock`) while a modal
  /// (opponent range read) sits on top of it — otherwise it keeps burning
  /// turn-clock time silently behind the popup.
  void pauseTurnClock();

  /// Resumes the shot clock once that modal closes.
  void resumeTurnClock();

  /// Declares (or withdraws) the human's wish to straddle *next* hand — only
  /// meaningful when the straddle variant is on and the human would actually
  /// be in the straddle seat next hand (see
  /// [TableSnapshot.canDeclareStraddle]). A live, per-hand table call, not a
  /// persisted setting.
  void declareStraddleNextHand(bool wantsStraddle);

  /// Forces the *next* hand to be dealt as a bomb pot, regardless of the
  /// configured trigger — the table's manual "Deal bomb pot" button. Only
  /// meaningful when the bomb-pot variant is on.
  void forceBombPotNextHand();

  /// Records the player's live, per-hand opt-in to rabbit hunt (see the rest
  /// of the board after folding). A no-op once the hand it applies to has
  /// already ended, or when the settings-level toggle has the feature off —
  /// either way, this only ever records *intent*; nothing is revealed until
  /// the hand is over (see [TableSnapshot.rabbitHuntBoard]).
  void setRabbitHuntConsent(bool value);
}
