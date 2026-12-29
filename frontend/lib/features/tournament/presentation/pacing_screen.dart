import 'package:material_ui/material_ui.dart';
import 'package:monte/core/theme/app_theme.dart';
import 'package:monte/features/tournament/domain/pacing_chart.dart';
import 'package:monte/features/tournament/domain/pacing_log.dart';

/// The pacing post-mortem shown when a tournament ends: what was noticed, then
/// your table against the computer's, then the computer alone after you busted.
class PacingScreen extends StatelessWidget {
  const PacingScreen({required this.rounds, super.key});

  final List<PacingRound> rounds;

  static const _you = Color(0xFF338CED);

  static Color _colorOf(PaceFlag flag) => switch (flag) {
    PaceFlag.good => const Color(0xFF0AAC23),
    PaceFlag.warning => const Color(0xFFFBB315),
    PaceFlag.critical => const Color(0xFFDC3C3D),
  };

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final paces = levelPaces(rounds);
    final finishes = levelFinishes(rounds);
    return Scaffold(
      backgroundColor: AppTheme.surface,
      appBar: AppBar(title: const Text('Pacing post-mortem')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          for (final f in pacingFindings(rounds)) _finding(f, text),
          if (paces.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text('While you were in: hands per level', style: text.titleMedium),
            const SizedBox(height: 4),
            Text(paceChartHelp, style: text.bodySmall),
            const SizedBox(height: 8),
            _legend([
              (_you, 'You'),
              for (final f in PaceFlag.values)
                (
                  _colorOf(f),
                  'Computer ${f.icon} ${switch (f) {
                    PaceFlag.good => 'within 10%',
                    PaceFlag.warning => '10–25% off',
                    PaceFlag.critical => 'over 25% off',
                  }}',
                ),
            ]),
            _chart([
              for (final p in paces)
                (
                  label: 'L${p.level}',
                  note: p.ratio == null
                      ? ''
                      : '${p.flag.icon} ${(p.ratio! * 100).round()}%',
                  bars: [
                    (value: p.you.toDouble(), color: _you, text: '${p.you}'),
                    (
                      value: p.computer,
                      color: _colorOf(p.flag),
                      text: '${p.computer.round()}',
                    ),
                  ],
                ),
            ]),
          ],
          if (finishes.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text(
              'After you busted: computer only, seconds per round',
              style: text.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(finishChartHelp, style: text.bodySmall),
            const SizedBox(height: 8),
            _legend([
              (_colorOf(PaceFlag.good), '✓ clean'),
              (_colorOf(PaceFlag.warning), '▲ results discarded'),
              (_colorOf(PaceFlag.critical), '✕ failures or one core'),
            ]),
            _chart([
              for (final f in finishes)
                (
                  label: 'L${f.level}',
                  note: '${f.rounds} hands',
                  bars: [
                    (
                      value: f.secondsPerRound,
                      color: _colorOf(f.flag),
                      text: f.secondsPerRound.toStringAsFixed(1),
                    ),
                  ],
                ),
            ]),
          ],
        ],
      ),
    );
  }

  Widget _finding(PaceFinding f, TextTheme text) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
    decoration: BoxDecoration(
      border: Border(left: BorderSide(color: _colorOf(f.flag), width: 4)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${f.flag.icon} ${f.title}', style: text.titleSmall),
        Text(f.meaning, style: text.bodyMedium),
        if (f.suggestion.isNotEmpty)
          Text(
            'Suggestion: ${f.suggestion}',
            style: text.bodyMedium?.copyWith(fontStyle: FontStyle.italic),
          ),
      ],
    ),
  );

  Widget _legend(List<(Color, String)> entries) => Wrap(
    spacing: 16,
    children: [
      for (final (color, label) in entries)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 10, height: 10, color: color),
            const SizedBox(width: 6),
            Text(label),
          ],
        ),
    ],
  );

  Widget _chart(
    List<
      ({
        String label,
        String note,
        List<({double value, Color color, String text})> bars,
      })
    >
    groups,
  ) {
    const height = 180.0;
    var peak = 0.0;
    for (final g in groups) {
      for (final b in g.bars) {
        if (b.value > peak) peak = b.value;
      }
    }
    peak = niceCeiling(peak);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final g in groups)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
              child: Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (final b in g.bars)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 1),
                          child: Column(
                            children: [
                              Text(
                                b.text,
                                style: const TextStyle(fontSize: 11),
                              ),
                              Container(
                                width: 24,
                                height:
                                    height * (b.value < 0 ? 0 : b.value) / peak,
                                decoration: BoxDecoration(
                                  color: b.color,
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(4),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(g.label),
                  Text(g.note, style: const TextStyle(fontSize: 12)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
