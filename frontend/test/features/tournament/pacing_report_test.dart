import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/features/tournament/data/file_pacing_log.dart';
import 'package:monte/features/tournament/domain/pacing_chart.dart';
import 'package:monte/features/tournament/domain/pacing_log.dart';

PacingRound _round({
  required int human,
  required double bg,
  int level = 1,
  PacingMode mode = PacingMode.parallel,
  int failed = 0,
}) => PacingRound(
  atMs: 0,
  tournamentId: 'E1',
  mode: mode,
  level: level,
  tables: 100,
  playersLeft: 900,
  workers: 8,
  totalMs: 2000,
  pausedMs: 0,
  playMs: 1500,
  applyMs: 100,
  applied: 100,
  stale: 0,
  failed: failed,
  skipped: 0,
  humanHands: human,
  backgroundHands: bg,
);

void main() {
  test('each level is credited with the hands it added', () {
    final paces = levelPaces([
      _round(human: 10, bg: 10),
      _round(human: 30, bg: 15, level: 2),
    ]);
    expect(paces[0].you, 10);
    expect(paces[0].flag, PaceFlag.good);
    expect(paces[1].you, 20);
    expect(paces[1].computer, 5);
    expect(paces[1].flag, PaceFlag.critical);
  });

  test('a restored save starting its count again is not negative', () {
    final paces = levelPaces([
      _round(human: 40, bg: 40),
      _round(human: 2, bg: 2, level: 2),
    ]);
    expect(paces[1].you, 2);
    expect(paces[1].computer, 2);
  });

  test('the page shows both phases and flags the trouble', () {
    final html = pacingHtml([
      _round(human: 20, bg: 8),
      _round(human: 20, bg: 8, mode: PacingMode.finishParallel, failed: 3),
    ]);
    expect(html, contains('While you were in'));
    expect(html, contains('After you busted'));
    expect(html, contains('✕ 40%'));
    expect(html, contains('3 hands failed on a worker'));
  });

  test('levels that race by after a bust are called out', () {
    final findings = pacingFindings([
      for (var h = 1; h <= 60; h++) _round(human: h, bg: h.toDouble()),
      _round(human: 61, bg: 61, level: 2),
      for (var i = 0; i < 5; i++)
        _round(human: 61, bg: 61, level: 3, mode: PacingMode.finishParallel),
      _round(human: 61, bg: 61, level: 4, mode: PacingMode.finishParallel),
    ]);
    expect(findings.first.flag, PaceFlag.critical);
    expect(findings.first.title, contains('lasted 5 hands; yours lasted 60'));
  });

  test('the log round-trips and skips a half-written line', () {
    final dir = Directory.systemTemp.createTempSync('pacing');
    addTearDown(() => dir.deleteSync(recursive: true));
    final log = FilePacingLog(dir)..add(_round(human: 3, bg: 2.5));
    log.file.writeAsStringSync('{"at":', mode: FileMode.append);
    final read = FilePacingLog.read(log.file);
    expect(read.single.backgroundHands, 2.5);
    expect(log.roundsFor('E1'), hasLength(1));
    expect(log.roundsFor('other'), isEmpty);
    expect(pacingReport(read), contains('human 3, background 2.5'));
  });
}
