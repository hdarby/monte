import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/hand_history.dart';
import 'package:monte/features/eval_history/domain/eval_hand.dart';
import 'package:monte/features/eval_history/domain/eval_metrics.dart';
import 'package:monte/features/eval_history/domain/fidelity_report.dart';

EvalHandPlayer _pl(
  String id,
  String model, {
  String pos = 'UTG',
  double? vpipTarget,
  double? pfrTarget,
}) => EvalHandPlayer(
  id: id,
  name: id,
  modelId: model,
  modelLabel: model,
  position: pos,
  seatsFromButton: 0,
  holeCards: const ['As', 'Ks'],
  startingStack: 300,
  finalStack: 300,
  folded: false,
  vpipTarget: vpipTarget,
  pfrTarget: pfrTarget,
);

ActionRecord _ac(String id, BettingRound street, ActionType type) =>
    ActionRecord(
      playerId: id,
      street: street,
      type: type,
      amount: 0,
      potAfter: 0,
    );

EvalHand _hand(
  List<ActionRecord> actions, {
  List<EvalHandPlayer>? players,
  List<String> board = const ['Ah', 'Kd', '2c'],
}) => EvalHand(
  handNumber: 1,
  smallBlind: 1,
  bigBlind: 3,
  board: board,
  players: players ?? [_pl('p0', 'A'), _pl('p1', 'B')],
  actions: actions,
  results: const [],
);

const _pre = BettingRound.preflop;
const _flop = BettingRound.flop;

void main() {
  group('continuation bets', () {
    test(
      'the preflop aggressor betting the flop is a c-bet; folding is the response',
      () {
        final m = EvalMetrics.byModel([
          _hand([
            _ac('p0', _pre, ActionType.raise),
            _ac('p1', _pre, ActionType.call),
            _ac('p1', _flop, ActionType.check),
            _ac('p0', _flop, ActionType.bet),
            _ac('p1', _flop, ActionType.fold),
          ]),
        ]);
        expect(m['A']!.cbetOpportunities, 1);
        expect(m['A']!.cbetPct, 100);
        expect(m['B']!.facedCbet, 1);
        expect(m['B']!.foldToCbet, 100);
      },
    );

    test(
      'checking back as the aggressor is an opportunity missed, not a c-bet',
      () {
        final m = EvalMetrics.byModel([
          _hand([
            _ac('p0', _pre, ActionType.raise),
            _ac('p1', _pre, ActionType.call),
            _ac('p1', _flop, ActionType.check),
            _ac('p0', _flop, ActionType.check),
          ]),
        ]);
        expect(m['A']!.cbetOpportunities, 1);
        expect(m['A']!.cbets, 0);
        expect(m['B']!.facedCbet, 0);
      },
    );

    test('a donk bet into the aggressor removes the c-bet opportunity', () {
      final m = EvalMetrics.byModel([
        _hand([
          _ac('p0', _pre, ActionType.raise),
          _ac('p1', _pre, ActionType.call),
          _ac('p1', _flop, ActionType.bet),
          _ac('p0', _flop, ActionType.call),
        ]),
      ]);
      expect(m['A']!.cbetOpportunities, 0);
      expect(m['B']!.facedCbet, 0);
    });

    test('the c-bettor is the LAST preflop raiser, not the opener', () {
      final m = EvalMetrics.byModel([
        _hand([
          _ac('p0', _pre, ActionType.raise),
          _ac('p1', _pre, ActionType.raise), // 3-bet
          _ac('p0', _pre, ActionType.call),
          _ac('p0', _flop, ActionType.check),
          _ac('p1', _flop, ActionType.bet),
          _ac('p0', _flop, ActionType.call),
        ]),
      ]);
      expect(m['B']!.cbetOpportunities, 1);
      expect(m['B']!.cbets, 1);
      expect(m['A']!.cbetOpportunities, 0);
      expect(m['A']!.facedCbet, 1);
      expect(m['A']!.foldedToCbet, 0);
    });
  });

  group('check-raise', () {
    test('check, face a bet, raise = one opportunity, one check-raise', () {
      final m = EvalMetrics.byModel([
        _hand([
          _ac('p0', _pre, ActionType.raise),
          _ac('p1', _pre, ActionType.call),
          _ac('p1', _flop, ActionType.check),
          _ac('p0', _flop, ActionType.bet),
          _ac('p1', _flop, ActionType.raise),
        ]),
      ]);
      expect(m['B']!.checkRaiseOpportunities, 1);
      expect(m['B']!.checkRaises, 1);
      expect(m['B']!.checkRaisePct, 100);
    });

    test('check then call is an opportunity declined', () {
      final m = EvalMetrics.byModel([
        _hand([
          _ac('p0', _pre, ActionType.raise),
          _ac('p1', _pre, ActionType.call),
          _ac('p1', _flop, ActionType.check),
          _ac('p0', _flop, ActionType.bet),
          _ac('p1', _flop, ActionType.call),
        ]),
      ]);
      expect(m['B']!.checkRaiseOpportunities, 1);
      expect(m['B']!.checkRaises, 0);
    });

    test('checking and never facing a bet is not an opportunity', () {
      final m = EvalMetrics.byModel([
        _hand([
          _ac('p0', _pre, ActionType.raise),
          _ac('p1', _pre, ActionType.call),
          _ac('p1', _flop, ActionType.check),
          _ac('p0', _flop, ActionType.check),
        ]),
      ]);
      expect(m['B']!.checkRaiseOpportunities, 0);
    });
  });

  group('fold to 3-bet', () {
    test('the opener folding to a re-raise counts', () {
      final m = EvalMetrics.byModel([
        _hand(board: const [], [
          _ac('p0', _pre, ActionType.raise),
          _ac('p1', _pre, ActionType.raise),
          _ac('p0', _pre, ActionType.fold),
        ]),
      ]);
      expect(m['A']!.facedThreeBet, 1);
      expect(m['A']!.foldToThreeBet, 100);
      expect(m['B']!.facedThreeBet, 0);
    });

    test('calling the 3-bet is faced but not folded', () {
      final m = EvalMetrics.byModel([
        _hand(board: const [], [
          _ac('p0', _pre, ActionType.raise),
          _ac('p1', _pre, ActionType.raise),
          _ac('p0', _pre, ActionType.call),
        ]),
      ]);
      expect(m['A']!.facedThreeBet, 1);
      expect(m['A']!.foldedToThreeBet, 0);
    });

    test('an unraised pot never creates the spot', () {
      final m = EvalMetrics.byModel([
        _hand(board: const [], [
          _ac('p0', _pre, ActionType.raise),
          _ac('p1', _pre, ActionType.fold),
        ]),
      ]);
      expect(m['A']!.facedThreeBet, 0);
    });
  });

  group('FidelityReport', () {
    // One preflop decision per hand: raise or fold. Target VPIP 25 / PFR 20.
    ModelMetrics sample(int hands, int raises, {bool withTarget = true}) {
      final all = <EvalHand>[
        for (var i = 0; i < hands; i++)
          _hand(
            board: const [],
            players: [
              _pl(
                'p0',
                'M',
                vpipTarget: withTarget ? 0.25 : null,
                pfrTarget: withTarget ? 0.20 : null,
              ),
              _pl('p1', 'X'),
            ],
            [_ac('p0', _pre, i < raises ? ActionType.raise : ActionType.fold)],
          ),
      ];
      return EvalMetrics.byModel(all)['M']!;
    }

    FidelityStat stat(FidelityReport r, String name) =>
        r.stats.firstWhere((s) => s.name == name);

    test('a stat within sampling noise of its target is on target', () {
      final r = FidelityReport.of(sample(200, 50)); // VPIP 25%
      expect(stat(r, 'VPIP').verdict, FidelityVerdict.onTarget);
      expect(stat(r, 'VPIP').z!.abs(), lessThan(0.01));
    });

    test('a large gap on an adequate sample is drift, ranked worst first', () {
      final r = FidelityReport.of(sample(200, 200)); // VPIP 100% vs 25%
      expect(stat(r, 'VPIP').verdict, FidelityVerdict.drifting);
      expect(r.drifting.first.name, anyOf('VPIP', 'PFR'));
      expect(r.drifting.length, 2);
      expect(
        r.drifting[0].z!.abs(),
        greaterThanOrEqualTo(r.drifting[1].z!.abs()),
      );
    });

    test('too few hands is inconclusive even with an enormous gap', () {
      final r = FidelityReport.of(sample(10, 10));
      expect(stat(r, 'VPIP').verdict, FidelityVerdict.inconclusive);
      expect(stat(r, 'VPIP').z, isNull);
      expect(r.drifting, isEmpty);
    });

    test('stats without any authored reference are never judged', () {
      final r = FidelityReport.of(sample(200, 50));
      for (final n in [
        'C-bet',
        'Fold to c-bet',
        'Check-raise',
        'Fold to 3-bet',
      ]) {
        expect(stat(r, n).verdict, FidelityVerdict.noReference, reason: n);
        expect(stat(r, n).target, isNull, reason: n);
      }
    });

    test('a model with no profile targets reports VPIP/PFR as noReference', () {
      final r = FidelityReport.of(sample(200, 50, withTarget: false));
      expect(stat(r, 'VPIP').verdict, FidelityVerdict.noReference);
      expect(stat(r, 'PFR').verdict, FidelityVerdict.noReference);
    });
  });
}
