/// Turns [PacingRound]s into a self-contained HTML page of charts: the human's
/// table against the computer's while they were in, then the computer alone.
library;

import 'package:monte/features/tournament/domain/pacing_log.dart';

/// How far something is from where it should be.
enum PaceFlag {
  good('✓', 'on pace'),
  warning('▲', 'drifting'),
  critical('✕', 'off pace');

  const PaceFlag(this.icon, this.label);
  final String icon;
  final String label;
}

/// The hands one level added, on each side, while the human was playing.
class LevelPace {
  LevelPace(this.level);
  final int level;
  int you = 0;
  double computer = 0;

  /// Computer hands as a fraction of the human's; null if the human played none.
  double? get ratio => you == 0 ? null : computer / you;

  /// Within 10% is on pace; beyond 25% either way the results are suspect.
  PaceFlag get flag {
    final r = ratio;
    if (r == null) return PaceFlag.good;
    final off = (r - 1).abs();
    if (off <= 0.10) return PaceFlag.good;
    return off <= 0.25 ? PaceFlag.warning : PaceFlag.critical;
  }
}

/// One level of the field being finished after the human busted.
class LevelFinish {
  LevelFinish(this.level);
  final int level;
  int rounds = 0;
  int totalMs = 0;
  int playMs = 0;
  int applied = 0;
  int stale = 0;
  int failed = 0;

  /// Rounds played on one core although the field was big enough for several.
  int singleCore = 0;
  int playersLeft = 0;

  double get secondsPerRound => rounds == 0 ? 0 : totalMs / rounds / 1000;

  PaceFlag get flag => failed > 0 || singleCore > 0
      ? PaceFlag.critical
      : stale > 0
      ? PaceFlag.warning
      : PaceFlag.good;

  String get note => [
    if (failed > 0) '$failed hands failed on a worker',
    if (singleCore > 0) '$singleCore rounds fell back to one core',
    if (stale > 0) '$stale results discarded as stale',
  ].join(', ');
}

/// One thing the post-mortem noticed: what, what it means for the results, and
/// what could be done.
class PaceFinding {
  const PaceFinding(
    this.flag,
    this.title,
    this.meaning, [
    this.suggestion = '',
  ]);
  final PaceFlag flag;
  final String title;
  final String meaning;
  final String suggestion;
}

/// How to read each chart.
const paceChartHelp =
    'Each pair of bars is one blind level. Blue is the hands you played; the '
    'bar beside it is what an average computer table played in the same level. '
    'Equal heights are good. A shorter computer bar means the rest of the field '
    'saw fewer hands than you, so its stacks and knockouts lag behind.';
const finishChartHelp =
    'After you bust the computer plays the rest alone. Each bar is the time one '
    'round (a hand at every table) took in that level. Shorter only means you '
    'wait less; it says nothing about accuracy. The colour does: anything but '
    'green means some hands were lost or played the slow way.';

/// What the rounds of one tournament say, worst first.
List<PaceFinding> pacingFindings(List<PacingRound> rounds) {
  final out = <PaceFinding>[];
  final paces = levelPaces(rounds);
  final live = [
    for (final r in rounds)
      if (!_isFinish(r.mode)) r,
  ];
  final you = paces.fold(0, (a, p) => a + p.you);
  if (you > 0) {
    final computer = paces.fold(0.0, (a, p) => a + p.computer);
    final total = LevelPace(0)
      ..you = you
      ..computer = computer;
    final percent = (total.ratio! * 100).round();
    final meanRound =
        live.fold(0, (a, r) => a + r.totalMs - r.pausedMs) / live.length / 1000;
    out.add(
      PaceFinding(
        total.flag,
        'Computer tables played $percent% as many hands as you',
        total.flag == PaceFlag.good
            ? 'Stacks and knockouts across the field are a fair comparison '
                  'with your table.'
            : total.ratio! < 1
            ? 'The field is behind: fewer knockouts and smaller stacks '
                  'elsewhere than there should be.'
            : 'The field ran ahead of you.',
        total.flag == PaceFlag.good || total.ratio! > 1
            ? ''
            : 'A round of computer tables took '
                  '${meanRound.toStringAsFixed(1)}s. Hands you finish faster '
                  'than that cannot all be matched. The next gain would come '
                  'from making each computer hand cheaper to play.',
      ),
    );
  }

  // Levels wholly after the bust: the first and last are only partly theirs.
  final finishes = levelFinishes(rounds);
  final liveLevels = {for (final p in paces) p.level};
  final whole = [
    for (var i = 0; i < finishes.length - 1; i++)
      if (!liveLevels.contains(finishes[i].level)) finishes[i].rounds,
  ]..sort();
  final yours = [for (var i = 0; i < paces.length - 1; i++) paces[i].you]
    ..sort();
  if (whole.isNotEmpty && yours.isNotEmpty) {
    final theirs = whole[whole.length ~/ 2];
    final mine = yours[yours.length ~/ 2];
    final compare = LevelPace(0)
      ..you = mine
      ..computer = theirs.toDouble();
    if (compare.flag != PaceFlag.good) {
      out.add(
        PaceFinding(
          compare.flag,
          'After you busted, a level lasted $theirs hands; yours lasted $mine',
          theirs < mine
              ? 'Blinds rose much faster than while you were playing, so the '
                    'finishing order owes more to luck than it should.'
              : 'Blinds rose more slowly than while you were playing.',
          'The clock after a bust is meant to follow your own pace, so keep '
              'this diagnostics file and have it investigated.',
        ),
      );
    }
  }

  final failed = rounds.fold(0, (a, r) => a + r.failed);
  if (failed > 0) {
    out.add(
      PaceFinding(
        PaceFlag.critical,
        '$failed hands failed on a worker',
        'They were replayed on the main core, so none were lost, but it slows '
            'every round and points to a bug.',
        'Keep this diagnostics file and have the error investigated.',
      ),
    );
  }
  final stale = rounds.fold(0, (a, r) => a + r.stale);
  final applied = rounds.fold(0, (a, r) => a + r.applied);
  if (stale > 0 && stale > applied * 0.01) {
    out.add(
      PaceFinding(
        PaceFlag.warning,
        '$stale computed hands were thrown away',
        'Their table changed while they were being played. No chips are lost, '
            'but those tables missed a hand.',
        'Rebalance only between batches if this keeps growing.',
      ),
    );
  }
  if (out.every((f) => f.flag == PaceFlag.good)) {
    out.add(
      const PaceFinding(
        PaceFlag.good,
        'No pacing problems found',
        'Nothing here suggests the other tables are unreliable.',
      ),
    );
  }
  out.sort((a, b) => b.flag.index.compareTo(a.flag.index));
  return out;
}

bool _isFinish(PacingMode m) =>
    m == PacingMode.finishSerial || m == PacingMode.finishParallel;

/// Each level's hands while the human was in. The log holds running totals, so
/// a level's share is what was added across its rounds; a total that drops
/// means a restored save started counting again.
List<LevelPace> levelPaces(List<PacingRound> rounds) {
  final out = <int, LevelPace>{};
  var human = 0;
  var background = 0.0;
  for (final r in rounds) {
    if (_isFinish(r.mode)) continue;
    final pace = out[r.level] ??= LevelPace(r.level);
    pace.you += r.humanHands >= human ? r.humanHands - human : r.humanHands;
    // Table breaks can nudge the mean down a little; only a restore resets it.
    if (r.humanHands < human) background = 0;
    pace.computer += r.backgroundHands - background;
    human = r.humanHands;
    background = r.backgroundHands;
  }
  return out.values.toList();
}

List<LevelFinish> levelFinishes(List<PacingRound> rounds) {
  final out = <int, LevelFinish>{};
  for (final r in rounds) {
    if (!_isFinish(r.mode)) continue;
    final f = out[r.level] ??= LevelFinish(r.level);
    f
      ..rounds += 1
      ..totalMs += r.totalMs
      ..playMs += r.playMs
      ..applied += r.applied
      ..stale += r.stale
      ..failed += r.failed
      ..playersLeft = r.playersLeft;
    // Below a couple of dozen tables one core is the intended path.
    if (r.mode == PacingMode.finishSerial && r.tables >= 48 && r.workers > 0) {
      f.singleCore++;
    }
  }
  return out.values.toList();
}

String pacingHtml(Iterable<PacingRound> rounds) {
  final byTournament = <String, List<PacingRound>>{};
  for (final r in rounds) {
    (byTournament[r.tournamentId] ??= []).add(r);
  }
  final body = StringBuffer();
  if (byTournament.isEmpty) body.write('<p>No pacing rounds recorded.</p>');
  for (final entry in byTournament.entries) {
    body.write('<h2>Tournament ${_escape(entry.key)}</h2>');
    for (final f in pacingFindings(entry.value)) {
      body.write(
        '<div class="finding ${f.flag.name}"><b>${f.flag.icon} '
        '${_escape(f.title)}</b><br>${_escape(f.meaning)}'
        '${f.suggestion.isEmpty ? '' : '<br><i>Suggestion: ${_escape(f.suggestion)}</i>'}'
        '</div>',
      );
    }
    final paces = levelPaces(entry.value);
    if (paces.isNotEmpty) body.write(_paceSection(paces));
    final finishes = levelFinishes(entry.value);
    if (finishes.isNotEmpty) body.write(_finishSection(finishes));
  }
  return '<!doctype html><meta charset="utf-8"><title>Pacing diagnostics</title>'
      '<style>$_css</style><body>$body</body>';
}

String _paceSection(List<LevelPace> paces) {
  final chart = _bars(
    groups: [
      for (final p in paces)
        (
          label: 'L${p.level}',
          sub: p.ratio == null
              ? ''
              : '${p.flag.icon} ${(p.ratio! * 100).round()}%',
          subClass: p.flag.name,
          bars: [
            (
              value: p.you.toDouble(),
              cls: 'you',
              tip: 'Level ${p.level}: you played ${p.you} hands',
            ),
            (
              value: p.computer,
              cls: p.flag.name,
              tip:
                  'Level ${p.level}: computer tables averaged '
                  '${p.computer.toStringAsFixed(1)} hands (${p.flag.label})',
            ),
          ],
        ),
    ],
  );
  return '<h3>While you were in: hands per level</h3>'
      '<p class="help">$paceChartHelp</p>'
      '<p class="legend"><span><i class="you"></i>You</span>'
      '<span>Computer tables:</span>'
      '<span><i class="good"></i>✓ within 10%</span>'
      '<span><i class="warning"></i>▲ 10–25% off</span>'
      '<span><i class="critical"></i>✕ over 25% off</span></p>'
      '$chart'
      '${_table(['Level', 'You', 'Computer', 'Computer ÷ you', 'Status'], [
        for (final p in paces) ['${p.level}', '${p.you}', p.computer.toStringAsFixed(1), p.ratio == null ? '–' : '${(p.ratio! * 100).round()}%', '${p.flag.icon} ${p.flag.label}'],
      ])}';
}

String _finishSection(List<LevelFinish> finishes) {
  final chart = _bars(
    groups: [
      for (final f in finishes)
        (
          label: 'L${f.level}',
          sub: f.flag == PaceFlag.good ? '' : f.flag.icon,
          subClass: f.flag.name,
          bars: [
            (
              value: f.secondsPerRound,
              cls: f.flag.name,
              tip:
                  'Level ${f.level}: ${f.secondsPerRound.toStringAsFixed(2)}s '
                  'per round, ${f.playersLeft} players left'
                  '${f.note.isEmpty ? '' : ' — ${f.note}'}',
            ),
          ],
        ),
    ],
  );
  final total = finishes.fold(0, (a, f) => a + f.totalMs);
  return '<h3>After you busted: computer only, seconds per round</h3>'
      '<p class="help">$finishChartHelp</p>'
      '<p class="legend"><span><i class="good"></i>✓ clean</span>'
      '<span><i class="warning"></i>▲ results discarded</span>'
      '<span><i class="critical"></i>✕ failures or one-core fallback</span>'
      '<span>Total ${(total / 60000).toStringAsFixed(1)} min</span></p>'
      '$chart'
      '${_table(['Level', 'Rounds', 'Players left', 's / round', 'Hands', 'Hands / s', 'Status'], [
        for (final f in finishes) ['${f.level}', '${f.rounds}', '${f.playersLeft}', f.secondsPerRound.toStringAsFixed(2), '${f.applied}', f.playMs == 0 ? '–' : '${(f.applied * 1000 / f.playMs).round()}', '${f.flag.icon} ${f.note.isEmpty ? 'clean' : f.note}'],
      ])}';
}

/// The next 4, 10, 20, 40, 100… at or above [v], so quarters label cleanly.
double niceCeiling(double v) {
  var step = 1.0;
  while (true) {
    for (final m in const [4, 8, 20]) {
      if (v <= m * step) return m * step;
    }
    step *= 10;
  }
}

typedef _Bar = ({double value, String cls, String tip});
typedef _Group = ({String label, String sub, String subClass, List<_Bar> bars});

String _bars({required List<_Group> groups}) {
  const plot = 220.0, left = 44.0, top = 16.0, barW = 22.0, gap = 2.0;
  final perGroup = groups.first.bars.length;
  final groupW = perGroup * (barW + gap) + 34;
  final width = left + groups.length * groupW + 10;
  var peak = 0.0;
  for (final g in groups) {
    for (final b in g.bars) {
      if (b.value > peak) peak = b.value;
    }
  }
  peak = niceCeiling(peak);
  double y(double v) => top + plot - plot * v / peak;

  final s = StringBuffer(
    '<div class="scroll"><svg width="${width.round()}" height="290" role="img">',
  );
  for (var i = 0; i <= 4; i++) {
    final v = peak * i / 4;
    s.write(
      '<line class="grid" x1="$left" x2="$width" y1="${y(v)}" y2="${y(v)}"/>'
      '<text class="axis" x="${left - 6}" y="${y(v) + 4}" '
      'text-anchor="end">${v.toStringAsFixed(peak < 8 ? 1 : 0)}</text>',
    );
  }
  for (var i = 0; i < groups.length; i++) {
    final g = groups[i];
    final x0 = left + i * groupW + 16;
    for (var j = 0; j < g.bars.length; j++) {
      final b = g.bars[j];
      final x = x0 + j * (barW + gap);
      final h = plot * (b.value < 0 ? 0 : b.value) / peak;
      final r = h < 4 ? h : 4.0;
      final base = top + plot;
      s.write(
        '<path class="${b.cls}" d="M$x,$base v${-(h - r)} '
        'q0,${-r} $r,${-r} h${barW - 2 * r} q$r,0 $r,$r v${h - r} z">'
        '<title>${_escape(b.tip)}</title></path>',
      );
    }
    final mid = x0 + (perGroup * (barW + gap) - gap) / 2;
    s.write(
      '<text class="axis" x="$mid" y="${top + plot + 18}" '
      'text-anchor="middle">${g.label}</text>'
      '<text class="flag ${g.subClass}-ink" x="$mid" y="${top + plot + 36}" '
      'text-anchor="middle">${g.sub}</text>',
    );
  }
  s.write('</svg></div>');
  return s.toString();
}

String _table(List<String> head, List<List<String>> rows) =>
    '<details><summary>Table</summary><table><tr>'
    '${head.map((h) => '<th>$h</th>').join()}</tr>'
    '${rows.map((r) => '<tr>${r.map((c) => '<td>${_escape(c)}</td>').join()}</tr>').join()}'
    '</table></details>';

String _escape(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

// Blue is "you"; the computer's bars wear the status colours, always with an
// icon alongside so colour is never the only signal.
const _css = '''
:root{color-scheme:light dark;--surface:#fff;--ink:#191919;--muted:#666;
--grid:#e6e6e6;--you:#257de0;--good:#0aac23;--warning:#fbb315;--critical:#dc3c3d}
@media (prefers-color-scheme:dark){:root{--surface:#191919;--ink:#efefef;
--muted:#9c9c9c;--grid:#333;--you:#338ced}}
body{background:var(--surface);color:var(--ink);font:14px system-ui;margin:24px}
.legend{display:flex;gap:16px;flex-wrap:wrap;color:var(--muted)}
.legend i{display:inline-block;width:10px;height:10px;border-radius:2px;
margin-right:6px}
i.you{background:var(--you)}i.good{background:var(--good)}
i.warning{background:var(--warning)}i.critical{background:var(--critical)}
.scroll{overflow-x:auto}
path.you{fill:var(--you)}path.good{fill:var(--good)}
path.warning{fill:var(--warning)}path.critical{fill:var(--critical)}
.grid{stroke:var(--grid)}
.axis,.flag{fill:var(--muted);font-size:12px}
.flag{fill:var(--ink)}
table{border-collapse:collapse;margin-top:8px}
.help{color:var(--muted);max-width:70ch}
.finding{border-left:4px solid var(--good);padding:6px 12px;margin:10px 0;
max-width:70ch}
.finding.warning{border-color:var(--warning)}
.finding.critical{border-color:var(--critical)}
td,th{border-bottom:1px solid var(--grid);padding:4px 12px;text-align:right}
''';
