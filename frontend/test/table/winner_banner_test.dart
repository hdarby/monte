import 'package:flutter_test/flutter_test.dart';
import 'package:monte/features/table/domain/table_snapshot.dart';
import 'package:monte/features/table/presentation/table_screen.dart';

SeatView _seat(
  String name, {
  int wonAmount = 0,
  int wonNet = 0,
  bool wonIsChop = false,
  String? handLabel,
}) =>
    SeatView(
      id: name,
      name: name,
      isHuman: false,
      stack: 1000,
      currentBet: 0,
      folded: false,
      allIn: false,
      isButton: false,
      isCurrent: false,
      wonAmount: wonAmount,
      wonNet: wonNet,
      wonIsChop: wonIsChop,
      handLabel: handLabel,
    );

String fmt(int n) => '\$$n';

void main() {
  test('no winners returns null', () {
    expect(winnerBannerText([_seat('A')], fmt), isNull);
  });

  test('a single winner is named, not called a chop', () {
    final text = winnerBannerText(
      [_seat('A', wonAmount: 100, wonNet: 100, handLabel: 'Flush')],
      fmt,
    );
    expect(text, 'A wins +\$100 with Flush');
  });

  test('an uncontested pot says the pot was won, with no hand named', () {
    final text = winnerBannerText(
      [_seat('A', wonAmount: 100, wonNet: 60)],
      fmt,
    );
    expect(text, 'A won the pot +\$60');
  });

  test('a true equal-share chop is worded as a chop', () {
    final text = winnerBannerText(
      [
        _seat('A', wonAmount: 50, wonNet: 50, wonIsChop: true),
        _seat('B', wonAmount: 50, wonNet: 50, wonIsChop: true),
      ],
      fmt,
    );
    expect(text, 'Chop: A +\$50  ·  B +\$50');
  });

  test(
    'a multiway pot with a side-pot winner is not called a chop',
    () {
      // A clearly wins the hand (main pot); B merely won a smaller side pot
      // by having put in more money — not a tie with A.
      final text = winnerBannerText(
        [
          _seat('A', wonAmount: 500, wonNet: 500, handLabel: 'Full House'),
          _seat('B', wonAmount: 120, wonNet: 120),
        ],
        fmt,
      );
      expect(text, isNot(contains('Chop')));
      expect(text, 'A wins +\$500 with Full House  ·  +\$120 returned to B');
    },
  );

  test(
    'the biggest net winner is named first even if listed later',
    () {
      final text = winnerBannerText(
        [
          _seat('B', wonAmount: 120, wonNet: 120),
          _seat('A', wonAmount: 500, wonNet: 500),
        ],
        fmt,
      );
      expect(text, startsWith('A wins'));
      expect(text, contains('returned to B'));
    },
  );
}
