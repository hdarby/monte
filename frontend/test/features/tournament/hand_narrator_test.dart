import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/game.dart' show BettingRound;
import 'package:monte/core/domain/engine/hand_evaluator.dart';
import 'package:monte/core/domain/ai/trigger_observer.dart';
import 'package:monte/features/tournament/domain/chronicle/hand_narrator.dart';
import 'package:monte/features/tournament/domain/chronicle/hand_replay.dart';

/// Builds a replay by hand so each commentary path can be exercised in
/// isolation. Amounts are in chips with a big blind of 100, so 250 = 2.5bb.
HandReplay _replay({
  required List<ReplaySeat> seats,
  required List<ReplayStreet> streets,
  List<String> board = const ['Kd', '7s', '2c', '9h', '3d'],
  int pot = 4000,
  bool allIn = false,
  bool suckout = false,
  bool reachedRiver = true,
  String? winnerName,
  String? loserName,
}) {
  final winner = seats.firstWhere((s) => s.won, orElse: () => seats.first);
  final loser = seats.firstWhere((s) => !s.won, orElse: () => seats.last);
  return HandReplay(
    pot: pot,
    bigBlind: 100,
    board: board,
    seats: seats,
    streets: streets,
    winnerName: winnerName ?? winner.name,
    winnerHand: winner.finalRank?.label ?? 'the winner',
    loserName: loserName ?? loser.name,
    loserHand: loser.finalRank?.label ?? 'a losing hand',
    winnerRank: winner.finalRank ?? HandRank.highCard,
    loserRank: loser.finalRank ?? HandRank.highCard,
    allIn: allIn,
    suckout: suckout,
    reachedRiver: reachedRiver,
  );
}

ReplaySeat _seat(
  String id,
  String name,
  List<String> cards,
  TablePosition pos, {
  bool won = false,
  int stack = 5000,
  int net = 0,
  String? style,
  BettingRound? foldedOn,
  HandRank? finalRank,
}) => ReplaySeat(
  playerId: id,
  name: name,
  cards: cards,
  position: pos,
  startingStack: stack,
  won: won,
  net: net,
  styleLabel: style,
  foldedOn: foldedOn,
  finalRank: finalRank,
);

ReplayAction _act(
  String id,
  String name,
  TablePosition pos,
  ActionType type,
  BettingRound street, {
  int amount = 0,
  int potBefore = 300,
  int toCall = 0,
}) => ReplayAction(
  playerId: id,
  name: name,
  position: pos,
  type: type,
  street: street,
  amount: amount,
  potBefore: potBefore,
  toCall: toCall,
  isAllIn: false,
);

String _allText(HandReplay r) => [
  for (final s in r.streets) ...s.commentary,
  ...r.commentary,
  for (final v in r.verdicts) v.line,
].join('\n');

void main() {
  group('verdicts', () {
    test('gives every player who saw the flop a verdict', () {
      final r = HandNarrator.narrate(
        _replay(
          seats: [
            _seat(
              'a',
              'Ann',
              ['Ah', 'Kh'],
              TablePosition.button,
              won: true,
              finalRank: HandRank.pair,
            ),
            _seat(
              'b',
              'Bob',
              ['Qd', 'Qs'],
              TablePosition.bigBlind,
              finalRank: HandRank.pair,
            ),
            _seat(
              'c',
              'Chen',
              ['5d', '4s'],
              TablePosition.cutoff,
              foldedOn: BettingRound.flop,
            ),
          ],
          streets: [
            ReplayStreet(
              name: 'Preflop',
              round: BettingRound.preflop,
              boardAfter: const [],
              actions: const [],
              potAfter: 600,
            ),
          ],
        ),
      );
      expect(r.verdicts, hasLength(3));
      expect(
        r.verdicts.map((v) => v.name),
        containsAll(['Ann', 'Bob', 'Chen']),
      );
      for (final v in r.verdicts) {
        expect(v.line, isNotEmpty);
      }
    });

    test('credits three streets of value as a perfect hand', () {
      ReplayStreet betting(String label, BettingRound round, List<String> b) =>
          ReplayStreet(
            name: label,
            round: round,
            boardAfter: b,
            actions: [
              _act(
                'a',
                'Ann',
                TablePosition.button,
                ActionType.bet,
                round,
                amount: 600,
                potBefore: 600,
              ),
            ],
            potAfter: 1800,
          );
      final r = HandNarrator.narrate(
        _replay(
          seats: [
            _seat(
              'a',
              'Ann',
              ['Kh', 'Ks'],
              TablePosition.button,
              won: true,
              net: 4000,
              finalRank: HandRank.threeOfAKind,
            ),
            _seat(
              'b',
              'Bob',
              ['Qd', 'Qs'],
              TablePosition.bigBlind,
              finalRank: HandRank.pair,
            ),
          ],
          streets: [
            betting('Flop', BettingRound.flop, const ['Kd', '7s', '2c']),
            betting('Turn', BettingRound.turn, const ['Kd', '7s', '2c', '9h']),
            betting('River', BettingRound.river, const [
              'Kd',
              '7s',
              '2c',
              '9h',
              '3d',
            ]),
          ],
        ),
      );
      final ann = r.verdicts.firstWhere((v) => v.name == 'Ann');
      expect(ann.grade, VerdictGrade.excellent);
      expect(ann.line, contains('perfectly'));
    });

    test('marks a player who was bluffed off the best hand', () {
      final r = HandNarrator.narrate(
        _replay(
          board: const ['Ad', 'Kc', '4s', '9h', '2d'],
          seats: [
            _seat(
              'a',
              'Bluffer',
              ['7c', '5d'],
              TablePosition.button,
              won: true,
            ),
            // Tens are ahead of seven-high but fold.
            _seat(
              'b',
              'Folder',
              ['Th', 'Ts'],
              TablePosition.bigBlind,
              foldedOn: BettingRound.turn,
            ),
          ],
          streets: [
            ReplayStreet(
              name: 'Turn',
              round: BettingRound.turn,
              boardAfter: const ['Ad', 'Kc', '4s', '9h'],
              actions: [
                _act(
                  'a',
                  'Bluffer',
                  TablePosition.button,
                  ActionType.bet,
                  BettingRound.turn,
                  amount: 1600,
                  potBefore: 2000,
                ),
                _act(
                  'b',
                  'Folder',
                  TablePosition.bigBlind,
                  ActionType.fold,
                  BettingRound.turn,
                ),
              ],
              potAfter: 3600,
            ),
          ],
        ),
      );
      final folder = r.verdicts.firstWhere((v) => v.name == 'Folder');
      expect(folder.line, contains('bluffed off'));
      expect(folder.grade, VerdictGrade.questionable);
    });

    test('treats a suckout loser as unlucky, not bad', () {
      final r = HandNarrator.narrate(
        _replay(
          suckout: true,
          allIn: true,
          seats: [
            _seat(
              'a',
              'Lucky',
              ['7c', '5d'],
              TablePosition.button,
              won: true,
              finalRank: HandRank.straight,
            ),
            _seat(
              'b',
              'Victim',
              ['Ah', 'As'],
              TablePosition.bigBlind,
              finalRank: HandRank.threeOfAKind,
            ),
          ],
          streets: [
            ReplayStreet(
              name: 'Preflop',
              round: BettingRound.preflop,
              boardAfter: const [],
              actions: const [],
              potAfter: 600,
            ),
          ],
          winnerName: 'Lucky',
          loserName: 'Victim',
        ),
      );
      final victim = r.verdicts.firstWhere((v) => v.name == 'Victim');
      expect(victim.grade, VerdictGrade.unlucky);
      expect(victim.line.toLowerCase(), contains('ignore the result'));
    });
  });

  group('summary', () {
    test('names the street where the pot actually got big', () {
      final r = HandNarrator.narrate(
        _replay(
          pot: 10000,
          seats: [
            _seat(
              'a',
              'Ann',
              ['Kh', 'Ks'],
              TablePosition.button,
              won: true,
              finalRank: HandRank.threeOfAKind,
            ),
            _seat(
              'b',
              'Bob',
              ['Qd', 'Qs'],
              TablePosition.bigBlind,
              finalRank: HandRank.pair,
            ),
          ],
          streets: [
            ReplayStreet(
              name: 'Preflop',
              round: BettingRound.preflop,
              boardAfter: const [],
              actions: const [],
              potAfter: 600,
            ),
            ReplayStreet(
              name: 'Turn',
              round: BettingRound.turn,
              boardAfter: const ['Kd', '7s', '2c', '9h'],
              actions: const [],
              potAfter: 9000,
            ),
          ],
        ),
      );
      expect(r.commentary.join(' '), contains('turned on the turn'));
    });

    test('a winner who trailed and caught up is not called wire-to-wire', () {
      final r = HandNarrator.narrate(
        _replay(
          allIn: true,
          seats: [
            // Behind on the flop (a bare pocket pair vs top pair), then
            // makes trips on the turn to take the lead.
            _seat(
              'a',
              'Ann',
              ['3h', '3d'],
              TablePosition.button,
              won: true,
              finalRank: HandRank.threeOfAKind,
            ),
            _seat(
              'b',
              'Bob',
              ['Ah', 'Kh'],
              TablePosition.bigBlind,
              finalRank: HandRank.pair,
            ),
          ],
          streets: [
            ReplayStreet(
              name: 'Preflop',
              round: BettingRound.preflop,
              boardAfter: const [],
              actions: const [],
              potAfter: 600,
            ),
            ReplayStreet(
              name: 'Flop',
              round: BettingRound.flop,
              boardAfter: const ['Ac', '7s', '2c'],
              actions: const [],
              potAfter: 1200,
            ),
            ReplayStreet(
              name: 'Turn',
              round: BettingRound.turn,
              boardAfter: const ['Ac', '7s', '2c', '3s'],
              actions: const [],
              potAfter: 4000,
            ),
            ReplayStreet(
              name: 'River',
              round: BettingRound.river,
              boardAfter: const ['Ac', '7s', '2c', '3s', '9d'],
              actions: const [],
              potAfter: 4000,
            ),
          ],
        ),
      );
      final text = _allText(r);
      expect(
        text,
        isNot(contains('stays ahead')),
        reason: 'Ann trailed on the flop; she did not stay ahead',
      );
      expect(text, contains('was behind until catching up on the turn'));
    });

    test('is deterministic — the same hand always gets the same words', () {
      HandReplay build() => _replay(
        seats: [
          _seat('a', 'Ann', ['Ah', 'Kh'], TablePosition.button, won: true),
          _seat('b', 'Bob', ['Qd', 'Qs'], TablePosition.bigBlind),
        ],
        streets: [
          ReplayStreet(
            name: 'Preflop',
            round: BettingRound.preflop,
            boardAfter: const [],
            actions: const [],
            potAfter: 600,
          ),
        ],
      );
      expect(
        _allText(HandNarrator.narrate(build())),
        _allText(HandNarrator.narrate(build())),
      );
    });
  });

  group('regressions', () {
    test('a failed bluff is not described as paying it off', () {
      final r = HandNarrator.narrate(
        _replay(
          board: const ['Qh', '7h', '2d', '4h', '8s'],
          seats: [
            _seat(
              'c',
              'Chen',
              ['Jh', 'Th'],
              TablePosition.cutoff,
              won: true,
              net: 5400,
              finalRank: HandRank.flush,
            ),
            // Ann bets the river with one pair and gets called.
            _seat(
              'a',
              'Ann',
              ['Ah', 'Kd'],
              TablePosition.button,
              net: -3600,
              finalRank: HandRank.pair,
            ),
          ],
          streets: [
            ReplayStreet(
              name: 'River',
              round: BettingRound.river,
              boardAfter: const ['Qh', '7h', '2d', '4h', '8s'],
              actions: [
                _act(
                  'a',
                  'Ann',
                  TablePosition.button,
                  ActionType.bet,
                  BettingRound.river,
                  amount: 2275,
                  potBefore: 6250,
                ),
                _act(
                  'c',
                  'Chen',
                  TablePosition.cutoff,
                  ActionType.call,
                  BettingRound.river,
                  amount: 2275,
                  potBefore: 8525,
                  toCall: 2275,
                ),
              ],
              potAfter: 10800,
            ),
          ],
        ),
      );
      final ann = r.verdicts.firstWhere((v) => v.name == 'Ann');
      expect(ann.line, isNot(contains('paid it off')));
      expect(ann.line, contains('never folding'));
    });

    test('a winner who never bet is not credited with extraction', () {
      final r = HandNarrator.narrate(
        _replay(
          pot: 10800,
          board: const ['Qh', '7h', '2d', '4h', '8s'],
          seats: [
            _seat(
              'c',
              'Chen',
              ['Jh', 'Th'],
              TablePosition.cutoff,
              won: true,
              net: 5400,
              finalRank: HandRank.flush,
            ),
            _seat(
              'a',
              'Ann',
              ['Ah', 'Kd'],
              TablePosition.button,
              net: -3600,
              finalRank: HandRank.pair,
            ),
          ],
          streets: [
            ReplayStreet(
              name: 'River',
              round: BettingRound.river,
              boardAfter: const ['Qh', '7h', '2d', '4h', '8s'],
              actions: [
                _act(
                  'c',
                  'Chen',
                  TablePosition.cutoff,
                  ActionType.call,
                  BettingRound.river,
                  amount: 2275,
                  potBefore: 8525,
                  toCall: 2275,
                ),
              ],
              potAfter: 10800,
            ),
          ],
        ),
      );
      final summary = r.commentary.join(' ');
      expect(summary, isNot(contains('Full marks')));
      expect(summary, contains('let the opponent do all the betting'));
    });
  });

  group('phrasing variety', () {
    /// The per-street analytical prose (texture, outs, bluff reads) that used
    /// to carry this variety is gone; the only remaining per-street prose is
    /// signature-move commentary, which is still picked via `ctx.voice.pick`
    /// keyed off the hand's characters (see hand_narrator_signature_moves.dart).
    /// These tests now exercise that same seeding through a fired trigger
    /// instead of through deleted texture/outs text.
    HandReplay shoveWith(List<String> board, String aCards, String bCards) =>
        _replay(
          allIn: true,
          board: board,
          seats: [
            _seat(
              'a',
              'Ana',
              [aCards.substring(0, 2), aCards.substring(2)],
              TablePosition.button,
              won: true,
              net: 2000,
              finalRank: HandRank.pair,
            ),
            _seat(
              'b',
              'Ben',
              [bCards.substring(0, 2), bCards.substring(2)],
              TablePosition.bigBlind,
              net: -2000,
              finalRank: HandRank.highCard,
            ),
          ],
          streets: [
            ReplayStreet(
              name: 'Preflop',
              round: BettingRound.preflop,
              boardAfter: const [],
              actions: [
                _act(
                  'a',
                  'Ana',
                  TablePosition.button,
                  ActionType.raise,
                  BettingRound.preflop,
                  amount: 2000,
                ),
                _act(
                  'b',
                  'Ben',
                  TablePosition.bigBlind,
                  ActionType.call,
                  BettingRound.preflop,
                  amount: 2000,
                ),
              ],
              potAfter: 4000,
            ),
            ReplayStreet(
              name: 'Flop',
              round: BettingRound.flop,
              boardAfter: board.take(3).toList(),
              actions: const [],
              potAfter: 4000,
              triggers: [
                FiredTrigger('Slow_Play_Trap', 'a', BettingRound.flop),
              ],
            ),
          ],
        );

    String flopLine(HandReplay r) => HandNarrator.narrate(
      r,
    ).streets.firstWhere((s) => s.round == BettingRound.flop).commentary.first;

    test(
      'the phrasing seed is stable across processes, not just within one',
      () {
        // Dart's String.hashCode is stable within a process but not guaranteed
        // between runs, so seeding the voice from it produced a hand that read
        // one way today and another way tomorrow -- which an in-process
        // determinism check cannot detect. The seed is now derived from the
        // hand's characters, so the phrasing choice is reproducible on any run.
        final r = shoveWith(
          const ['Kd', '7s', '2c', '9h', '3d'],
          'AcAd',
          'KhQs',
        );
        expect(flopLine(r), contains('Ana'));
        expect(
          flopLine(
            shoveWith(const ['Qh', '8d', '4s', 'Jc', '5h'], 'AcAd', 'KhQs'),
          ),
          isNot(flopLine(r)),
          reason: 'different hands should still get different phrasing',
        );
      },
    );

    test('the same hand always narrates identically', () {
      final r = shoveWith(const ['Kd', '7s', '2c', '9h', '3d'], 'AcAd', 'KhQs');
      expect(flopLine(r), flopLine(r));
      // And a second, independently built copy of the same hand.
      final again = shoveWith(
        const ['Kd', '7s', '2c', '9h', '3d'],
        'AcAd',
        'KhQs',
      );
      expect(flopLine(r), flopLine(again));
    });

    test('different hands do not all get the same sentence', () {
      final lines = <String>{
        for (final b in const [
          ['Kd', '7s', '2c', '9h', '3d'],
          ['Qh', '8d', '4s', 'Jc', '5h'],
          ['Ts', '6c', '3h', '2d', '8c'],
          ['9s', '5d', '2h', 'Kc', '7d'],
          ['Jh', '4c', '3s', 'Qd', '6h'],
          ['8h', '7c', '2s', 'Ad', '5c'],
        ])
          flopLine(shoveWith(b, 'AcAd', 'KhQs')),
      };
      expect(
        lines.length,
        greaterThan(1),
        reason: 'every hand read the same way — the variation is not firing',
      );
    });
  });

  group('signature moves in the commentary', () {
    /// A signature move only reads as one if somebody says so. Without this the
    /// commentary describes an anonymous check and the character authored into
    /// the profile is invisible to whoever is watching.
    HandReplay withTrigger(String id, BettingRound street) => _replay(
      board: const ['Kd', '7s', '2c', '9h', '3d'],
      seats: [
        _seat(
          'a',
          'Ana',
          ['Ac', 'Ad'],
          TablePosition.button,
          won: true,
          net: 2000,
          finalRank: HandRank.threeOfAKind,
        ),
        _seat(
          'b',
          'Ben',
          ['Kh', 'Qs'],
          TablePosition.bigBlind,
          net: -2000,
          finalRank: HandRank.pair,
        ),
      ],
      streets: [
        ReplayStreet(
          name: 'Preflop',
          round: BettingRound.preflop,
          boardAfter: const [],
          actions: [
            _act(
              'a',
              'Ana',
              TablePosition.button,
              ActionType.raise,
              BettingRound.preflop,
              amount: 300,
            ),
            _act(
              'b',
              'Ben',
              TablePosition.bigBlind,
              ActionType.call,
              BettingRound.preflop,
              amount: 300,
            ),
          ],
          potAfter: 700,
          triggers: street == BettingRound.preflop
              ? [FiredTrigger(id, 'a', street)]
              : const [],
        ),
        ReplayStreet(
          name: 'Flop',
          round: BettingRound.flop,
          boardAfter: const ['Kd', '7s', '2c'],
          actions: [
            _act(
              'a',
              'Ana',
              TablePosition.button,
              ActionType.check,
              BettingRound.flop,
            ),
            _act(
              'b',
              'Ben',
              TablePosition.bigBlind,
              ActionType.check,
              BettingRound.flop,
            ),
          ],
          potAfter: 700,
          triggers: street == BettingRound.flop
              ? [FiredTrigger(id, 'a', street)]
              : const [],
        ),
      ],
    );

    test('a trap is called out by name, on the street it happened', () {
      final narrated = HandNarrator.narrate(
        withTrigger('Slow_Play_Trap', BettingRound.flop),
      );
      final flop = narrated.streets
          .firstWhere((s) => s.round == BettingRound.flop)
          .commentary
          .join(' ');
      expect(flop.toLowerCase(), contains('trap'));
      expect(flop, contains('Ana'));

      // And it must not leak onto a street it did not happen on.
      final preflop = narrated.streets
          .firstWhere((s) => s.round == BettingRound.preflop)
          .commentary
          .join(' ');
      expect(preflop.toLowerCase(), isNot(contains('trap')));
    });

    test('every move has commentary written for it', () {
      for (final id in const [
        'Slow_Play_Trap',
        'Sticky_Showdown',
        'Float_And_Take_Away',
        'Bubble_Predator',
        'Limp_Reraise',
        'Underbluff_Exploit',
      ]) {
        final narrated = HandNarrator.narrate(
          withTrigger(id, BettingRound.flop),
        );
        final flop = narrated.streets
            .firstWhere((s) => s.round == BettingRound.flop)
            .commentary;
        expect(
          flop.any((l) => l.contains('Ana')),
          isTrue,
          reason: '$id produced no commentary — it fires silently',
        );
      }
    });

    test('every phrasing of a move names the move', () {
      // The reader has to be able to tell *which* move they just saw, whichever
      // variant the voice picked. One trap phrasing used to describe the line
      // without ever calling it a trap, which only surfaced when the phrasing
      // seed changed.
      const marker = {
        'Slow_Play_Trap': ['trap', 'slow-play'],
        'Sticky_Showdown': ['never folding', 'crying call', 'pays it off'],
        'Float_And_Take_Away': ['float'],
        'Bubble_Predator': ['bubble', 'pay jump', 'pressure'],
        'Limp_Reraise': ['limp'],
        'Underbluff_Exploit': ['bluff', 'laydown'],
      };
      // Vary the board so a different phrasing is chosen each time.
      const boards = [
        ['Kd', '7s', '2c', '9h', '3d'],
        ['Qh', '8d', '4s', 'Jc', '5h'],
        ['Ts', '6c', '3h', '2d', '8c'],
        ['9s', '5d', '2h', 'Kc', '7d'],
        ['Jh', '4c', '3s', 'Qd', '6h'],
      ];
      for (final entry in marker.entries) {
        for (final b in boards) {
          final r = _replay(
            board: b,
            seats: [
              _seat(
                'a',
                'Ana',
                ['Ac', 'Ad'],
                TablePosition.button,
                won: true,
                finalRank: HandRank.threeOfAKind,
              ),
              _seat(
                'b',
                'Ben',
                ['Kh', 'Qs'],
                TablePosition.bigBlind,
                finalRank: HandRank.pair,
              ),
            ],
            streets: [
              ReplayStreet(
                name: 'Flop',
                round: BettingRound.flop,
                boardAfter: b.take(3).toList(),
                actions: [
                  _act(
                    'a',
                    'Ana',
                    TablePosition.button,
                    ActionType.check,
                    BettingRound.flop,
                  ),
                ],
                potAfter: 700,
                triggers: [FiredTrigger(entry.key, 'a', BettingRound.flop)],
              ),
            ],
          );
          final line = HandNarrator.narrate(
            r,
          ).streets.first.commentary.first.toLowerCase();
          expect(
            entry.value.any(line.contains),
            isTrue,
            reason: '${entry.key} phrasing does not name the move: $line',
          );
        }
      }
    });

    test('an unknown move id is ignored rather than crashing', () {
      final narrated = HandNarrator.narrate(
        withTrigger('Not_A_Real_Move', BettingRound.flop),
      );
      expect(narrated.streets, isNotEmpty);
    });

    test('a hand with no signature moves is unchanged', () {
      final plain = _replay(
        seats: [
          _seat(
            'a',
            'Ana',
            ['Ac', 'Ad'],
            TablePosition.button,
            won: true,
            finalRank: HandRank.threeOfAKind,
          ),
          _seat(
            'b',
            'Ben',
            ['Kh', 'Qs'],
            TablePosition.bigBlind,
            finalRank: HandRank.pair,
          ),
        ],
        streets: [
          ReplayStreet(
            name: 'Flop',
            round: BettingRound.flop,
            boardAfter: const ['Kd', '7s', '2c'],
            actions: [
              _act(
                'a',
                'Ana',
                TablePosition.button,
                ActionType.bet,
                BettingRound.flop,
                amount: 300,
              ),
            ],
            potAfter: 1000,
          ),
        ],
      );
      // No per-street analytical prose exists anymore and no signature move
      // fired, so the flop street should produce no commentary at all. The
      // narration should still complete without error, with the headline and
      // verdicts intact.
      final narrated = HandNarrator.narrate(plain);
      expect(narrated.streets.first.commentary, isEmpty);
      expect(narrated.commentary, isNotEmpty);
      expect(narrated.verdicts, isNotEmpty);
    });
  });
}
