import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/util/format.dart';
import 'package:monte/features/eval_history/domain/eval_hand.dart';
import 'package:monte/features/eval_history/domain/human_profile.dart';
import 'package:monte/features/eval_history/domain/session_report.dart';

/// One measurable thing to aim for in the next event.
class Goal {
  const Goal(this.text, this.measure, {this.atMost, this.atLeast});

  final String text;
  final Tally Function(HumanProfile) measure;
  final double? atMost;
  final double? atLeast;

  bool met(double rate) =>
      (atMost == null || rate <= atMost!) &&
      (atLeast == null || rate >= atLeast!);
}

/// Something in the human's play worth changing.
class Leak {
  const Leak(this.title, this.seen, this.fix, this.goal, {this.early = false});

  final String title;

  /// What the numbers show.
  final String seen;
  final String fix;
  final Goal goal;

  /// Too few chances behind it to be sure.
  final bool early;
}

/// The after-tournament report on how the human plays: their numbers, the same
/// numbers for the pros and amateurs they sat with, and what to change.
///
/// Rendered as markdown. It describes; nothing here becomes a bot.
class PlayReport {
  const PlayReport._();

  /// Chances below which a leak is only an early read.
  static const _enough = 20;

  static final _rows = <(String, String Function(HumanProfile))>[
    ('Hands played (VPIP)', (p) => _pct(p.vpip)),
    ('Raised preflop (PFR)', (p) => _pct(p.pfr)),
    ('3-bet', (p) => _of(p.threeBet)),
    ('Limped when first in', (p) => _of(p.limp)),
    ('Folded to a 3-bet', (p) => _of(p.foldToThreeBet)),
    ('Continuation bet', (p) => _of(p.continuationBet)),
    ('Folded to a bet', (p) => _of(p.foldToBet)),
    ('Bets per call', (p) => p.aggressionFactor?.toStringAsFixed(1) ?? '-'),
    ('Bets with no pair', (p) => _of(p.betWithAir)),
    ('Went to showdown', (p) => _of(p.sawShowdown)),
    ('Won at showdown', (p) => _of(p.wonAtShowdown)),
  ];

  /// [hands] are every hand the human has recorded; [eventId] is the one just
  /// finished.
  static String markdown(
    List<EvalHand> hands, {
    required String eventId,
    required Set<String> amateurIds,
    required Set<String> proIds,
    int? place,
    int? entrants,
  }) {
    bool isAmateur(EvalHandPlayer p) => amateurIds.contains(p.modelId);
    final event = [
      for (final h in hands)
        if (h.sessionId == eventId) h,
    ];
    final earlier = [
      for (final h in hands)
        if (h.sessionId != eventId) h,
    ];
    final before = HumanProfile.of(earlier, isAmateur: isAmateur);
    final now = HumanProfile.of(event, isAmateur: isAmateur);
    final all = HumanProfile.of(hands, isAmateur: isAmateur);
    final pros = HumanProfile.ofSeats(hands, (p) => proIds.contains(p.modelId));
    final amateurs = HumanProfile.ofSeats(hands, isAmateur);

    final out = StringBuffer();
    _writeResult(out, event, place, entrants);
    _writeGoals(out, before, now, all, earlier, pros, proIds);

    out.writeln('## Your leaks');
    final found = leaks(all, pros);
    if (found.isEmpty) {
      out.writeln('Nothing stands out yet.');
    }
    for (final leak in found) {
      out
        ..writeln('### ${leak.title}${leak.early ? ' (early read)' : ''}')
        ..writeln(leak.seen)
        ..writeln()
        ..writeln('**Fix:** ${leak.fix}')
        ..writeln();
    }

    out
      ..writeln('## Your numbers')
      ..writeln(
        '${now.hands} hands this event (${_bb(now.netBb)}), '
        '${all.hands} recorded in all.',
      )
      ..writeln()
      ..writeln('| | Before | This event | All events |')
      ..writeln('|---|---|---|---|');
    for (final (name, value) in _rows) {
      final was = before.hands == 0 ? '-' : value(before);
      out.writeln('| $name | $was | ${value(now)} | ${value(all)} |');
    }
    out
      ..writeln()
      ..writeln(
        'VPIP and PFR are adjusted to a 9-handed table, so short-handed play '
        'does not inflate them.',
      )
      ..writeln()
      ..writeln('## You, the pros and the amateurs')
      ..writeln('All events, measured the same way at your own tables.')
      ..writeln()
      ..writeln('| | You | Pros | Amateurs |')
      ..writeln('|---|---|---|---|');
    for (final (name, value) in _rows) {
      out.writeln(
        '| $name | **${value(all)}** | ${_bare(value(pros))} '
        '| ${_bare(value(amateurs))} |',
      );
    }

    _writePositions(out, all);
    _writeDepths(out, hands, isAmateur);
    writeCostliestHands(out, event);
    _writeBustout(out, event);
    return out.toString();
  }

  static void _writeResult(
    StringBuffer out,
    List<EvalHand> event,
    int? place,
    int? entrants,
  ) {
    final me = _humanId(event);
    if (me == null) return;
    final r = SessionReport.of(event, me);
    out.writeln('## This event');
    if (place != null) {
      final field = entrants == null ? '' : ' of $entrants';
      out.writeln(
        place == 1
            ? '**You won it$field.**'
            : '**Finished ${ordinal(place)}$field.**',
      );
    }
    out
      ..writeln(
        'Net ${_bb(r.netBb)}. Adjusted for all-in luck: '
        '${_bb(r.netBb - r.luckBb)}.',
      )
      ..writeln(
        r.luckBb < -20
            ? 'You ran below expectation, so not all of this is your doing.'
            : r.luckBb > 20
            ? 'You ran above expectation, so not all of this is your doing.'
            : 'Luck was close to even.',
      )
      ..writeln();
  }

  /// The goal the last report would have set, how this event did against it,
  /// and the next one. Worked out from the hands, so nothing is stored.
  static void _writeGoals(
    StringBuffer out,
    HumanProfile before,
    HumanProfile now,
    HumanProfile all,
    List<EvalHand> earlier,
    HumanProfile pros,
    Set<String> proIds,
  ) {
    final last = before.hands == 0
        ? null
        : leaks(
            before,
            HumanProfile.ofSeats(earlier, (p) => proIds.contains(p.modelId)),
          ).firstOrNull?.goal;
    final next = leaks(all, pros).firstOrNull?.goal;
    if (last == null && next == null) return;
    out.writeln('## Your goal');
    if (last != null) {
      final tally = last.measure(now);
      final verdict = tally.chances < 3
          ? 'too few chances to judge'
          : last.met(tally.rate!)
          ? '**met**'
          : '**not met**';
      out.writeln(
        'Last goal: ${last.text}. This event: ${_of(tally)}, $verdict.',
      );
    }
    if (next != null) out.writeln('**Next event:** ${next.text}.');
    out.writeln();
  }

  static const _seatNames = [
    'UTG',
    'UTG+1',
    'UTG+2',
    'LJ',
    'HJ',
    'CO',
    'BTN',
    'SB',
    'BB',
  ];

  static void _writePositions(StringBuffer out, HumanProfile all) {
    out
      ..writeln('## By position')
      ..writeln(
        'All events. A short-handed hand counts as the late seat it matches.',
      )
      ..writeln()
      ..writeln('| Seat | Hands | Played | Raised | Won or lost |')
      ..writeln('|---|---|---|---|---|');
    for (var i = 0; i < _seatNames.length; i++) {
      final x = all.seat(HumanProfile.seats - 1 - i);
      out.writeln(
        '| ${_seatNames[i]} | ${x.dealt} | ${_pct(x.vpip.rate)} '
        '| ${_pct(x.pfr.rate)} | ${_bb(x.netBb)} |',
      );
    }
    out.writeln();
  }

  static const _depths = [
    ('Under 15 bb', 0.0, 15.0),
    ('15 to 30 bb', 15.0, 30.0),
    ('30 to 60 bb', 30.0, 60.0),
    ('60 bb and up', 60.0, double.infinity),
  ];

  static void _writeDepths(
    StringBuffer out,
    List<EvalHand> hands,
    bool Function(EvalHandPlayer) isAmateur,
  ) {
    out
      ..writeln('## By stack depth')
      ..writeln('All events, by your stack when the hand was dealt.')
      ..writeln()
      ..writeln('| Stack | Hands | VPIP | PFR | Limped | Won or lost |')
      ..writeln('|---|---|---|---|---|---|');
    for (final (name, from, to) in _depths) {
      final band = HumanProfile.of(
        hands.where((h) {
          final me = h.players.where((p) => p.modelId == 'human').firstOrNull;
          if (me == null) return false;
          final depth = me.startingStack / h.bigBlind;
          return depth >= from && depth < to;
        }),
        isAmateur: isAmateur,
      );
      if (band.hands == 0) continue;
      out.writeln(
        '| $name | ${band.hands} | ${_pct(band.vpip)} | ${_pct(band.pfr)} '
        '| ${_of(band.limp)} | ${_bb(band.netBb)} |',
      );
    }
    out.writeln();
  }

  static void _writeBustout(StringBuffer out, List<EvalHand> event) {
    final me = _humanId(event);
    if (me == null) return;
    final bust = SessionReport.of(event, me).bustout;
    if (bust == null) return;
    out.writeln('## How it ended');
    writeHand(out, bust);
  }

  static String? _humanId(List<EvalHand> hands) => hands
      .expand((h) => h.players)
      .where((p) => p.modelId == 'human')
      .firstOrNull
      ?.id;

  /// What stands out in [you], using [pros] from the same tables as the yard
  /// stick. Worst first.
  static List<Leak> leaks(HumanProfile you, HumanProfile pros) {
    final found = <Leak>[];
    final air = you.betWithAir;
    final proAir = pros.betWithAir.rate ?? 0.15;
    if (air.chances >= 8 && air.rate! > 0.25 && air.rate! > 2 * proAir) {
      final am = you.bluffsIntoAmateurs;
      final pro = you.bluffsIntoPros;
      found.add(
        Leak(
          'Bluffing too often',
          '${_pct(air.rate)} of your bets after the flop had no pair (pros '
              '${_pct(proAir)}). Bluffing hands you won: ${am.made} of '
              '${am.chances} with an amateur in, ${pro.made} of ${pro.chances} '
              'against pros only.',
          'Give up when an amateur has called twice, and bluff one opponent, '
              'not two. Without a pair or a real draw, check.',
          am.made < am.chances
              ? Goal(
                  'No river bet with nothing while an amateur is in',
                  (p) => p.riverAirIntoAmateurs,
                  atMost: 0,
                )
              : Goal(
                  'No more than 25% of your bets with no pair',
                  (p) => p.betWithAir,
                  atMost: 0.25,
                ),
          early: air.chances < _enough,
        ),
      );
    }
    final limp = you.limp;
    if (limp.chances >= 8 && limp.rate! > 0.15) {
      found.add(
        Leak(
          'Limping',
          'You just called the blind on ${_of(limp)} of the pots you were '
              'first into.',
          'First into the pot, raise or fold.',
          Goal(
            'Limp no more than 10% of the pots you are first into',
            (p) => p.limp,
            atMost: 0.10,
          ),
          early: limp.chances < _enough,
        ),
      );
    }
    final three = you.threeBet;
    final proThree = pros.threeBet.rate ?? 0.09;
    if (three.chances >= _enough && three.rate! < proThree / 2) {
      found.add(
        Leak(
          'Rarely re-raising',
          'You 3-bet ${_of(three)}; the pros at your tables 3-bet '
              '${_pct(proThree)}.',
          'Against a late-seat open, re-raise your best hands and a few suited '
              'aces instead of calling.',
          Goal(
            'Re-raise at least 7% of the opens you face',
            (p) => p.threeBet,
            atLeast: 0.07,
          ),
          early: three.chances < 50,
        ),
      );
    }
    final reraised = you.foldToThreeBet;
    if (reraised.chances >= 5 && reraised.rate! < 0.25) {
      found.add(
        Leak(
          'Not folding to 3-bets',
          'You folded to ${_of(reraised)} of the re-raises against your opens.',
          'Let the weaker part of your opening range go, above all when you '
              'will be out of position.',
          Goal(
            'Fold at least a third of the time to a 3-bet',
            (p) => p.foldToThreeBet,
            atLeast: 0.33,
          ),
          early: reraised.chances < _enough,
        ),
      );
    }
    final vpip = you.vpip;
    final pfr = you.pfr;
    if (vpip != null && pfr != null && you.hands >= 50 && pfr < vpip * 0.45) {
      found.add(
        Leak(
          'Calling too much preflop',
          'You play ${_pct(vpip)} of hands but raise only ${_pct(pfr)}.',
          'If a hand is worth playing first in, raise it. Fold more of the '
              'hands you would only call with.',
          Goal(
            'Raise at least half of the hands you play',
            (p) => p.raisedWhenPlayed,
            atLeast: 0.5,
          ),
        ),
      );
    }
    if (vpip != null && you.hands >= 50 && vpip > 0.32) {
      found.add(
        Leak(
          'Playing too many hands',
          'You play ${_pct(vpip)} of hands at a 9-handed rate.',
          'Drop the weakest offsuit hands, especially from early seats.',
          Goal('Play no more than 28% of hands', (p) => p.played, atMost: 0.28),
        ),
      );
    }
    final folds = you.foldToBet;
    if (folds.chances >= 12 && folds.rate! > 0.6) {
      found.add(
        Leak(
          'Folding too often to bets',
          'You folded to ${_of(folds)} of the bets you faced.',
          'Continue with top pair and good draws against small bets.',
          Goal(
            'Fold to no more than 55% of bets',
            (p) => p.foldToBet,
            atMost: 0.55,
          ),
          early: folds.chances < _enough,
        ),
      );
    } else if (folds.chances >= 12 && folds.rate! < 0.35) {
      found.add(
        Leak(
          'Paying off too often',
          'You folded to only ${_of(folds)} of the bets you faced.',
          'Against a big bet on the river, call with two pair or better.',
          Goal(
            'Fold to at least 40% of bets',
            (p) => p.foldToBet,
            atLeast: 0.4,
          ),
          early: folds.chances < _enough,
        ),
      );
    }
    final shown = you.sawShowdown;
    final won = you.wonAtShowdown;
    if (shown.chances >= _enough &&
        won.chances >= 8 &&
        shown.rate! > 0.42 &&
        won.rate! < 0.48) {
      found.add(
        Leak(
          'Taking weak hands to showdown',
          'You reached showdown ${_of(shown)} of the time and won ${_of(won)}.',
          'Let one-pair hands go when the betting gets big.',
          Goal(
            'Win at least half your showdowns',
            (p) => p.wonAtShowdown,
            atLeast: 0.5,
          ),
        ),
      );
    }
    return found;
  }

  /// The hands that lost the most chips. The coach's estimates are printed
  /// with them but don't rank them: they can score a good raise as a mistake,
  /// which would put a big winning hand at the top of the list.
  static void writeCostliestHands(StringBuffer out, List<EvalHand> event) {
    double lost(EvalHand h) {
      final me = h.players.firstWhere((p) => p.modelId == 'human');
      return -me.net / h.bigBlind;
    }

    final costly = event.where((h) => lost(h) >= 10).toList()
      ..sort((a, b) => lost(b).compareTo(lost(a)));
    if (costly.isEmpty) return;
    out
      ..writeln('## Your costliest hands')
      ..writeln(
        'The most chips you lost. Coach lines are rough estimates, not verdicts.',
      );
    for (final h in costly.take(5)) {
      writeHand(out, h);
    }
  }

  /// One hand, street by street, with the cards of whoever stayed in.
  static void writeHand(StringBuffer out, EvalHand h) {
    final me = h.players.firstWhere((p) => p.modelId == 'human');
    final names = {for (final p in h.players) p.id: p.name};
    String bb(num chips) {
      final v = chips / h.bigBlind;
      return '${v == v.roundToDouble() ? v.round() : v.toStringAsFixed(1)} bb';
    }

    out
      ..writeln(
        '### ${me.holeCards.join(' ')} from ${me.position}: '
        '${_bb(me.net / h.bigBlind)}',
      )
      ..writeln('You started with ${bb(me.startingStack)}.');
    for (final round in BettingRound.values) {
      final acts = [
        for (final a in h.actions)
          // Preflop folds say nothing and there are a lot of them.
          if (a.street == round &&
              !(round == BettingRound.preflop &&
                  a.type == ActionType.fold &&
                  a.playerId != me.id))
            '${a.playerId == me.id ? 'you' : names[a.playerId]} '
                '${switch (a.type) {
                  ActionType.fold => 'fold',
                  ActionType.check => 'check',
                  ActionType.call => 'call',
                  ActionType.bet => 'bet ${bb(a.amount)}',
                  ActionType.raise => 'raise to ${bb(a.amount)}',
                  ActionType.allIn => 'all in',
                }}',
      ];
      if (acts.isEmpty) continue;
      final shown = switch (round) {
        BettingRound.preflop => 0,
        BettingRound.flop => 3,
        BettingRound.turn => 4,
        _ => 5,
      };
      final board = shown == 0 ? '' : ' (${h.board.take(shown).join(' ')})';
      final name = '${round.name[0].toUpperCase()}${round.name.substring(1)}';
      out.writeln('- **$name**$board: ${acts.join(', ')}');
    }
    for (final p in h.players) {
      if (p.id == me.id || p.folded) continue;
      out.writeln('- ${p.name} had ${p.holeCards.join(' ')}');
    }
    for (final d in h.decisions) {
      if (d.playerId != me.id || d.evLost < 0.5) continue;
      out.writeln(
        '- Coach, ${d.street}: you chose ${d.chosenLabel}; better was '
        '${d.bestLabel} (${d.evLost.toStringAsFixed(1)} bb).',
      );
    }
    out.writeln();
  }

  static String _pct(double? v) => v == null ? '-' : '${(v * 100).round()}%';

  static String _of(Tally t) =>
      t.rate == null ? '-' : '${_pct(t.rate)} (${t.made}/${t.chances})';

  /// A rate without its counts, which mean little pooled over many seats.
  static String _bare(String v) => v.split(' ').first;

  static String _bb(double v) => '${v >= 0 ? '+' : ''}${v.round()} bb';
}
