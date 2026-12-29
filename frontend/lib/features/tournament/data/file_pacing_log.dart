import 'dart:convert';
import 'dart:io';

import 'package:monte/features/tournament/domain/pacing_log.dart';

/// Pacing diagnostics as JSON Lines. They are throwaway: analyse them with
/// `tool/pacing_report.dart`, then delete the file.
class FilePacingLog implements PacingLog {
  FilePacingLog(Directory dir) : file = File('${dir.path}/$fileName');

  static const fileName = 'pacing_diagnostics.jsonl';

  /// Stops growing here, so forgotten diagnostics can't fill a disk.
  static const maxBytes = 20 * 1024 * 1024;

  final File file;

  @override
  void add(PacingRound round) {
    try {
      if (file.existsSync() && file.lengthSync() > maxBytes) return;
      file.writeAsStringSync(
        '${jsonEncode(round.toJson())}\n',
        mode: FileMode.append,
      );
    } catch (_) {
      // Diagnostics must never disturb a tournament.
    }
  }

  @override
  List<PacingRound> roundsFor(String tournamentId) {
    try {
      if (!file.existsSync()) return const [];
      return [
        for (final r in read(file))
          if (r.tournamentId == tournamentId) r,
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Every readable round; a half-written line costs only itself.
  static List<PacingRound> read(File file) {
    final out = <PacingRound>[];
    for (final line in file.readAsLinesSync()) {
      try {
        out.add(PacingRound.fromJson(jsonDecode(line) as Map<String, dynamic>));
      } catch (_) {
        continue;
      }
    }
    return out;
  }
}
