import 'package:monte/core/domain/engine/game_type.dart';

/// Decides which [GameType] the *next* hand should be dealt as, for a table
/// running under a chosen [GameFormat].
///
/// Stateful (not a pure function of hand number alone) because an orbit's
/// length is "however many players are active right now", which can change
/// hand to hand in a tournament as the field busts — so where one segment
/// ends genuinely depends on what actually happened, not a fixed schedule
/// computed up front.
class GameFormatSchedule {
  GameFormatSchedule(this.format);

  final GameFormat format;

  int _handsThisSegment = 0;
  GameType _current = GameType.holdem;

  /// What the hand about to be dealt should be.
  GameType get current => switch (format) {
    GameFormat.holdem => GameType.holdem,
    GameFormat.omahaHi => GameType.omahaHi,
    GameFormat.mixed => _current,
  };

  /// Call once a hand has actually been dealt as [current], with how many
  /// players were active for it — advances to the other variant once a full
  /// orbit (one hand per active player) has been played. A no-op for a
  /// single-variant format.
  void recordHandDealt(int activePlayers) {
    if (format != GameFormat.mixed) return;
    _handsThisSegment++;
    final orbitLength = activePlayers < 1 ? 1 : activePlayers;
    if (_handsThisSegment >= orbitLength) {
      _handsThisSegment = 0;
      _current = _current == GameType.holdem
          ? GameType.omahaHi
          : GameType.holdem;
    }
  }
}
