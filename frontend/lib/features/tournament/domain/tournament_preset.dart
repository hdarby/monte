import 'package:monte/features/tournament/domain/field_builder.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';

/// The blind structures offered in the lobby.
///
/// Replaces the loose `'turbo'`/`'wsop'` strings the lobby used to switch on:
/// the label and the structure now travel with the value, so adding a preset is
/// one enum case rather than edits in three places.
enum TournamentPreset {
  turbo('Turbo'),
  standard('Standard'),
  deep('Deep'),
  circuit('WSOP Circuit', buyIn: 1700),
  circuitOneDay('Circuit 1-Day', buyIn: 400),
  circuitSeniors('Circuit Seniors', buyIn: 300),
  circuitMonsterStack('Circuit Monster Stack', buyIn: 400),
  circuitMiniMain('Circuit Mini Main', buyIn: 1100),
  wsopMain('WSOP Main', buyIn: 10000),
  superHighRoller(
    'WSOP Super High Roller',
    buyIn: FieldBuilder.superHighRollerBuyIn,
  );

  const TournamentPreset(this.label, {this.buyIn});

  /// Field sizes the lobby offers.
  static const lobbyFieldSizes = [
    6,
    9,
    18,
    27,
    64,
    100,
    150,
    180,
    500,
    1000,
    8000,
    10000,
  ];

  /// Real minutes per level the lobby offers. The chosen value replaces every
  /// preset's own level length.
  ///
  /// Capped at 20: the real Main Event deals ~50 hands across a 120-minute
  /// level, and this app's own pace plays hands much faster than a live
  /// dealer — the longer options let far more hands pile up in one level
  /// than a real tournament ever would.
  static const lobbyLevelMinutes = [3, 5, 8, 10, 15, 20];
  static const defaultLevelMinutes = 15;

  /// The fixed price of a titled event, so rings, bracelets and career money
  /// always mean the same thing; null for the structures played at any price.
  final int? buyIn;

  /// What this event costs when the lobby's free choice is [chosen].
  int buyInFor(int chosen) => buyIn ?? chosen;

  /// Human-readable name for the lobby chip.
  final String label;

  /// The blind ladder this preset plays. Hand-based clocks throughout, so a
  /// level advances by hands dealt rather than wall-clock time.
  TournamentStructure get structure => switch (this) {
    TournamentPreset.turbo => TournamentStructure.turbo(
      clockMode: LevelClockMode.hands,
    ),
    TournamentPreset.standard => TournamentStructure.standard(
      clockMode: LevelClockMode.hands,
    ),
    TournamentPreset.deep => TournamentStructure.deep(
      clockMode: LevelClockMode.hands,
    ),
    TournamentPreset.circuit => TournamentStructure.wsopCircuit(
      clockMode: LevelClockMode.hands,
    ),
    TournamentPreset.circuitOneDay => TournamentStructure.circuitOneDay(),
    TournamentPreset.circuitSeniors => TournamentStructure.circuitSeniors(),
    TournamentPreset.circuitMonsterStack =>
      TournamentStructure.circuitMonsterStack(),
    TournamentPreset.circuitMiniMain => TournamentStructure.circuitMiniMain(),
    TournamentPreset.wsopMain => TournamentStructure.wsopMainEvent(
      clockMode: LevelClockMode.hands,
    ),
    TournamentPreset.superHighRoller => TournamentStructure.wsopSuperHighRoller(
      clockMode: LevelClockMode.hands,
    ),
  };
}
