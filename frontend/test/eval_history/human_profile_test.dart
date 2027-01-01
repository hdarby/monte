import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/hand_history.dart';
import 'package:monte/features/eval_history/data/file_eval_history_store.dart';
import 'package:monte/features/eval_history/domain/eval_hand.dart';
import 'package:monte/features/eval_history/domain/human_profile.dart';

/// A hand folded to seat 0 (the button) of an [n]-handed table, who raises.
EvalHand _hand(int n, {bool human = true}) {
  EvalHandPlayer seat(int offset) => EvalHandPlayer(
    id: 'e$offset',
    name: 'P$offset',
    modelId: offset == 0 && human ? 'human' : 'x',
    modelLabel: 'x',
    position: positionLabel(offset, n),
    seatsFromButton: offset,
    holeCards: const ['As', 'Kd'],
    startingStack: 1000,
    finalStack: 1000,
    folded: offset != 0,
  );
  ActionRecord act(int offset, ActionType type, int amount, int pot) =>
      ActionRecord(
        playerId: 'e$offset',
        street: BettingRound.preflop,
        type: type,
        amount: amount,
        potAfter: pot,
      );
  return EvalHand(
    handNumber: n,
    smallBlind: 5,
    bigBlind: 10,
    players: [for (var i = 0; i < n; i++) seat(i)],
    actions: [
      for (var i = 3; i < n; i++) act(i, ActionType.fold, 0, 15),
      act(0, ActionType.raise, 25, 40),
    ],
    board: const [],
    results: const [],
  );
}

void main() {
  test('a short-handed hand counts as the late seat it is', () {
    final full = HumanProfile.of([_hand(9)]);
    final short = HumanProfile.of([_hand(5)]);
    expect(short.shortHanded, 1);
    expect(short.vpip, full.vpip);
    expect(short.pfr, full.pfr);
    expect(short.limp.made, 0);
  });

  test('hands without the human are ignored', () {
    expect(HumanProfile.of([_hand(9, human: false)]).hands, 0);
  });

  test("wiping the tuning history keeps the human's hands", () async {
    final dir = Directory.systemTemp.createTempSync('human');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = FileEvalHistoryStore(dir)
      ..record(_hand(9))
      ..record(_hand(8, human: false));
    await store.wipe();
    expect(await store.count(), 0);
    final kept = File('${dir.path}/human_hands.jsonl').readAsLinesSync();
    expect(kept, hasLength(1));
  });
}
