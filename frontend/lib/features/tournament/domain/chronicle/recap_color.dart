import 'package:monte/core/util/format.dart';
import 'package:monte/features/tournament/domain/chronicle/chronicle_grammar.dart';
import 'package:monte/features/tournament/domain/chronicle/hand_digest.dart';
import 'package:monte/features/tournament/domain/chronicle/player_meta.dart';
import 'package:monte/features/tournament/domain/tournament_snapshot.dart'
    show StandingKind;

/// What the controller knows about the field *right now* that no hand digest
/// carries: who is steaming, who has gone quiet, where the human sits, and what
/// the pay ladder looks like. Plain data, so the recap stays testable.
class RecapPulse {
  const RecapPulse({
    this.tilt = const {},
    this.idleHands = const {},
    this.humanTable = const [],
    this.payouts = const [],
  });

  /// Seats that are tilted, with how hard (0–1).
  final Map<String, double> tilt;

  /// Hands since each seat last voluntarily put chips in.
  final Map<String, int> idleHands;

  /// Seat ids at the human's table, the human included.
  final List<String> humanTable;

  /// Prize by finishing place, first place first.
  final List<int> payouts;
}

/// The extra sections of a level recap.
class RecapColorLines {
  const RecapColorLines({
    this.highlights = const [],
    this.rivalries = const [],
    this.temperature = const [],
    this.yourTable,
    this.ladderLine,
  });
  final List<String> highlights;
  final List<String> rivalries;
  final List<String> temperature;
  final String? yourTable;
  final String? ladderLine;
}

class _MoveEvent {
  _MoveEvent(this.firing, this.pot, this.won);
  final MoveFiring firing;
  String get playerId => firing.playerId;
  final int pot;
  final bool won;
}

class _Rivalry {
  _Rivalry(this.a, this.b);
  final String a; // sorts first
  final String b;
  int count = 0;
  int aNet = 0; // chips a is up against b this level
}

/// Per-level bookkeeping for the recap's colour sections: signature moves,
/// bluffs and hero plays, rivalries. Fed every [HandDigest]; read once at
/// the level's end; reset at the next level's start.
class LevelColor {
  final List<_MoveEvent> _moves = [];
  final Map<FeatKind, HandFeat> _feats = {};
  final Map<String, _Rivalry> _rivals = {};

  /// Pots each player took without a showdown, and bubble-predator firings —
  /// the raw material for "bullying the table around the bubble".
  final Map<String, int> _steals = {};
  final Map<String, int> _predator = {};

  /// Showdown chips a pro took off amateurs (count, chips), per pro.
  final Map<String, ({int count, int chips})> _proFeast = {};

  /// The biggest single pot an amateur took off a pro this level.
  ({String winner, String loser, int chips})? _upset;
  Set<String> _lastTable = {};

  void reset() {
    _moves.clear();
    _feats.clear();
    _rivals.clear();
    _steals.clear();
    _predator.clear();
    _proFeast.clear();
    _upset = null;
  }

  /// [bar] is the "big pot" bar for the current stacks.
  void record(HandDigest d, {required int bar}) {
    if (d.showdown.isEmpty && d.winners.length == 1 && d.pot > 0) {
      _steals.update(d.winners.single, (n) => n + 1, ifAbsent: () => 1);
    }
    for (final m in d.moves) {
      if (m.triggerId == 'Bubble_Predator') {
        _predator.update(m.playerId, (n) => n + 1, ifAbsent: () => 1);
      }
      _moves.add(_MoveEvent(m, d.pot, d.winners.contains(m.playerId)));
    }
    for (final f in d.feats) {
      final need = f.kind == FeatKind.heroFold ? bar ~/ 2 : bar;
      if (f.pot < need) continue;
      final cur = _feats[f.kind];
      if (cur == null || f.pot > cur.pot) _feats[f.kind] = f;
    }
    _recordRivalry(d);
  }

  void _recordRivalry(HandDigest d) {
    final winners = d.winners.toSet();
    final won = d.showdown.where((s) => winners.contains(s.id)).toList();
    final lost = d.showdown.where((s) => !winners.contains(s.id)).toList();
    if (won.isEmpty || lost.isEmpty) return;
    for (final w in won) {
      for (final l in lost) {
        final chips = (-l.net) ~/ won.length;
        if (chips <= 0) continue;
        if (w.kind == StandingKind.pro && l.kind == StandingKind.amateur) {
          final cur = _proFeast[w.id] ?? (count: 0, chips: 0);
          _proFeast[w.id] = (count: cur.count + 1, chips: cur.chips + chips);
        } else if (w.kind == StandingKind.amateur &&
            l.kind == StandingKind.pro &&
            (_upset == null || chips > _upset!.chips)) {
          _upset = (winner: w.id, loser: l.id, chips: chips);
        }
        final aFirst = w.id.compareTo(l.id) < 0;
        final key = aFirst ? '${w.id}|${l.id}' : '${l.id}|${w.id}';
        final r = _rivals.putIfAbsent(
          key,
          () => _Rivalry(aFirst ? w.id : l.id, aFirst ? l.id : w.id),
        );
        r.count++;
        r.aNet += aFirst ? chips : -chips;
      }
    }
  }

  RecapColorLines build({
    required Map<String, PlayerMeta> meta,
    required int bigBlind,
    required int salt,
    required String humanId,
    required Map<String, int> currentChips,
    required Map<String, int> rankOf,
    required int playersLeft,
    required int paidPlaces,
    required bool inMoney,
    required int averageStack,
    required RecapPulse pulse,
  }) {
    String amt(int c) => ChronicleGrammar.amt(c, bigBlind);
    String who(String id, {bool capital = false}) {
      final m = meta[id];
      return m == null ? id : ChronicleGrammar.who(m, capital: capital);
    }

    return RecapColorLines(
      highlights: [
        ..._bubbleBully(
          meta,
          who,
          currentChips,
          averageStack,
          playersLeft,
          paidPlaces,
          inMoney,
          salt,
        ),
        ..._proVsAmateur(meta, who, amt, currentChips, averageStack, salt),
        ..._moveLines(meta, amt, salt),
        ..._featLines(who, amt),
      ],
      rivalries: _rivalryLines(meta, who, amt),
      temperature: _temperatureLines(meta, currentChips, pulse, who),
      yourTable: _yourTable(meta, humanId, currentChips, rankOf, pulse, amt),
      ladderLine: _ladder(playersLeft, paidPlaces, inMoney, pulse.payouts),
    );
  }

  // ---- pros against amateurs ----

  List<String> _proVsAmateur(
    Map<String, PlayerMeta> meta,
    String Function(String, {bool capital}) who,
    String Function(int) amt,
    Map<String, int> currentChips,
    int avgStack,
    int salt,
  ) {
    final out = <String>[];
    final feasters = [
      for (final e in _proFeast.entries)
        if (e.value.count >= 2 &&
            e.value.chips >= avgStack * 0.75 &&
            (meta[e.key]?.isPersonality ?? false))
          e,
    ]..sort((a, b) => b.value.chips.compareTo(a.value.chips));
    if (feasters.isNotEmpty) {
      final e = feasters.first;
      final pool = [
        '${who(e.key, capital: true)} is feasting on the amateurs — '
            '${e.value.count} showdowns won, ${amt(e.value.chips)} taken off them.',
        'The amateurs can\'t stay out of ${who(e.key)}\'s way: '
            '${e.value.count} pots lost to a pro, ${amt(e.value.chips)} in all.',
      ];
      out.add(pool[(salt + e.value.count) % pool.length]);
    }
    final u = _upset;
    if (u != null &&
        u.chips >= avgStack * 0.5 &&
        (meta[u.winner]?.isPersonality ?? false)) {
      final pool = [
        'Upset of the level: ${who(u.winner)} stuck it to ${who(u.loser)}, '
            'taking ${amt(u.chips)} off a pro.',
        '${who(u.winner, capital: true)} took ${amt(u.chips)} off '
            '${who(u.loser)} — an amateur getting the better of a pro.',
      ];
      out.add(pool[(salt + u.chips) % pool.length]);
    }
    return out;
  }

  // ---- bubble bullying ----

  /// A big stack running over the table while the money is in sight: many pots
  /// taken without a fight (or the bubble-predator move firing), with a stack
  /// that makes every call a threat to the caller's cash.
  List<String> _bubbleBully(
    Map<String, PlayerMeta> meta,
    String Function(String, {bool capital}) who,
    Map<String, int> currentChips,
    int avgStack,
    int left,
    int paid,
    bool inMoney,
    int salt,
  ) {
    if (paid <= 0 || avgStack <= 0) return const [];
    final window = (paid * 0.25).clamp(12.0, 400.0);
    final near = inMoney ? left >= paid - 3 : left - paid <= window;
    if (!near) return const [];
    final bullies = [
      for (final e in _steals.entries)
        if (currentChips.containsKey(e.key) &&
            (meta[e.key]?.isPersonality ?? false) &&
            currentChips[e.key]! >= avgStack * 1.5 &&
            (e.value >= 5 || (e.value >= 3 && (_predator[e.key] ?? 0) > 0)))
          e,
    ]..sort((a, b) => b.value.compareTo(a.value));
    if (bullies.isEmpty) return const [];
    final e = bullies.first;
    final m = meta[e.key]!;
    final name = who(e.key, capital: true);
    final pool = [
      '$name ${ChronicleGrammar.isVerb(m)} bullying the table with the money '
          'this close — ${e.value} pots taken without a fight.',
      'With the bubble in sight, $name ${ChronicleGrammar.isVerb(m)} running '
          'over everyone: ${e.value} pots won without a showdown, and nobody '
          'can afford to call.',
      'Nobody wants to tangle with $name right now — ${e.value} uncontested '
          'pots this level, and the bubble makes every call a gamble.',
    ];
    return [pool[(salt + e.value) % pool.length]];
  }

  // ---- signature moves ----

  static String _moveName(String id) => id.replaceAll('_', ' ').toLowerCase();

  List<String> _moveLines(
    Map<String, PlayerMeta> meta,
    String Function(int) amt,
    int salt,
  ) {
    if (_moves.isEmpty) return const [];
    // One entry per player: their best-paying moment, wins ahead of misses.
    final best = <String, _MoveEvent>{};
    for (final e in _moves) {
      final m = meta[e.playerId];
      if (m == null || !m.isPersonality || e.pot <= 0) continue;
      final cur = best[e.playerId];
      if (cur == null ||
          (e.won && !cur.won) ||
          // Ties go to the later firing: the same hand's last street.
          (e.won == cur.won && e.pot >= cur.pot)) {
        best[e.playerId] = e;
      }
    }
    final ordered = best.values.toList()
      ..sort((a, b) {
        if (a.won != b.won) return a.won ? -1 : 1;
        return b.pot.compareTo(a.pot);
      });
    final out = <String>[];
    for (final e in ordered.take(2)) {
      final m = meta[e.playerId]!;
      final poss = m.isHuman ? 'Your' : '${m.name}\'s';
      final move = _moveName(e.firing.triggerId);
      final i = salt + out.length;
      final pool = e.firing.folded
          ? ['$poss $move kicked in with a fold in a ${amt(e.pot)} pot.']
          : e.won
          ? [
              '$poss $move paid off — ${amt(e.pot)} pot.',
              '$poss $move came off exactly as drawn up, worth ${amt(e.pot)}.',
              'The $move was on, and it worked: $poss ${amt(e.pot)} pot.',
            ]
          : [
              '$poss $move ran into a wall in a ${amt(e.pot)} pot.',
              '$poss $move didn\'t work this time — a ${amt(e.pot)} pot got away.',
            ];
      out.add(_withContext(pool[i % pool.length], e.firing.context));
    }
    return out;
  }

  // ---- bluffs and hero plays ----

  static String _withContext(String line, String? context) =>
      context == null ? line : '$line $context';

  /// "king-high" reads as "king high"; the unspecific fallback stays generic.
  static String _highCard(String label) => label.endsWith('-high')
      ? label.replaceFirst('-high', ' high')
      : 'a high card';

  List<String> _featLines(
    String Function(String, {bool capital}) who,
    String Function(int) amt,
  ) {
    final out = <String>[];
    final bluff = _feats[FeatKind.bluff];
    if (bluff != null) {
      out.add(
        _withContext(
          'Bluff of the level: ${who(bluff.playerId)} won ${amt(bluff.pot)} '
          'holding nothing but ${_highCard(bluff.handLabel)} on the '
          '${bluff.street}.',
          bluff.context,
        ),
      );
    }
    final fold = _feats[FeatKind.heroFold];
    if (fold != null) {
      out.add(
        _withContext(
          'Big laydown: ${who(fold.playerId)} folded '
          '${fold.handLabel.toLowerCase()} on the ${fold.street} in a '
          '${amt(fold.pot)} pot.',
          fold.context,
        ),
      );
    }
    final call = _feats[FeatKind.heroCall];
    if (call != null && call.otherId != null) {
      final holding = call.handLabel == 'Pair' ? 'a pair' : 'a high card';
      out.add(
        _withContext(
          'Hero call: ${who(call.playerId)} called down with $holding and '
          'caught ${who(call.otherId!)}\'s bluff for ${amt(call.pot)}.',
          call.context,
        ),
      );
    }
    return out;
  }

  // ---- rivalries ----

  List<String> _rivalryLines(
    Map<String, PlayerMeta> meta,
    String Function(String, {bool capital}) who,
    String Function(int) amt,
  ) {
    final rivals =
        [
          for (final r in _rivals.values)
            if (r.count >= 2 &&
                (meta[r.a]?.isPersonality ?? false) &&
                (meta[r.b]?.isPersonality ?? false))
              r,
        ]..sort((x, y) {
          final byCount = y.count.compareTo(x.count);
          return byCount != 0 ? byCount : y.aNet.abs().compareTo(x.aNet.abs());
        });
    final out = <String>[];
    for (final r in rivals.take(2)) {
      final times = r.count == 2 ? 'twice' : '${r.count} times';
      final String tail;
      if (r.aNet == 0) {
        tail = 'dead even.';
      } else {
        final leader = r.aNet > 0 ? r.a : r.b;
        final m = meta[leader]!;
        tail =
            '${who(leader)} ${ChronicleGrammar.isVerb(m)} up ${amt(r.aNet.abs())}.';
      }
      out.add(
        '${who(r.a, capital: true)} and ${who(r.b)} have gone to showdown '
        '$times this level — $tail',
      );
    }
    return out;
  }

  // ---- temperature: tilt, quiet players, streaks ----

  static const _idleBar = 25;

  List<String> _temperatureLines(
    Map<String, PlayerMeta> meta,
    Map<String, int> currentChips,
    RecapPulse pulse,
    String Function(String, {bool capital}) who,
  ) {
    final out = <String>[];

    final tilted = [
      for (final e in pulse.tilt.entries)
        if (currentChips.containsKey(e.key) &&
            (meta[e.key]?.isPersonality ?? false) &&
            !(meta[e.key]?.isHuman ?? false))
          e,
    ]..sort((a, b) => b.value.compareTo(a.value));
    for (final e in tilted.take(2)) {
      out.add(
        e.value >= 0.8
            ? '${who(e.key, capital: true)} has completely lost the plot — '
                  'the table can see it.'
            : '${who(e.key, capital: true)} is visibly steaming after a run '
                  'of bad pots.',
      );
    }

    final quiet = [
      for (final e in pulse.idleHands.entries)
        if (e.value >= _idleBar &&
            currentChips.containsKey(e.key) &&
            (meta[e.key]?.isPersonality ?? false))
          e,
    ]..sort((a, b) => b.value.compareTo(a.value));
    for (final e in quiet.take(2)) {
      final m = meta[e.key]!;
      out.add(
        '${who(e.key, capital: true)} ${m.isHuman ? 'haven\'t' : 'hasn\'t'} '
        'played a hand in ${e.value} hands — waiting for a monster.',
      );
    }

    final streaky = [
      for (final m in meta.entries)
        if (m.value.isPersonality &&
            currentChips.containsKey(m.key) &&
            m.value.bestWinStreakL >= 4)
          m,
    ]..sort((a, b) => b.value.bestWinStreakL.compareTo(a.value.bestWinStreakL));
    for (final e in streaky.take(2)) {
      out.add(
        '${who(e.key, capital: true)} won ${e.value.bestWinStreakL} pots in '
        'a row.',
      );
    }
    return out;
  }

  // ---- your table ----

  String? _yourTable(
    Map<String, PlayerMeta> meta,
    String humanId,
    Map<String, int> currentChips,
    Map<String, int> rankOf,
    RecapPulse pulse,
    String Function(int) amt,
  ) {
    final others = [
      for (final id in pulse.humanTable)
        if (id != humanId && currentChips.containsKey(id)) id,
    ];
    final now = others.toSet();
    final moved = _lastTable.isNotEmpty && !_sameSet(_lastTable, now);
    _lastTable = now;
    if (others.isEmpty) return null;

    others.sort((a, b) => currentChips[b]!.compareTo(currentChips[a]!));
    final named = [
      for (final id in others)
        if (meta[id]?.isPersonality ?? false) id,
    ].take(4).toList();
    final unnamed = others.length - named.length;
    final parts = [
      for (final id in named)
        '${meta[id]!.name} (${ordinal(rankOf[id] ?? 0)}, '
            '${amt(currentChips[id]!)})',
    ];
    final cast = switch ((parts.isEmpty, unnamed)) {
      (true, _) => '$unnamed players you don\'t know yet',
      (false, 0) => ChronicleGrammar.nameList(parts),
      (false, _) => '${ChronicleGrammar.nameList(parts)} and $unnamed more',
    };
    return moved
        ? 'You\'ve been moved to a new table: $cast.'
        : 'At your table: $cast.';
  }

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  // ---- the pay ladder ----

  String? _ladder(int left, int paid, bool inMoney, List<int> payouts) {
    if (payouts.isEmpty || paid <= 0 || left <= 1) return null;
    String money(int n) => '\$${formatChips(n)}';
    if (!inMoney) {
      final away = left - paid;
      if (away > 30 || paid > payouts.length) return null;
      return '$away from the money — min-cash is ${money(payouts[paid - 1])} '
          'and first place pays ${money(payouts.first)}.';
    }
    if (left > payouts.length) return null;
    final bustNow = payouts[left - 1];
    var k = 1;
    while (left - 1 - k >= 0 && payouts[left - 1 - k] <= bustNow) {
      k++;
    }
    final tail = left - 1 - k >= 0
        ? 'outlast $k more and it jumps to ${money(payouts[left - 1 - k])}.'
        : 'first place pays ${money(payouts.first)}.';
    return '$left left: bust now and it\'s ${money(bustNow)}; $tail';
  }
}
