// ignore_for_file: avoid_print
//
// Fidelity sweep: seats the named profiles six to a table, simulates seeded
// hands, and compares what each profile DID with what its profile says it
// should do (VPIP / PFR), plus the conditional stats that have no authored
// reference (c-bet, fold-to-c-bet, check-raise, fold-to-3-bet).
//
//   dart run tool/fidelity_sweep.dart [options]
//
//   --hands=N     hands per table            (default 1000)
//   --tables=N    cap on tables simulated    (default: whole roster)
//   --seed=N      base deck seed             (default 1000)
//   --only=TEXT   only profiles whose name contains TEXT (case-insensitive),
//                 seated together; handy for "how is Negreanu doing?"
//   --out=PATH    also write the table as pipe-separated text
//
// Cost: ~40 s per 1,500-hand table (~16 min for the full 185-profile roster at
// 1,000 hands). A profile's numbers depend partly on who sat with it, so a run
// is only comparable to another run with the same --seed/--hands/--only.
//
// Verdicts only exist where the profile authors a target. A gap is "drifting"
// only past 2 standard errors on >= 30 hands; postflop stats are reported but
// never judged (no sourced reference). See FidelityReport.
import 'dart:io';
import 'dart:math';

import 'package:monte/core/domain/ai/bot_spec.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/ai/player_profiles.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'package:monte/features/eval_history/domain/eval_hand.dart';
import 'package:monte/features/eval_history/domain/eval_metrics.dart';
import 'package:monte/features/eval_history/domain/fidelity_report.dart';
import 'package:monte/features/table/data/local_game_repository.dart';

const _tableSize = 6;

Future<void> main(List<String> args) async {
  final opts = <String, String>{
    for (final a in args)
      if (a.startsWith('--') && a.contains('='))
        a.substring(2, a.indexOf('=')): a.substring(a.indexOf('=') + 1),
  };
  final hands = int.parse(opts['hands'] ?? '1000');
  final seed = int.parse(opts['seed'] ?? '1000');
  final only = opts['only']?.toLowerCase();

  final List<PlayerProfile> roster = only == null
      ? builtInProfiles
      : [
          for (final p in builtInProfiles)
            if (p.name.toLowerCase().contains(only)) p,
        ];
  if (roster.length < 2) {
    stderr.writeln(
      'Need at least 2 profiles; --only="$only" matched '
      '${roster.length}.',
    );
    exit(64);
  }
  final maxTables = (roster.length / _tableSize).ceil();
  final tables = min(int.parse(opts['tables'] ?? '$maxTables'), maxTables);

  final metrics = <ModelMetrics>[];
  final clock = Stopwatch()..start();
  for (var t = 0; t < tables; t++) {
    final group = roster.skip(t * _tableSize).take(_tableSize).toList();
    if (group.length < 2) break; // a lone leftover can't play a table
    final recorded = <EvalHand>[];
    final repo = LocalGameRepository(
      config: TableConfig(
        allBots: true,
        playerCount: group.length,
        botThinkTime: Duration.zero,
        rotateButton: true,
        deckBuilder: () => Deck(random: Random(seed + t)),
        seatBots: [for (final p in group) BotSpec(profile: p)],
        onEvalHandRecorded: recorded.add,
      ),
    );
    await repo.simulate(hands);
    repo.dispose();
    metrics.addAll(EvalMetrics.byModel(recorded).values);
    stderr.writeln('table ${t + 1}/$tables done (${clock.elapsed.inSeconds}s)');
  }

  final lines = _render(metrics);
  print(lines.join('\n'));
  _summary(metrics);
  final out = opts['out'];
  if (out != null) File(out).writeAsStringSync('${lines.join('\n')}\n');
}

String _f(double? v) => v == null ? '-' : v.toStringAsFixed(1);

FidelityStat _stat(FidelityReport r, String name) =>
    r.stats.firstWhere((s) => s.name == name);

List<String> _render(List<ModelMetrics> metrics) => [
  'profile|hands|VPIP m/t|PFR m/t|verdicts|cbet|f2cbet|xr|f3b',
  for (final m in metrics) _row(m),
];

String _row(ModelMetrics m) {
  final r = FidelityReport.of(m);
  final v = _stat(r, 'VPIP'), p = _stat(r, 'PFR');
  return '${m.modelLabel}|${m.hands}'
      '|${_f(v.measured)}/${_f(v.target)}|${_f(p.measured)}/${_f(p.target)}'
      '|${v.verdict.name},${p.verdict.name}'
      '|${_f(m.cbetPct)}|${_f(m.foldToCbet)}'
      '|${_f(m.checkRaisePct)}|${_f(m.foldToThreeBet)}';
}

void _summary(List<ModelMetrics> metrics) {
  final reports = [for (final m in metrics) FidelityReport.of(m)];
  void line(String stat) {
    final judged = [
      for (final r in reports)
        if (_stat(r, stat).target != null &&
            _stat(r, stat).verdict != FidelityVerdict.inconclusive)
          _stat(r, stat),
    ];
    if (judged.isEmpty) return;
    final deltas = [for (final s in judged) s.measured - s.target!];
    final drifting = judged
        .where((s) => s.verdict == FidelityVerdict.drifting)
        .length;
    final mean = deltas.reduce((a, b) => a + b) / deltas.length;
    final under = deltas.where((d) => d < 0).length;
    print(
      '$stat: $drifting/${judged.length} drifting, mean gap '
      '${mean.toStringAsFixed(1)} pts, under target for '
      '$under/${judged.length}',
    );
  }

  print('');
  line('VPIP');
  line('PFR');
}
