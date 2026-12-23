import 'package:monte/core/domain/ai/bot_spec.dart';
import 'package:monte/core/domain/ai/personality.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/game_type.dart';
import 'package:monte/core/domain/hand_history.dart';
import 'package:monte/features/table/domain/game_repository.dart';
import 'package:monte/features/table/domain/table_snapshot.dart';

/// PLACEHOLDER for the future client/server mode.
///
/// When the Ktor backend is ready, implement this against its WebSocket
/// protocol (see `backend/` — `/ws/game`): connect, send the local player's
/// [GameAction]s as `ClientMessage`s, and rebuild [TableSnapshot] from the
/// server's `ServerMessage` table-state broadcasts. Because it satisfies the
/// same [GameRepository] interface as [LocalGameRepository], swapping it in is
/// a one-line change in `main.dart` — no UI changes required.
class RemoteGameRepository extends GameRepository {
  RemoteGameRepository({required this.serverUrl});

  /// e.g. `ws://localhost:8080/ws/game`.
  final String serverUrl;

  @override
  TableSnapshot get snapshot => TableSnapshot.empty;

  @override
  Stream<TableSnapshot> watch() => const Stream.empty();

  @override
  bool get isAllBots => false;

  @override
  List<BotSpec> get currentSeatBots => const [];

  @override
  List<HandHistory> get history => const [];

  @override
  void clearHistory() {}

  @override
  void resetMemory() {}

  @override
  Future<void> newGame() => throw UnimplementedError(
    'RemoteGameRepository is a stub for the upcoming Ktor backend.',
  );

  @override
  Future<void> newGameWithBots(List<BotSpec> bots, {GameFormat? gameFormat}) =>
      throw UnimplementedError();

  @override
  Future<void> startNextHand() => throw UnimplementedError();

  @override
  bool get buttonRotates => true;

  @override
  void setButtonRotation(bool rotate) => throw UnimplementedError();

  @override
  Future<void> submitAction(GameAction action) => throw UnimplementedError();

  @override
  Future<void> simulate(int hands) => throw UnimplementedError();

  @override
  void reloadPlayer(String id) => throw UnimplementedError();

  @override
  void replacePlayer(String id, PersonalityArchetype archetype) =>
      throw UnimplementedError();

  @override
  void replacePlayerWithProfile(String id, PlayerProfile profile) =>
      throw UnimplementedError();

  @override
  void dispose() {}

  @override
  void pauseTurnClock() => throw UnimplementedError();

  @override
  void resumeTurnClock() => throw UnimplementedError();

  @override
  void declareStraddleNextHand(bool wantsStraddle) =>
      throw UnimplementedError();

  @override
  void forceBombPotNextHand() => throw UnimplementedError();

  @override
  void setRabbitHuntConsent(bool value) => throw UnimplementedError();
}
