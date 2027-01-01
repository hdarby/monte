// ignore_for_file: avoid_print
//
// Prints the after-tournament report on how you play, for your latest event.
//
//   dart run tool/human_profile.dart [app-support-dir]
import 'dart:io';

import 'package:monte/core/domain/ai/home_game_profiles.dart';
import 'package:monte/core/domain/ai/player_profiles.dart';
import 'package:monte/features/eval_history/data/file_eval_history_store.dart';
import 'package:monte/features/eval_history/domain/play_report.dart';

Future<void> main(List<String> args) async {
  final dir = args.isNotEmpty
      ? args.first
      : '${Platform.environment['HOME']}/Library/Containers/com.monteapp.monte'
            '/Data/Library/Application Support/com.monteapp.monte';
  final hands = await FileEvalHistoryStore(Directory(dir)).loadHumanHands();
  if (hands.isEmpty) return print('No hands of yours recorded yet.');
  print(
    PlayReport.markdown(
      hands,
      eventId: hands.last.sessionId ?? '',
      amateurIds: {for (final p in homeGameProfiles) p.id},
      proIds: {for (final p in builtInProfiles) p.id},
    ),
  );
}
