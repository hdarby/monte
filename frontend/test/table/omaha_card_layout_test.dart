import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monte/features/table/domain/table_snapshot.dart';
import 'package:monte/features/table/presentation/widgets/player_seat.dart';
import 'package:monte/features/table/presentation/widgets/playing_card_widget.dart';

import '../_helpers.dart';

Future<void> _pumpSeat(WidgetTester tester, SeatView seat) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: Center(child: PlayerSeat(seat: seat)),
    ),
  ),
);

void main() {
  testWidgets(
    'a revealed Omaha hand renders all 4 cards, stacked into 2 columns',
    (tester) async {
      await _pumpSeat(
        tester,
        SeatView(
          id: 'b',
          name: 'Bot',
          isHuman: false,
          stack: 900,
          currentBet: 0,
          folded: false,
          allIn: false,
          isButton: false,
          isCurrent: false,
          wonAmount: 0,
          holeCards: cards('Ah Kh Ac Kc'),
        ),
      );
      await tester.pump();

      final widgets = tester
          .widgetList<PlayingCardWidget>(find.byType(PlayingCardWidget))
          .toList();
      expect(widgets, hasLength(4));
      // Grouped-by-suit display: a double-suited hand pairs each suit together
      // rather than rendering in raw deal order.
      final shown = widgets.map((w) => w.card!.code).toSet();
      expect(shown, {'Ah', 'Kh', 'Ac', 'Kc'});

      // Two columns of two means two distinct x-positions among the 4 cards.
      final positions = widgets
          .map((w) => tester.getTopLeft(find.byWidget(w)).dx)
          .toSet();
      expect(
        positions.length,
        2,
        reason: 'should lay out as 2 columns, not 4 in a row',
      );
    },
  );

  testWidgets('suited pairs land in the same column', (tester) async {
    await _pumpSeat(
      tester,
      SeatView(
        id: 'b',
        name: 'Bot',
        isHuman: false,
        stack: 900,
        currentBet: 0,
        folded: false,
        allIn: false,
        isButton: false,
        isCurrent: false,
        wonAmount: 0,
        // One suited pair (hearts) plus two offsuit singles.
        holeCards: cards('Ah Kh 7c 2d'),
      ),
    );
    await tester.pump();

    final widgets = tester
        .widgetList<PlayingCardWidget>(find.byType(PlayingCardWidget))
        .toList();
    final byX = <double, List<String>>{};
    for (final w in widgets) {
      final x = tester.getTopLeft(find.byWidget(w)).dx;
      (byX[x] ??= []).add(w.card!.code);
    }
    expect(
      byX.values,
      contains(containsAll(['Ah', 'Kh'])),
      reason: 'the suited pair should share a column',
    );
  });
}
