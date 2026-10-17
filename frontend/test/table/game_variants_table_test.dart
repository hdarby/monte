import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/decision_policy.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/player.dart';
import 'package:monte/core/domain/game/game_variant_settings.dart';
import 'package:monte/features/table/data/local_game_repository.dart';
import 'package:monte/features/table/domain/table_snapshot.dart';

import '../_helpers.dart';

/// Never folds, never raises — checks when it can, calls (or shoves, if the
/// call would exceed its stack) otherwise. Deterministic opponent so the test
/// controls the whole hand through the human's own actions.
class _AlwaysCallPolicy implements DecisionPolicy {
  @override
  GameAction decide(PokerGame game, Player player) {
    final toCall = game.callAmount(player);
    if (toCall == 0) return const GameAction.check();
    if (toCall >= player.stack) return const GameAction.allIn();
    return const GameAction.call();
  }
}

/// Human: 7♣2♦. Bot: K♠K♥. Board: 7♥9♠2♠ Jd 4♣ — the flop pairs the board
/// twice, giving the human two pair (sevens and deuces) that beats the bot's
/// pocket kings (never improving — no king anywhere else in the deck used)
/// at showdown, regardless of how the streets get there.
List<Card> _sevenDeuceWinsDeal() {
  final placed = <int, Card>{
    0: card('7c'), 2: card('2d'), // human
    1: card('Ks'), 3: card('Kh'), // bot
    5: card('7h'), 6: card('9s'), 7: card('2s'), // flop
    9: card('Jd'), // turn
    11: card('4c'), // river
  };
  final used = placed.values.toSet();
  final rest = [
    for (final suit in Suit.values)
      for (final rank in Rank.values)
        if (!used.contains(Card(rank, suit))) Card(rank, suit),
  ];
  var r = 0;
  return [for (var i = 0; i < 52; i++) placed[i] ?? rest[r++]];
}

LocalGameRepository _repo({
  required GameVariantSettings variants,
  int stack = 1000,
}) => LocalGameRepository(
  config: TableConfig(
    playerCount: 2,
    startingStack: stack,
    smallBlind: 5,
    bigBlind: 10,
    botThinkTime: Duration.zero,
    deckBuilder: () => Deck.stacked(_sevenDeuceWinsDeal()),
    deciderBuilder: (_) => _AlwaysCallPolicy(),
    variants: variants,
  ),
);

SeatView _seat(LocalGameRepository repo, String id) =>
    repo.snapshot.seats.firstWhere((s) => s.id == id);

Future<void> _checkDownToShowdown(LocalGameRepository repo) async {
  while (!repo.snapshot.isHandOver) {
    expect(repo.snapshot.isHumanTurn, isTrue);
    final ctx = repo.snapshot.actionContext!;
    await repo.submitAction(
      ctx.canCheck ? const GameAction.check() : const GameAction.call(),
    );
  }
}

void main() {
  group('the 7-2 bounty', () {
    test('pays when the hand genuinely checks down to the river', () async {
      final repo = _repo(
        variants: const GameVariantSettings(
          sevenDeuce: SevenDeuceSettings(enabled: true, bountyMultiplier: 1),
        ),
      );
      addTearDown(repo.dispose);
      await repo.newGame();
      await _checkDownToShowdown(repo);

      expect(
        repo.snapshot.log.any((l) => l.contains('wins the bounty')),
        isTrue,
      );
    });

    test(
      'river-only: does not pay when decided by an all-in before the river',
      () async {
        final repo = _repo(
          variants: const GameVariantSettings(
            sevenDeuce: SevenDeuceSettings(
              enabled: true,
              bountyMultiplier: 1,
              riverOnly: true,
            ),
          ),
        );
        addTearDown(repo.dispose);
        await repo.newGame();

        // Human shoves preflop; the always-call bot goes with it — the board
        // runs out automatically, nobody ever acts on flop/turn/river.
        await repo.submitAction(const GameAction.allIn());

        expect(repo.snapshot.isHandOver, isTrue);
        expect(_seat(repo, 'human').stack, greaterThan(0)); // human won
        expect(
          repo.snapshot.log.any((l) => l.contains('wins the bounty')),
          isFalse,
        );
      },
    );

    test(
      'river-only: does pay when the same all-in line instead checks it down',
      () async {
        // Control: identical cards, but a genuine river check this time, to
        // confirm the previous test's silence was the river-only rule and
        // not some other reason the bounty never fires on this deal.
        final repo = _repo(
          variants: const GameVariantSettings(
            sevenDeuce: SevenDeuceSettings(
              enabled: true,
              bountyMultiplier: 1,
              riverOnly: true,
            ),
          ),
        );
        addTearDown(repo.dispose);
        await repo.newGame();
        await _checkDownToShowdown(repo);

        expect(
          repo.snapshot.log.any((l) => l.contains('wins the bounty')),
          isTrue,
        );
      },
    );

    test('never pays on a bomb-pot hand', () async {
      final repo = _repo(
        variants: const GameVariantSettings(
          sevenDeuce: SevenDeuceSettings(enabled: true, bountyMultiplier: 1),
          bombPot: BombPotSettings(
            enabled: true,
            trigger: BombPotTrigger.manualOnly,
            anteMultiplier: 5,
          ),
        ),
      );
      addTearDown(repo.dispose);
      repo.forceBombPotNextHand();
      await repo.newGame();

      expect(repo.snapshot.isBombPotHand, isTrue);
      await _checkDownToShowdown(repo);

      expect(
        repo.snapshot.log.any((l) => l.contains('wins the bounty')),
        isFalse,
      );
    });
  });
}
