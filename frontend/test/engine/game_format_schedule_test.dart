import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/game_format_schedule.dart';
import 'package:monte/core/domain/engine/game_type.dart';

void main() {
  test('a single-variant format never changes', () {
    final holdem = GameFormatSchedule(GameFormat.holdem);
    final plo = GameFormatSchedule(GameFormat.omahaHi);
    for (var i = 0; i < 20; i++) {
      holdem.recordHandDealt(6);
      plo.recordHandDealt(6);
    }
    expect(holdem.current, GameType.holdem);
    expect(plo.current, GameType.omahaHi);
  });

  test('mixed starts on Hold\'em and flips after one full orbit', () {
    final schedule = GameFormatSchedule(GameFormat.mixed);
    const players = 6;
    expect(schedule.current, GameType.holdem);
    for (var i = 0; i < players - 1; i++) {
      schedule.recordHandDealt(players);
      expect(schedule.current, GameType.holdem, reason: 'hand ${i + 1}');
    }
    schedule.recordHandDealt(players); // the 6th hand completes the orbit
    expect(schedule.current, GameType.omahaHi);
  });

  test('flips back to Hold\'em after the PLO orbit completes too', () {
    final schedule = GameFormatSchedule(GameFormat.mixed);
    const players = 4;
    for (var i = 0; i < players; i++) {
      schedule.recordHandDealt(players);
    }
    expect(schedule.current, GameType.omahaHi);
    for (var i = 0; i < players; i++) {
      schedule.recordHandDealt(players);
    }
    expect(schedule.current, GameType.holdem);
  });

  test('a shrinking field (tournament bustouts) shortens the orbit', () {
    final schedule = GameFormatSchedule(GameFormat.mixed);
    // Starts 6-handed, but someone busts mid-orbit — the orbit completes
    // against whatever the table looks like *now* (4), not the original
    // count (6), so it's actually done one hand sooner than a fixed 6-hand
    // orbit would have been.
    schedule.recordHandDealt(6); // 1
    schedule.recordHandDealt(6); // 2
    expect(schedule.current, GameType.holdem);
    schedule.recordHandDealt(4); // 3, down to 4 players
    expect(schedule.current, GameType.holdem);
    schedule.recordHandDealt(4); // 4 — orbit length is now 4, so this is it
    expect(schedule.current, GameType.omahaHi);
  });
}
