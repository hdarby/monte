import 'package:flutter_test/flutter_test.dart';
import 'package:monte/features/tournament/presentation/widgets/tournament_hud.dart';

void main() {
  group('nextPayJump', () {
    // Index 0 = 1st place. A typical flat-then-stepped payout table.
    const payouts = [1000, 600, 400, 250, 250, 250, 150, 150, 150, 150];

    test('finds the next place where the payout steps up', () {
      // 8 players left: whoever busts next takes 8th (150). 7th also pays
      // 150 (flat), but 6th pays 250 — 2 more bustouts away.
      final jump = nextPayJump(payouts, 8);
      expect(jump, isNotNull);
      expect(jump!.bustsUntilJump, 2);
      expect(jump.newAmount, 250);
    });

    test('one more bustout away from the next tier', () {
      // 5 left: next bust takes 5th (250). 4th also pays 250 — flat, not a
      // jump — but 3rd (400) is, one further bustout away.
      final jump = nextPayJump(payouts, 5);
      expect(jump, isNotNull);
      expect(jump!.bustsUntilJump, 2);
      expect(jump.newAmount, 400);
    });

    test('heads-up: the only jump left is to 1st', () {
      final jump = nextPayJump(payouts, 2);
      expect(jump, isNotNull);
      expect(jump!.bustsUntilJump, 1);
      expect(jump.newAmount, 1000);
    });

    test('not yet in the money returns null', () {
      expect(nextPayJump(payouts, payouts.length + 1), isNull);
    });

    test('an empty payout table returns null', () {
      expect(nextPayJump(const [], 5), isNull);
    });
  });
}
