import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monte/features/tournament/presentation/widgets/resolving_field_banner.dart';

void main() {
  testWidgets('shows finish place, prize, and a bust-hand review button', (
    tester,
  ) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: ResolvingFieldBanner(
          playersLeft: 42,
          topChipLeaders: const [],
          yourPlace: 37,
          yourPrize: 250,
          onShowBustHand: () => tapped = true,
        ),
      ),
    );

    expect(find.textContaining('37th'), findsOneWidget);
    expect(find.textContaining('250'), findsOneWidget);
    expect(find.text('Review the hand that busted you'), findsOneWidget);

    await tester.tap(find.text('Review the hand that busted you'));
    expect(tapped, isTrue);
  });

  testWidgets('hides the prize when there is none and the button when null', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ResolvingFieldBanner(
          playersLeft: 42,
          topChipLeaders: const [],
          yourPlace: 42,
          yourPrize: 0,
        ),
      ),
    );

    expect(find.textContaining('42nd'), findsOneWidget);
    expect(find.textContaining('\$'), findsNothing);
    expect(find.text('Review the hand that busted you'), findsNothing);
  });
}
