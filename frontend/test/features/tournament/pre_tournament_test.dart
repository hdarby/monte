import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/ai/player_profiles.dart';
import 'package:monte/features/tournament/domain/pre_tournament.dart';
import 'package:monte/features/tournament/domain/tournament_result.dart';
import 'package:monte/features/tournament/domain/tournament_snapshot.dart';

TournamentFinish _f(
  String id,
  String name,
  int place,
  int prize, {
  bool human = false,
  bool generated = false,
}) => TournamentFinish(
  profileId: id,
  name: name,
  place: place,
  prize: prize,
  isHuman: human,
  generated: generated,
);

TournamentResult _event(int buyIn, List<TournamentFinish> finishes) =>
    TournamentResult(
      timestampMs: 0,
      structureName: 'Turbo',
      buyIn: buyIn,
      entrants: finishes.length,
      finishes: finishes,
    );

RosterEntry _seat(
  String id,
  String name, {
  String? identity,
  bool human = false,
  bool generated = false,
}) => RosterEntry(
  seatId: id,
  name: name,
  identity: identity ?? (human ? 'human' : id),
  isHuman: human,
  generated: generated,
  kind: human ? StandingKind.human : StandingKind.pro,
);

void main() {
  // Ann: 1st twice (+900, +400). Bob: cashes once (+50). Cy: busts both (-200).
  // You: 2nd once (+100, then nothing). 100 buy-in.
  final results = [
    _event(100, [
      _f('A', 'Ann Ace', 1, 1000),
      _f('B', 'Bob Bet', 2, 150),
      _f('C', 'Cy Call', 3, 0),
      _f('human', 'You', 4, 0, human: true),
      _f('g1', 'Filler One', 5, 0, generated: true),
    ]),
    _event(100, [
      _f('A', 'Ann Ace', 1, 500),
      _f('human', 'You', 2, 200, human: true),
      _f('C', 'Cy Call', 3, 0),
      _f('g1', 'Filler One', 4, 9999, generated: true),
    ]),
  ];

  group('CareerRow.wins', () {
    test('counts outright wins, not cashes', () {
      final rows = {for (final r in CareerRow.from(results)) r.profileId: r};
      expect(rows['A']!.wins, 2);
      expect(rows['B']!.wins, 0);
      expect(rows['human']!.wins, 0);
      expect(rows['B']!.cashes, 1);
    });
  });

  group('CareerLedger', () {
    final ledger = CareerLedger.from(results);

    test('ranks by net winnings, best first', () {
      // Ann +1300 (won 1500, two buy-ins), Bob +50, You 0 (won 200, two
      // buy-ins), Cy -200.
      expect(ledger.of('A')!.net, 1300);
      expect(ledger.of('B')!.net, 50);
      expect(ledger.of('human')!.net, 0);
      expect(ledger.of('C')!.net, -200);
      expect(ledger.of('A')!.rank, 1);
      expect(ledger.of('B')!.rank, 2);
      expect(ledger.of('human')!.rank, 3);
      expect(ledger.of('C')!.rank, 4);
      expect(ledger.ranked, 4);
    });

    test('carries winnings and win count', () {
      expect(ledger.of('A')!.won, 1500);
      expect(ledger.of('A')!.wins, 2);
    });

    test('anonymous filler has no career at all', () {
      expect(ledger.of('g1'), isNull);
      expect(ledger.ranked, 4);
    });

    test('an empty history ranks nobody', () {
      final empty = CareerLedger.from(const []);
      expect(empty.ranked, 0);
      expect(empty.of('human'), isNull);
    });
  });

  group('SeatingBoard', () {
    final ledger = CareerLedger.from(results);

    test('orders the table best net to worst', () {
      final board = SeatingBoard.build(
        roster: [
          _seat('s1', 'Cy Call', identity: 'C'),
          _seat('s2', 'You', human: true),
          _seat('s3', 'Ann Ace', identity: 'A'),
          _seat('s4', 'Bob Bet', identity: 'B'),
        ],
        ledger: ledger,
        favoriteIds: const {},
      );
      expect(board.map((e) => e.name), [
        'Ann Ace',
        'Bob Bet',
        'You',
        'Cy Call',
      ]);
      expect(board.map((e) => e.career!.rank), [1, 2, 3, 4]);
    });

    test('players with no results go last, alphabetically by last name', () {
      final board = SeatingBoard.build(
        roster: [
          _seat('s1', 'Zed Newcomer', identity: 'Z'),
          _seat('s2', 'Ann Ace', identity: 'A'),
          _seat('s3', 'Moe Anders', identity: 'M'),
          _seat('s4', 'Filler One', identity: 'gen:s4', generated: true),
        ],
        ledger: ledger,
        favoriteIds: const {},
      );
      expect(board.first.name, 'Ann Ace');
      expect(board.skip(1).map((e) => e.name), [
        'Moe Anders',
        'Zed Newcomer',
        'Filler One',
      ]);
      expect(board.skip(1).every((e) => e.career == null), isTrue);
    });

    test('generated filler never picks up a real personality\'s career', () {
      // A filler seat wearing the template id "A" must not read as Ann.
      final board = SeatingBoard.build(
        roster: [_seat('s1', 'Fake Ann', identity: 'A', generated: true)],
        ledger: ledger,
        favoriteIds: const {'A'},
      );
      expect(board.single.career, isNull);
      expect(board.single.isFavorite, isFalse);
    });

    test('flags favorites and reports how many are ranked', () {
      final board = SeatingBoard.build(
        roster: [
          _seat('s1', 'Ann Ace', identity: 'A'),
          _seat('s2', 'Bob Bet', identity: 'B'),
        ],
        ledger: ledger,
        favoriteIds: const {'B'},
      );
      expect(board.firstWhere((e) => e.name == 'Bob Bet').isFavorite, isTrue);
      expect(board.firstWhere((e) => e.name == 'Ann Ace').isFavorite, isFalse);
      expect(board.every((e) => e.ranked == 4), isTrue);
    });

    test('with no history at all, everyone is unranked and stable', () {
      final board = SeatingBoard.build(
        roster: [
          _seat('s1', 'You', human: true),
          _seat('s2', 'Bob Bet', identity: 'B'),
        ],
        ledger: CareerLedger.from(const []),
        favoriteIds: const {},
      );
      expect(board.map((e) => e.name), ['Bob Bet', 'You']);
      expect(board.every((e) => e.career == null), isTrue);
    });
  });

  group('favoritesInField', () {
    final p = builtInProfiles;
    test('lists real entrants only, alphabetical by last name', () {
      final a = p[0], b = p[1];
      final filler = p[2].renamed('Template Twin', generated: true);
      final names = favoritesInField([b, a, filler], {a.id, b.id, filler.id});
      expect(names, hasLength(2));
      expect(names, isNot(contains('Template Twin')));
      final sorted = [...names]
        ..sort((x, y) => x.split(' ').last.compareTo(y.split(' ').last));
      expect(names, sorted);
    });

    test('is empty when no favorite entered', () {
      expect(favoritesInField([p[0]], {'nobody'}), isEmpty);
      expect(favoritesInField([p[0]], const {}), isEmpty);
    });
  });
}
