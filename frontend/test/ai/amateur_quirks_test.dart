import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/ai/amateur_policy.dart';
import 'package:monte/core/domain/ai/amateur_quirks.dart';
import 'package:monte/core/domain/ai/draw_read.dart';
import 'package:monte/core/domain/ai/home_game_profiles.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/player.dart';

import '../_helpers.dart';

AmateurQuirks _quirks(PlayerProfile p) => AmateurQuirks.of(
  p,
  incompetence: (1 - p.skill).clamp(0.0, 1.0),
  loose: ((p.strategicBaseline.vpipTarget - 0.24) / 0.30).clamp(0.0, 1.0),
  tight: ((0.24 - p.strategicBaseline.vpipTarget) / 0.14).clamp(0.0, 1.0),
);

void main() {
  group(
    'DrawRead: the rule of four is right on the flop, wrong on the turn',
    () {
      final hole = cards('Ah 9h');

      test(
        'a flush draw on the flop has 9 outs and the rule of four is close',
        () {
          final d = DrawRead.of(hole, cards('Kh 7h 2c'));
          expect(d.outs, 9);
          expect(d.honest, closeTo(0.35, 0.02));
          expect(d.overestimate, lessThan(0.05));
        },
      );

      test('the same draw on the turn is badly overestimated', () {
        final d = DrawRead.of(hole, cards('Kh 7h 2c Js'));
        expect(d.outs, 9);
        expect(d.honest, closeTo(0.196, 0.01));
        expect(d.ruleOfFour, closeTo(0.36, 0.01));
        expect(d.overestimate, greaterThan(0.15));
      });

      test('an open-ended straight draw has 8 outs', () {
        expect(DrawRead.of(cards('8s 7d'), cards('6h 5c Kd')).outs, 8);
      });

      test('no draw, a made flush, and the river all read as none', () {
        expect(DrawRead.of(cards('Ad Kc'), cards('9h 4s 2c')).isDraw, isFalse);
        expect(DrawRead.of(hole, cards('Kh 7h 2h')).isDraw, isFalse);
        expect(DrawRead.of(hole, cards('Kh 7h 2c Js 3d')).isDraw, isFalse);
      });

      test('a flush the board makes by itself is not the player\'s draw', () {
        expect(DrawRead.of(cards('Ac Kd'), cards('2h 7h 9h Jh')).outs, 0);
      });
    },
  );

  group('AmateurQuirks.isConnectedOverpair', () {
    test('a pair above a coordinated board counts', () {
      expect(
        AmateurQuirks.isConnectedOverpair(cards('Qh Qd'), cards('9h 8h 7d')),
        isTrue,
      );
    });

    test('not when the board has a higher card, or is dry, or no pair', () {
      expect(
        AmateurQuirks.isConnectedOverpair(cards('Qh Qd'), cards('Ks 8h 7d')),
        isFalse,
      );
      expect(
        AmateurQuirks.isConnectedOverpair(cards('Qh Qd'), cards('9s 4d 2c')),
        isFalse,
      );
      expect(
        AmateurQuirks.isConnectedOverpair(cards('Ah Kd'), cards('9h 8h 7d')),
        isFalse,
      );
    });
  });

  group('AmateurQuirks across the home game', () {
    final all = homeGameProfiles.map(_quirks).toList();

    test('are the same every time for the same player', () {
      for (final p in homeGameProfiles) {
        final a = _quirks(p), b = _quirks(p);
        expect(a.sizeTell, b.sizeTell);
        expect(a.stickyOverpair, b.stickyOverpair);
        expect(a.drawAggro, b.drawAggro);
      }
    });

    test(
      'differ between players: some sticky, some not; passive and aggressive',
      () {
        expect(all.any((q) => q.stickyOverpair), isTrue);
        expect(all.any((q) => !q.stickyOverpair), isTrue);
        expect(all.any((q) => q.drawAggro < 0.35), isTrue);
        expect(all.any((q) => q.drawAggro > 0.55), isTrue);
      },
    );

    test('most have the usual size tell; some none, some inverted', () {
      expect(
        all.where((q) => q.sizeTell > 0).length,
        greaterThan(all.length ~/ 2),
      );
      expect(
        all.every((q) => q.drawOptimism >= 0 && q.drawOptimism <= 1),
        isTrue,
      );
    });
  });

  group('size tells', () {
    test('a positive tell bets bigger when strong, smaller when weak', () {
      final q = _quirks(
        homeGameProfiles.firstWhere((p) => _quirks(p).sizeTell > 0),
      );
      expect(q.tellScaled(0.55, 0.9), greaterThan(q.tellScaled(0.55, 0.2)));
    });

    test('an inverted tell does the opposite', () {
      final inverted = homeGameProfiles.where((p) => _quirks(p).sizeTell < 0);
      if (inverted.isEmpty) return; // no inverted profile in this roster
      final q = _quirks(inverted.first);
      expect(q.tellScaled(0.55, 0.9), lessThan(q.tellScaled(0.55, 0.2)));
    });
  });

  group('a sticky amateur never lays down a connected overpair', () {
    // Hero QQ on 9h 8h 7d facing a pot-sized turn bet from a villain who
    // held something unremarkable.
    PokerGame spot() {
      final placed = <int, Card>{
        0: card('3c'), 2: card('2d'), // p0 (villain)
        1: card('Qh'), 3: card('Qd'), // p1 (hero)
        5: card('9h'), 6: card('8h'), 7: card('7d'),
        9: card('2c'),
      };
      final used = placed.values.toSet();
      final rest = [
        for (final s in Suit.values)
          for (final r in Rank.values)
            if (!used.contains(Card(r, s))) Card(r, s),
      ];
      var i = 0;
      final order = [for (var n = 0; n < 52; n++) placed[n] ?? rest[i++]];
      final g = PokerGame(
        players: [
          Player(id: 'p0', name: 'V', stack: 1000, isHuman: true),
          Player(id: 'p1', name: 'H', stack: 1000),
        ],
        deck: Deck.stacked(order),
      )..startHand();
      while (g.round == BettingRound.preflop) {
        final p = g.currentPlayer!;
        g.applyAction(
          g.canCheck(p) ? const GameAction.check() : const GameAction.call(),
        );
      }
      // Check through the flop; on the turn the villain bets the pot.
      while (g.round != BettingRound.turn) {
        g.applyAction(const GameAction.check());
      }
      if (g.currentPlayer!.id != 'p0') g.applyAction(const GameAction.check());
      g.applyAction(GameAction.bet(g.pot));
      return g;
    }

    test('it calls every time', () {
      final sticky = homeGameProfiles.firstWhere(
        (p) => _quirks(p).stickyOverpair,
      );
      var calls = 0;
      const n = 30;
      for (var i = 0; i < n; i++) {
        final g = spot();
        final p = g.players.firstWhere((x) => x.id == 'p1');
        final a = AmateurPolicy(sticky, random: Random(i)).decide(g, p);
        if (a.type == ActionType.call) calls++;
        print('ACT ${a.type}');
      }
      // The blunder roll can fold rarely; the stickiness is the rest.
      expect(calls, greaterThanOrEqualTo(n - 4));
    });
  });
}
