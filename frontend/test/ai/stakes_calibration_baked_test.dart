import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/ai/player_profiles.dart';
import 'package:monte/core/domain/ai/profile_calibrator.dart';
import 'package:monte/core/domain/ai/profile_decider.dart';
import 'package:monte/features/tournament/domain/field_builder.dart';

/// Seating a pro whose calibration isn't cached costs ~1.5 s of synchronous
/// simulation, and a tournament field seats dozens of distinct pros at once —
/// measured at ~79 s to create a 500-runner $1,000 event before the stakes
/// variants were baked. `atStakes` moves a profile's targets, and the cache is
/// keyed by the targets, so every lobby buy-in's pressure level needs its own
/// baked entries.
///
/// This fails when a pro, an `atStakes` tweak or a lobby buy-in is added or
/// changed without re-running `dart run tool/bake_stakes_calibration.dart`.
void main() {
  test('every lobby buy-in seats every pro without live calibration', () {
    final missing = <String>[];
    for (final buyIn in FieldBuilder.lobbyBuyIns) {
      final pressure = FieldBuilder.stakesPressure(buyIn);
      for (final p in builtInProfiles) {
        if (isAmateurProfile(p)) continue; // AmateurPolicy never calibrates
        if (!ProfileCalibrator.isCached(p.atStakes(pressure))) {
          missing.add('${p.name} @ \$$buyIn');
        }
      }
    }
    expect(
      missing,
      isEmpty,
      reason:
          '${missing.length} uncached — re-run '
          'dart run tool/bake_stakes_calibration.dart\n'
          '${missing.take(5).join('\n')}',
    );
  });
}
