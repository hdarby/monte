import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/hand_evaluator.dart';
import 'package:monte/features/tournament/domain/tournament_chronicle.dart';
import 'package:monte/features/tournament/domain/tournament_snapshot.dart';

const _kinds = <String, StandingKind>{
  'a': StandingKind.pro,
  'b': StandingKind.pro,
  'c': StandingKind.pro,
  'you': StandingKind.human,
};
const _names = <String, String>{
  'a': 'Al Pro',
  'b': 'Bo Reg',
  'c': 'Cy Sharp',
  'you': 'You',
};

ShowdownEntry _e(String id, int net, {HandRank rank = HandRank.pair}) =>
    ShowdownEntry(
      id: id,
      name: _names[id]!,
      kind: _kinds[id]!,
      wentAllIn: false,
      net: net,
      rank: rank,
    );

HandDigest _hand({
  required int pot,
  required List<String> winners,
  List<ShowdownEntry> showdown = const [],
  List<MoveFiring> moves = const [],
  List<HandFeat> feats = const [],
  List<String> participants = const [],
}) => HandDigest(
  levelIndex: 0,
  tableId: 1,
  pot: pot,
  showdown: showdown,
  winners: winners,
  busted: const [],
  moves: moves,
  feats: feats,
  participants: participants,
);

TournamentChronicle _fresh() {
  final c = TournamentChronicle();
  c.beginLevel(
    {'a': 100, 'b': 100, 'c': 100, 'you': 100},
    _names,
    _kinds,
    {'a', 'b', 'c'},
  );
  return c;
}

LevelRecap _recap(
  TournamentChronicle c, {
  int level = 1,
  int playersLeft = 4,
  int paidPlaces = 0,
  bool inMoney = false,
  Map<String, int>? chips,
  RecapPulse pulse = const RecapPulse(),
}) => c.buildRecap(
  levelJustFinished: level,
  playersLeft: playersLeft,
  averageStack: 100,
  bigBlind: 2,
  paidPlaces: paidPlaces,
  inMoney: inMoney,
  humanId: 'you',
  currentChips: chips ?? {'a': 100, 'b': 100, 'c': 100, 'you': 100},
  finishPlaces: const {},
  prizes: const {},
  pulse: pulse,
);

void main() {
  test('a winning signature move is named with its pot', () {
    final c = _fresh();
    c.record(
      _hand(
        pot: 80,
        winners: ['a'],
        showdown: [_e('a', 80), _e('b', -80)],
        moves: const [MoveFiring('Slow_Play_Trap', 'a')],
      ),
      avgStack: 100,
    );
    final text = _recap(c).highlights.join(' ');
    expect(text, contains('Al Pro'));
    expect(text, contains('slow play trap'));
  });

  test('a move that did not win is reported as a miss', () {
    final c = _fresh();
    c.record(
      _hand(
        pot: 80,
        winners: ['b'],
        showdown: [_e('b', 80), _e('a', -80)],
        moves: const [MoveFiring('Float_And_Take_Away', 'a')],
      ),
      avgStack: 100,
    );
    expect(
      _recap(c).highlights.join(' '),
      anyOf(contains('ran into a wall'), contains('didn\'t work')),
    );
  });

  test(
    'bluff, hero fold and hero call each get a line when the pot is big',
    () {
      final c = _fresh();
      c.record(
        _hand(
          pot: 200,
          winners: ['a'],
          feats: const [
            HandFeat(
              kind: FeatKind.bluff,
              playerId: 'a',
              handLabel: 'king-high',
              street: 'river',
              pot: 200,
            ),
            HandFeat(
              kind: FeatKind.heroFold,
              playerId: 'b',
              handLabel: 'Two Pair',
              street: 'turn',
              pot: 150,
            ),
            HandFeat(
              kind: FeatKind.heroCall,
              playerId: 'c',
              otherId: 'a',
              handLabel: 'Pair',
              street: 'river',
              pot: 200,
            ),
          ],
        ),
        avgStack: 100,
      );
      final text = _recap(c).highlights.join('\n');
      expect(text, contains('Bluff of the level: Al Pro won'));
      expect(text, contains('holding nothing but king high on the river'));
      expect(text, contains('Hero fold: Bo Reg laid down two pair'));
      expect(text, contains('Hero call: Cy Sharp called down with a pair'));
    },
  );

  test('small pots do not make the highlight reel', () {
    final c = _fresh();
    c.record(
      _hand(
        pot: 10,
        winners: ['a'],
        feats: const [
          HandFeat(
            kind: FeatKind.bluff,
            playerId: 'a',
            handLabel: 'High Card',
            street: 'river',
            pot: 10,
          ),
        ],
      ),
      avgStack: 100,
    );
    expect(_recap(c).highlights, isEmpty);
  });

  test('repeat showdowns between two players become a rivalry', () {
    final c = _fresh();
    for (var i = 0; i < 3; i++) {
      c.record(
        _hand(
          pot: 60,
          winners: [i == 2 ? 'b' : 'a'],
          showdown: i == 2
              ? [_e('b', 30), _e('a', -30)]
              : [_e('a', 30), _e('b', -30)],
        ),
        avgStack: 100,
      );
    }
    final text = _recap(c).rivalries.join(' ');
    expect(text, contains('Al Pro'));
    expect(text, contains('Bo Reg'));
    expect(text, contains('3 times'));
    expect(text, contains('Al Pro is up'));
  });

  test('one showdown is not a rivalry', () {
    final c = _fresh();
    c.record(
      _hand(pot: 60, winners: ['a'], showdown: [_e('a', 30), _e('b', -30)]),
      avgStack: 100,
    );
    expect(_recap(c).rivalries, isEmpty);
  });

  test(
    'tilt, a quiet player and a win streak show in the temperature check',
    () {
      final c = _fresh();
      for (var i = 0; i < 4; i++) {
        c.record(
          _hand(pot: 10, winners: ['c'], participants: ['c', 'a']),
          avgStack: 100,
        );
      }
      final text = _recap(
        c,
        pulse: const RecapPulse(tilt: {'a': 0.9}, idleHands: {'b': 31}),
      ).temperature.join(' ');
      expect(text, contains('Al Pro has completely lost the plot'));
      expect(text, contains('Bo Reg hasn\'t played a hand in 31 hands'));
      expect(text, contains('Cy Sharp won 4 pots in a row'));
    },
  );

  test('a big stack taking many pots near the bubble is called a bully', () {
    final c = _fresh();
    for (var i = 0; i < 5; i++) {
      c.record(_hand(pot: 20, winners: ['a']), avgStack: 100);
    }
    final near = _recap(
      c,
      playersLeft: 14,
      paidPlaces: 10,
      chips: {'a': 400, 'b': 80, 'c': 60, 'you': 60},
    ).highlights.join(' ');
    expect(near, contains('Al Pro'));
    expect(
      near,
      anyOf(
        contains('bullying'),
        contains('running over'),
        contains('tangle with'),
      ),
    );

    // The same play with the money far away is not bubble bullying.
    final c2 = _fresh();
    for (var i = 0; i < 5; i++) {
      c2.record(_hand(pot: 20, winners: ['a']), avgStack: 100);
    }
    final far = _recap(
      c2,
      playersLeft: 900,
      paidPlaces: 100,
      chips: {'a': 400, 'b': 80, 'c': 60, 'you': 60},
    ).highlights.join(' ');
    expect(far, isEmpty);
  });

  test('your table names the tablemates, and notes a move', () {
    final c = _fresh();
    final first = _recap(
      c,
      pulse: const RecapPulse(humanTable: ['you', 'a', 'b']),
    );
    expect(first.yourTable, startsWith('At your table:'));
    expect(first.yourTable, contains('Al Pro'));
    c.beginLevel(
      {'a': 100, 'b': 100, 'c': 100, 'you': 100},
      _names,
      _kinds,
      {'a', 'b', 'c'},
    );
    final second = _recap(
      c,
      level: 2,
      pulse: const RecapPulse(humanTable: ['you', 'c', 'b']),
    );
    expect(second.yourTable, startsWith('You\'ve been moved to a new table'));
    expect(second.yourTable, contains('Cy Sharp'));
  });

  test('the pay ladder describes the bubble and the next pay jump', () {
    final payouts = [1000, 600, 400, 300, 300, 200, 200, 100, 100, 100];
    final c = _fresh();
    final bubble = _recap(
      c,
      playersLeft: 14,
      paidPlaces: 10,
      pulse: RecapPulse(payouts: payouts),
    ).ladderLine;
    expect(bubble, contains('4 from the money'));
    expect(bubble, contains('\$100'));
    expect(bubble, contains('\$1,000'));

    final c2 = _fresh();
    final inMoney = _recap(
      c2,
      playersLeft: 8,
      paidPlaces: 10,
      inMoney: true,
      pulse: RecapPulse(payouts: payouts),
    ).ladderLine;
    expect(inMoney, contains('8 left'));
    expect(inMoney, contains('\$100'));
    expect(inMoney, contains('jumps to'));
  });

  test('a new chip leader is named, and a long reign is noted', () {
    final c = _fresh();
    _recap(c, chips: {'a': 300, 'b': 100, 'c': 100, 'you': 100});
    c.beginLevel(
      {'a': 300, 'b': 100, 'c': 100, 'you': 100},
      _names,
      _kinds,
      {'a', 'b', 'c'},
    );
    final held = _recap(
      c,
      level: 2,
      chips: {'a': 320, 'b': 90, 'c': 100, 'you': 90},
    );
    expect(
      held.notables.join(' '),
      contains('Al Pro has now led the field for 2 levels'),
    );
    c.beginLevel(
      {'a': 320, 'b': 90, 'c': 100, 'you': 90},
      _names,
      _kinds,
      {'a', 'b', 'c'},
    );
    final taken = _recap(
      c,
      level: 3,
      chips: {'a': 100, 'b': 400, 'c': 100, 'you': 90},
    );
    expect(
      taken.notables.join(' '),
      contains('Bo Reg has taken the chip lead from Al Pro'),
    );
  });

  group('pros and amateurs', () {
    const kinds = <String, StandingKind>{
      'p': StandingKind.pro,
      'q': StandingKind.pro,
      'am': StandingKind.amateur,
      'you': StandingKind.human,
    };
    const names = <String, String>{
      'p': 'Pat Pro',
      'q': 'Quin Pro',
      'am': 'Amy Amateur',
      'you': 'You',
    };
    ShowdownEntry se(String id, int net) => ShowdownEntry(
      id: id,
      name: names[id]!,
      kind: kinds[id]!,
      wentAllIn: false,
      net: net,
      rank: HandRank.pair,
    );
    TournamentChronicle fresh() => TournamentChronicle()
      ..beginLevel(
        {'p': 100, 'q': 100, 'am': 100, 'you': 100},
        names,
        kinds,
        {'p', 'q', 'am'},
      );
    LevelRecap recap(TournamentChronicle c) => c.buildRecap(
      levelJustFinished: 1,
      playersLeft: 4,
      averageStack: 100,
      bigBlind: 2,
      paidPlaces: 0,
      inMoney: false,
      humanId: 'you',
      currentChips: {'p': 100, 'q': 100, 'am': 100, 'you': 100},
      finishPlaces: const {},
      prizes: const {},
    );

    test('a pro repeatedly beating an amateur is called out', () {
      final c = fresh();
      for (var i = 0; i < 2; i++) {
        c.record(
          _hand(
            pot: 100,
            winners: ['p'],
            showdown: [se('p', 50), se('am', -50)],
          ),
          avgStack: 100,
        );
      }
      final text = recap(c).highlights.join(' ');
      expect(text, contains('Pat Pro'));
      expect(text, contains('amateurs'));
    });

    test('one small win over an amateur is not', () {
      final c = fresh();
      c.record(
        _hand(pot: 20, winners: ['p'], showdown: [se('p', 10), se('am', -10)]),
        avgStack: 100,
      );
      expect(recap(c).highlights, isEmpty);
    });

    test('an amateur taking a big pot off a pro is an upset', () {
      final c = fresh();
      c.record(
        _hand(
          pot: 200,
          winners: ['am'],
          showdown: [se('am', 100), se('q', -100)],
        ),
        avgStack: 100,
      );
      final text = recap(c).highlights.join(' ');
      expect(text, contains('Amy Amateur'));
      expect(text, contains('Quin Pro'));
    });

    test('pros beating pros is neither', () {
      final c = fresh();
      for (var i = 0; i < 3; i++) {
        c.record(
          _hand(
            pot: 200,
            winners: ['p'],
            showdown: [se('p', 100), se('q', -100)],
          ),
          avgStack: 100,
        );
      }
      expect(recap(c).highlights, isEmpty);
    });
  });
}
