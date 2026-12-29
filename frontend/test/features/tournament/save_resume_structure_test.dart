import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/ai/player_profiles.dart';
import 'package:monte/core/domain/engine/game_type.dart';
import 'package:monte/features/tournament/data/tournament_controller.dart';
import 'package:monte/features/tournament/domain/tournament_preset.dart';
import 'package:monte/features/tournament/domain/tournament_save.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';

/// A resumed tournament must be the one that was saved: same event, ladder,
/// stack, price, pacing, variant and re-entry window.
void main() {
  List<List<int?>> rungs(TournamentStructure s) => [
    for (final l in s.levels)
      [l.smallBlind, l.bigBlind, l.ante, l.durationMinutes, l.durationHands],
  ];

  for (final preset in TournamentPreset.values) {
    // The lobby always sets the level length; the preset's own hand clock is
    // the other way a tournament can be built.
    for (final lobbyMinutes in [8, null]) {
      final pace = lobbyMinutes == null ? 'hand clock' : '$lobbyMinutes min';
      test('${preset.label}, $pace, resumes as saved', () {
        var structure = preset.structure.withGameFormat(GameFormat.mixed);
        if (lobbyMinutes != null) {
          structure = structure.withLevelMinutes(lobbyMinutes);
        }
        final buyIn = preset.buyInFor(500);
        final original = TournamentController.create(
          structure: structure,
          entrants: 9,
          buyIn: buyIn,
          tableSize: 9,
          seed: 5,
          humanSeat: true,
          botProfiles: builtInProfiles.take(8).toList(),
        );
        addTearDown(original.dispose);
        original.state.levelIndex = 6;

        final save = TournamentSave.fromJson(
          jsonDecode(jsonEncode(original.saveAs('x').toJson()))
              as Map<String, dynamic>,
        );
        final resumed = TournamentController.restore(save);
        addTearDown(resumed.dispose);
        final got = resumed.state.structure;

        expect(got.name, structure.name);
        expect(rungs(got), rungs(structure));
        expect(got.clockMode, structure.clockMode);
        expect(got.startingStack, structure.startingStack);
        expect(got.reentryLevelCutoff, structure.reentryLevelCutoff);
        expect(got.gameFormat, GameFormat.mixed);
        expect(resumed.state.buyIn, buyIn);
        expect(resumed.state.levelIndex, 6);
        expect(
          resumed.state.currentLevel.bigBlind,
          original.state.currentLevel.bigBlind,
        );
        expect(
          [for (final p in resumed.state.players.values) p.chips],
          [for (final p in original.state.players.values) p.chips],
        );
      });
    }
  }
}
