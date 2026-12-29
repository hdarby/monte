import 'dart:math';

import 'package:monte/core/domain/ai/mental_state.dart';
import 'package:monte/core/domain/ai/opponent_reads.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/ai/player_stats.dart';
import 'package:monte/core/domain/ai/trigger_observer.dart';
import 'package:monte/core/domain/engine/decision_policy.dart';
import 'package:monte/core/domain/engine/deck.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/player.dart';
import 'package:monte/core/domain/hand_history.dart';
import 'package:monte/features/tournament/data/chronicle_recorder.dart';
import 'package:monte/features/tournament/data/seat_brain.dart';
import 'package:monte/features/tournament/domain/chronicle/hand_digest.dart';
import 'package:monte/features/tournament/domain/tournament_snapshot.dart'
    show StandingKind;

/// One seat as a worker needs to see it.
class SeatJob {
  const SeatJob({
    required this.id,
    required this.index,
    required this.name,
    required this.stack,
    required this.profile,
    required this.kind,
    required this.reentryAvailable,
    this.mental,
    this.reads = const {},
  });

  final String id;

  /// The seat's entrant number, which its random streams are derived from.
  final int index;
  final String name;
  final int stack;
  final PlayerProfile profile;
  final StandingKind kind;
  final bool reentryAvailable;
  final MentalState? mental;

  /// What this seat knows about each tablemate, keyed by their seat id.
  final Map<String, PlayerStats> reads;
}

/// One hand to play at one background table. Plain data only: it crosses an
/// isolate boundary.
class TableJob {
  const TableJob({
    required this.tableId,
    required this.seats,
    required this.button,
    required this.handNumber,
    required this.tournamentSeed,
    required this.smallBlind,
    required this.bigBlind,
    required this.ante,
    required this.chipUnit,
    required this.gameType,
    required this.field,
    required this.tableCount,
    required this.icmAware,
    required this.chronicle,
    required this.levelIndex,
    required this.averageStack,
    this.notables = const [],
  });

  final int tableId;
  final List<SeatJob> seats;
  final int button;
  final int handNumber;
  final int tournamentSeed;
  final int smallBlind;
  final int bigBlind;
  final int ante;
  final int chipUnit;
  final GameType gameType;
  final FieldView field;
  final int tableCount;
  final bool icmAware;

  /// Whether to write the hand up for the recap.
  final bool chronicle;
  final int levelIndex;
  final int averageStack;
  final List<String> notables;
}

/// What happened. Nothing is applied until the controller accepts it.
class TableResult {
  const TableResult({
    required this.job,
    this.stacks = const {},
    this.button = 0,
    this.dealt = 0,
    this.mental = const {},
    this.digest,
    this.error,
  });

  final TableJob job;
  final Map<String, int> stacks;
  final int button;

  /// Players dealt cards, for the table's game-format orbit.
  final int dealt;
  final Map<String, MentalState> mental;
  final HandDigest? digest;

  /// Set when the hand threw; nothing else is meaningful then.
  final String? error;
}

/// Plays [TableJob]s, keeping each seat's brain between hands so it is only
/// built once per worker.
class TableHandRunner {
  final Map<String, _Brain> _brains = {};

  TableResult play(TableJob job) {
    final players = [
      for (final s in job.seats) Player(id: s.id, name: s.name, stack: s.stack),
    ];
    final game = PokerGame(
      players: players,
      smallBlind: job.smallBlind,
      bigBlind: job.bigBlind,
      ante: job.ante,
      chipUnit: job.chipUnit,
      gameType: job.gameType,
      deck: Deck(
        random: Random(
          job.tournamentSeed * 131071 + job.tableId * 8191 + job.handNumber,
        ),
      ),
    )..buttonIndex = job.button % players.length;
    game.startHand();
    final dealt = players.where((p) => p.hole.isNotEmpty).length;
    if (game.isHandOver) {
      return TableResult(
        job: job,
        stacks: {for (final s in job.seats) s.id: s.stack},
        button: job.button,
        dealt: dealt,
      );
    }

    final seats = {for (final s in job.seats) s.id: s};
    for (final s in job.seats) {
      (_brains[s.id]?.profileId == s.profile.id
              ? _brains[s.id]!
              : _brains[s.id] = _Brain(s, job))
          .prepare(s, job);
    }

    final actions = job.chronicle ? <ActionRecord>[] : null;
    while (!game.isHandOver) {
      final cur = game.currentPlayer;
      if (cur == null) break;
      final street = game.round;
      final action = _brains[cur.id]!.decider.decide(game, cur);
      game.applyAction(action);
      actions?.add(
        ActionRecord(
          playerId: cur.id,
          street: street,
          type: action.type,
          amount: action.amount,
          potAfter: game.pot,
        ),
      );
    }

    final mental = MentalTable();
    for (final s in job.seats) {
      final state = s.mental;
      if (state != null) mental.put(s.id, state);
    }
    mental.observeResults(
      seatIds: [for (final p in players) p.id],
      bigBlind: job.bigBlind,
      profileOf: (id) => seats[id]?.profile,
      netOf: (id) =>
          players.firstWhere((p) => p.id == id).stack - seats[id]!.stack,
      enteredPot: (id) => players.firstWhere((p) => p.id == id).vpip,
    );

    final fired = <FiredTrigger>[
      for (final s in job.seats) ..._brains[s.id]!.triggers.drain(),
    ]..sort((a, b) => a.street.index.compareTo(b.street.index));

    HandDigest? digest;
    if (actions != null) {
      digest =
          ChronicleRecorder(
            chronicle: null,
            enabled: true,
            kindForSeat: (id) => seats[id]!.kind,
            profileForSeat: (id) => seats[id]?.profile,
          ).digest(
            game,
            pre: {for (final s in job.seats) s.id: s.stack},
            tableId: job.tableId,
            busted: {
              for (final p in players)
                if (p.stack == 0 && seats[p.id]!.stack > 0) p.id,
            },
            levelIndex: job.levelIndex,
            notables: job.notables,
            actions: actions,
            firedTriggers: fired,
          );
    }

    return TableResult(
      job: job,
      stacks: {for (final p in players) p.id: p.stack},
      button: game.buttonIndex,
      dealt: dealt,
      mental: {
        for (final s in job.seats)
          if (mental.stateFor(s.id) != null) s.id: mental.stateFor(s.id)!,
      },
      digest: digest,
    );
  }
}

/// A cached brain plus the per-hand inputs it reads through.
class _Brain implements OpponentReads, MentalReads {
  _Brain(SeatJob first, TableJob job)
    : profileId = first.profile.id,
      _seat = first,
      _job = job {
    decider = buildSeatDecider(
      first.profile,
      random: _random,
      icmRandom: _icmRandom,
      icmAware: job.icmAware,
      context: (_, p) => _job.field.contextFor(
        p.id,
        p.stack,
        reentryAvailable: _seat.reentryAvailable,
      ),
      tableCount: () => _job.tableCount,
      equityTableCount: () => _job.tableCount,
      reads: this,
      triggers: triggers,
      mental: this,
    );
  }

  final String profileId;
  final TriggerLog triggers = TriggerLog();
  final _HandRandom _random = _HandRandom();
  final _HandRandom _icmRandom = _HandRandom();
  late final DecisionPolicy decider;
  SeatJob _seat;
  TableJob _job;

  /// Points the brain at this hand. Seeding per hand makes the result depend on
  /// the hand, not on which worker played it or what it played before.
  void prepare(SeatJob seat, TableJob job) {
    _seat = seat;
    _job = job;
    final salt = job.tournamentSeed * 1000003 + job.handNumber * 31;
    _random.reseed(salt + seat.index);
    _icmRandom.reseed(salt * 977 + seat.index);
    triggers.clear();
  }

  @override
  PlayerStats? forSeat(String seatPlayerId) => _seat.reads[seatPlayerId];

  @override
  MentalState? stateFor(String seatId) =>
      seatId == _seat.id ? _seat.mental : null;
}

class _HandRandom implements Random {
  Random _inner = Random(0);

  void reseed(int seed) => _inner = Random(seed);

  @override
  bool nextBool() => _inner.nextBool();

  @override
  double nextDouble() => _inner.nextDouble();

  @override
  int nextInt(int max) => _inner.nextInt(max);
}
