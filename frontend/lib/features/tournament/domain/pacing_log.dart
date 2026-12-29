/// Diagnostics for how fast a tournament's unwatched tables are being played:
/// one [PacingRound] per round, kept so a pacing problem can be analysed after
/// the fact (`dart run tool/pacing_report.dart`) instead of inferred from a
/// single number on the recap.
library;

/// How a round's hands were played.
enum PacingMode {
  /// Between the human's hands, on the main isolate.
  serial,

  /// Between the human's hands, on the worker isolates.
  parallel,

  /// Finishing the field after the human busted, on the main isolate.
  finishSerial,

  /// Finishing the field after the human busted, on the worker isolates.
  finishParallel,
}

/// What one round cost and achieved. Times are wall-clock milliseconds.
class PacingRound {
  const PacingRound({
    required this.atMs,
    required this.tournamentId,
    required this.mode,
    required this.level,
    required this.tables,
    required this.playersLeft,
    required this.workers,
    required this.totalMs,
    required this.pausedMs,
    required this.playMs,
    required this.applyMs,
    required this.applied,
    required this.stale,
    required this.failed,
    required this.skipped,
    required this.humanHands,
    required this.backgroundHands,
  });

  factory PacingRound.fromJson(Map<String, dynamic> j) => PacingRound(
    atMs: j['at'] as int,
    tournamentId: j['id'] as String,
    mode: PacingMode.values.byName(j['mode'] as String),
    level: j['level'] as int,
    tables: j['tables'] as int,
    playersLeft: j['left'] as int,
    workers: j['workers'] as int,
    totalMs: j['total'] as int,
    pausedMs: j['paused'] as int,
    playMs: j['play'] as int,
    applyMs: j['apply'] as int,
    applied: j['applied'] as int,
    stale: j['stale'] as int,
    failed: j['failed'] as int,
    skipped: j['skipped'] as int,
    humanHands: j['human'] as int,
    backgroundHands: (j['bg'] as num).toDouble(),
  );

  Map<String, dynamic> toJson() => {
    'at': atMs,
    'id': tournamentId,
    'mode': mode.name,
    'level': level,
    'tables': tables,
    'left': playersLeft,
    'workers': workers,
    'total': totalMs,
    'paused': pausedMs,
    'play': playMs,
    'apply': applyMs,
    'applied': applied,
    'stale': stale,
    'failed': failed,
    'skipped': skipped,
    'human': humanHands,
    'bg': backgroundHands,
  };

  /// When the round ended.
  final int atMs;
  final String tournamentId;
  final PacingMode mode;
  final int level;

  /// Tables and players remaining when it ended.
  final int tables;
  final int playersLeft;
  final int workers;

  final int totalMs;

  /// Part of [totalMs] spent held by a pause.
  final int pausedMs;

  /// Time playing hands (waiting on workers, when parallel) and applying the
  /// results. What's left of [totalMs] is yielding, pacing and bookkeeping.
  final int playMs;
  final int applyMs;

  /// Hands that counted, results thrown away because the table had changed,
  /// and hands a worker failed on.
  final int applied;
  final int stale;
  final int failed;

  /// Human hands since the previous round during which no new round could
  /// start because one was still running.
  final int skipped;

  /// The human's hand count and the mean background table's, at round end.
  final int humanHands;
  final double backgroundHands;
}

/// Somewhere to put [PacingRound]s.
abstract class PacingLog {
  void add(PacingRound round);

  /// Everything recorded for one tournament, oldest first.
  List<PacingRound> roundsFor(String tournamentId);
}

/// A readable summary of [rounds]: per tournament, per level and mode.
String pacingReport(Iterable<PacingRound> rounds) {
  final groups = <String, List<PacingRound>>{};
  for (final r in rounds) {
    (groups['${r.tournamentId}|${r.level}|${r.mode.name}'] ??= []).add(r);
  }
  if (groups.isEmpty) return 'No pacing rounds recorded.';

  final out = StringBuffer();
  String? tournament;
  for (final group in groups.values) {
    final first = group.first;
    final last = group.last;
    if (first.tournamentId != tournament) {
      tournament = first.tournamentId;
      out.writeln('Tournament $tournament');
    }
    int sum(int Function(PacingRound) f) => group.fold(0, (a, r) => a + f(r));
    final n = group.length;
    final total = sum((r) => r.totalMs);
    final paused = sum((r) => r.pausedMs);
    final play = sum((r) => r.playMs);
    final apply = sum((r) => r.applyMs);
    final applied = sum((r) => r.applied);
    String secs(num ms) => (ms / 1000).toStringAsFixed(1);

    out
      ..writeln(
        '  level ${first.level} ${first.mode.name}: $n rounds, '
        'tables ${first.tables}->${last.tables}, '
        'players ${first.playersLeft}->${last.playersLeft}, '
        '${first.workers} workers',
      )
      ..writeln(
        '    per round ${secs(total / n)}s '
        '(play ${secs(play / n)}, apply ${secs(apply / n)}, '
        'paused ${secs(paused / n)}, '
        'other ${secs((total - paused - play - apply) / n)}); '
        'all rounds ${secs(total)}s',
      )
      ..writeln(
        '    hands $applied, stale ${sum((r) => r.stale)}, '
        'failed ${sum((r) => r.failed)}, '
        '${play == 0 ? '-' : (applied * 1000 / play).round()} hands/s',
      );
    if (first.mode == PacingMode.serial || first.mode == PacingMode.parallel) {
      final human = last.humanHands;
      final ratio = human == 0
          ? '-'
          : '${(100 * last.backgroundHands / human).round()}%';
      out.writeln(
        '    pace at end: human $human, background '
        '${last.backgroundHands.toStringAsFixed(1)} ($ratio); '
        'human hands with no new round ${sum((r) => r.skipped)}',
      );
    }
  }
  return out.toString();
}
