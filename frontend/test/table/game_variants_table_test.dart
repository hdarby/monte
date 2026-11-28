import 'package:flutter_test/flutter_test.dart';
import 'package:monte/core/domain/ai/bot_spec.dart';
import 'package:monte/core/domain/ai/player_profiles.dart';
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
  group('StandUpTracker', () {
    test('every participant starts on the hook', () {
      final tracker = StandUpTracker({'a', 'b', 'c'}, 50);
      expect(tracker.onHook, {'a', 'b', 'c'});
      expect(tracker.pot, 150);
    });

    test('winning a hand takes you off the hook for good', () {
      final tracker = StandUpTracker({'a', 'b', 'c'}, 50);
      tracker.markWon('a');
      expect(tracker.onHook, {'b', 'c'});
    });

    test(
      'busting is irrelevant — only a win changes hook status',
      () {
        final tracker = StandUpTracker({'a', 'b'}, 50);
        // There is deliberately no "mark busted" method at all any more:
        // busting without ever winning a hand is exactly what leaves a
        // participant on the hook when the game ends.
        expect(tracker.onHook, {'a', 'b'});
        tracker.markWon('b');
        expect(tracker.onHook, {'a'});
      },
    );

    test('marking an already-off-hook or unknown identity is a no-op', () {
      final tracker = StandUpTracker({'a', 'b'}, 50);
      tracker.markWon('a');
      tracker.markWon('a'); // already off
      tracker.markWon('nobody'); // never a participant
      expect(tracker.onHook, {'b'});
    });

    test(
      'settles the moment only one participant is still on the hook',
      () {
        final tracker = StandUpTracker({'a', 'b', 'c'}, 50);
        expect(tracker.isResolved, isFalse);
        tracker.markWon('a');
        expect(tracker.isResolved, isFalse); // two still on the hook
        tracker.markWon('b');
        expect(tracker.isResolved, isTrue); // only 'c' left — settled
        expect(tracker.loser, 'c');
        expect(tracker.pot, 150);
      },
    );

    test('a trailing win after settlement does not reopen the bet', () {
      final tracker = StandUpTracker({'a', 'b'}, 50);
      tracker.markWon('a'); // settles immediately — only 'b' left
      expect(tracker.isResolved, isTrue);
      expect(tracker.loser, 'b');
      tracker.markWon('b'); // too late, the bet is already decided
      expect(tracker.loser, 'b');
      expect(tracker.onHook, {'b'});
    });

    test(
      'a last-two chop — both win the same hand at once — leaves no loser',
      () {
        // The real scenario this protects: the last two on-hook
        // participants split a pot together in one hand. Processing them
        // one `markWon` call at a time would settle the bet after the
        // first (only one left on the hook) and then silently refuse the
        // second's win, wrongly leaving them as "the loser" despite having
        // won the same hand — `markWonThisHand` batches them instead.
        final tracker = StandUpTracker({'a', 'b'}, 50);
        tracker.markWonThisHand({'a', 'b'});
        expect(tracker.isResolved, isTrue);
        expect(tracker.onHook, isEmpty);
        expect(tracker.loser, isNull);
      },
    );

    test(
      'processing winners one at a time (not a true chop) still locks in '
      'the loser correctly',
      () {
        final tracker = StandUpTracker({'a', 'b'}, 50);
        tracker.markWon('a'); // settles immediately — only 'b' left
        expect(tracker.isResolved, isTrue);
        expect(tracker.loser, 'b');
      },
    );

    test(
      'is keyed by stable identity end to end, not seat id — '
      'both participants show the badge as soon as the game starts',
      () async {
        // The participant picker stores identities ('human', a profile id),
        // never raw seat ids — a real regression once: storing seat ids
        // there meant nothing a player picked ever matched `_identityOf`,
        // and no badge ever appeared for anyone.
        final pro = builtInProfiles.first;
        final repo = LocalGameRepository(
          config: TableConfig(
            playerCount: 2,
            startingStack: 1000,
            smallBlind: 5,
            bigBlind: 10,
            botThinkTime: Duration.zero,
            seatBots: [BotSpec(profile: pro)],
            variants: GameVariantSettings(
              standUp: StandUpSettings(
                enabled: true,
                buyInMultiplier: 20,
                participantIds: {'human', pro.id},
              ),
            ),
          ),
        );
        addTearDown(repo.dispose);
        await repo.newGame();

        expect(_seat(repo, 'human').onStandUpHook, isTrue);
        expect(
          repo.snapshot.seats.where((s) => !s.isHuman).first.onStandUpHook,
          isTrue,
        );
        expect(
          repo.snapshot.standUpSummary,
          'Stand-up: 2 of 2 still on the hook — 200 each.',
        );
      },
    );

    test(
      'stale identities from past reseats never inflate the count past '
      'the actual number of seats',
      () async {
        // A long session's worth of replaced bots can leave settings with
        // more `participantIds` than the table has ever had seats — a real
        // regression once ("11 of 19 still on the hook" on a 10-handed
        // table): nothing ever pruned an old identity once its seat got
        // reseated with someone else, since the picker can only show
        // checkboxes for *current* seats, never uncheck a ghost.
        final pro = builtInProfiles.first;
        final repo = LocalGameRepository(
          config: TableConfig(
            playerCount: 2,
            startingStack: 1000,
            smallBlind: 5,
            bigBlind: 10,
            botThinkTime: Duration.zero,
            seatBots: [BotSpec(profile: pro)],
            variants: GameVariantSettings(
              standUp: StandUpSettings(
                enabled: true,
                buyInMultiplier: 20,
                participantIds: {
                  'human',
                  pro.id,
                  'ghost_from_a_bot_replaced_long_ago',
                  'another_stale_ghost',
                },
              ),
            ),
          ),
        );
        addTearDown(repo.dispose);
        await repo.newGame();

        expect(
          repo.snapshot.standUpSummary,
          'Stand-up: 2 of 2 still on the hook — 200 each.',
        );
      },
    );
  });

  group('stand-up settlement', () {
    test(
      'pays the loser\'s buy-in to the winner out of real chips, '
      'forcing a rebuy if the loser can\'t otherwise cover it',
      () async {
        // Real profile decider for the bot (not the always-call stub) so it
        // has a trackable catalog identity — `_sevenDeuceWinsDeal`'s cards
        // still force the outcome: the human's two pair beats the bot's
        // pocket kings regardless of how the betting actually goes, and the
        // human never bets or raises here, so the bot never faces anything
        // to fold to.
        final pro = builtInProfiles.first;
        const bigBlind = 10;
        const startingStack = 1000;
        const buyInMultiplier = 150; // owed (one winner) = 1500 > either stack
        final repo = LocalGameRepository(
          config: TableConfig(
            playerCount: 2,
            startingStack: startingStack,
            smallBlind: 5,
            bigBlind: bigBlind,
            botThinkTime: Duration.zero,
            seatBots: [BotSpec(profile: pro)],
            deckBuilder: () => Deck.stacked(_sevenDeuceWinsDeal()),
            variants: GameVariantSettings(
              standUp: StandUpSettings(
                enabled: true,
                buyInMultiplier: buyInMultiplier,
                participantIds: {'human', pro.id},
              ),
            ),
          ),
        );
        addTearDown(repo.dispose);
        await repo.newGame();
        await _checkDownToShowdown(repo);

        const owed = buyInMultiplier * bigBlind; // 1500
        expect(repo.snapshot.log.any((l) => l.contains('forced to rebuy')), isTrue);
        expect(
          repo.snapshot.log.any(
            (l) => l.contains('never won a hand — pays out $owed'),
          ),
          isTrue,
        );
        // Exactly one rebuy's worth of real chips got created (the forced
        // top-up), and the loser's own stack can't have gone negative —
        // the bot's actual pre-settlement stack isn't pinned down exactly
        // (the real profile decider chooses its own bet sizes along the
        // way), so this checks the mechanism's invariants rather than a
        // precise number: the bot still has *something* (never went
        // negative), and the human — having won both the hand itself and
        // the side bet — ends up well clear of its starting stack.
        final bot = repo.snapshot.seats.firstWhere((s) => !s.isHuman);
        expect(bot.stack, greaterThanOrEqualTo(0));
        final human = _seat(repo, 'human');
        expect(human.stack, greaterThan(startingStack + owed - bigBlind));
      },
    );

    test('settles quietly with no payout when everyone has won a hand', () {
      // Direct unit coverage (no repository needed): the "simultaneous
      // finish" case has no loser at all, so there is nothing to pay.
      final tracker = StandUpTracker({'a', 'b'}, 50);
      tracker.markWonThisHand({'a', 'b'});
      expect(tracker.isResolved, isTrue);
      expect(tracker.loser, isNull);
    });
  });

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
