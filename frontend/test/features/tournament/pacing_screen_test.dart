import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monte/features/tournament/domain/pacing_log.dart';
import 'package:monte/features/tournament/presentation/pacing_screen.dart';

PacingRound _round(int level, int human, PacingMode mode) => PacingRound(
  atMs: 0,
  tournamentId: 'E1',
  mode: mode,
  level: level,
  tables: 100,
  playersLeft: 900,
  workers: 8,
  totalMs: 4000,
  pausedMs: 0,
  playMs: 3900,
  applyMs: 10,
  applied: 100,
  stale: 0,
  failed: 0,
  skipped: 0,
  humanHands: human,
  backgroundHands: human * 0.6,
);

void main() {
  testWidgets('shows the findings and both charts', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PacingScreen(
          rounds: [
            _round(1, 20, PacingMode.parallel),
            _round(1, 20, PacingMode.finishParallel),
          ],
        ),
      ),
    );
    expect(find.textContaining('60% as many hands'), findsOneWidget);
    expect(find.textContaining('While you were in'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pump();
    expect(find.textContaining('After you busted'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
