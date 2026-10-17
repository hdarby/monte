part of 'hand_narrator.dart';

/// Effective-stack regime, judged off the hand-start stack (see
/// `_HandContext.depthOf`) — a preflop concept that stays fixed through the
/// hand rather than tracking whatever is left after this street's betting.
enum _StackDepth { short, mid, deep }

/// Deterministic phrase variation.
///
/// Bart should not narrate every hand with the same sentence, but the
/// commentary also has to be reproducible — the same hand must always read the
/// same way, which `recap_end_to_end_test` pins. So the variation cannot come
/// from a random number generator. It comes from a stable hash of the hand
/// itself: different hands pick different phrasings, any single hand always
/// picks the same one.
class _Voice {
  _Voice(this._seed);

  /// Seeds from the hand's *content*, hashed by hand.
  ///
  /// Deliberately not `Object.hashAll`: Dart's `String.hashCode` is stable
  /// within a process but not guaranteed between runs, so that seed produced a
  /// hand that narrated one way today and another way tomorrow. An in-process
  /// determinism test cannot see that. This FNV-1a walk over the characters is
  /// stable everywhere, which is what "the same hand always reads the same way"
  /// actually requires.
  factory _Voice.of(HandReplay r) {
    final buf = StringBuffer()
      ..write(r.board.join())
      ..write(r.pot)
      ..write(r.bigBlind);
    for (final s in r.seats) {
      buf
        ..write(s.playerId)
        ..write(s.cards.join());
    }
    var hash = 0x811C9DC5;
    for (final unit in buf.toString().codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0x7FFFFFFF;
    }
    return _Voice(hash);
  }

  final int _seed;

  /// One of [options]. [salt] separates different lines within the same hand so
  /// they don't all land on the same index and read as a matched set.
  String pick(List<String> options, [int salt = 0]) {
    if (options.isEmpty) return '';
    final mixed = (_seed ^ (salt * 0x9E3779B1)) & 0x7FFFFFFF;
    return options[mixed % options.length];
  }
}

/// Derived facts about one replay, computed on demand and shared by every
/// commentary pass. Keeps the narrator itself readable.
class _HandContext {
  _HandContext(this.replay) : voice = _Voice.of(replay);

  final HandReplay replay;

  /// Deterministic phrasing variation for this hand.
  final _Voice voice;

  List<ReplaySeat> get flopSeats => replay.seats;

  /// The display name for a seat id, or null if they are not in the roster
  /// (folded preflop, so the replay never listed them).
  String? nameOf(String playerId) => replay.seats
      .where((s) => s.playerId == playerId)
      .map((s) => s.name)
      .firstOrNull;

  int bbOf(int chips) =>
      replay.bigBlind <= 0 ? chips : (chips / replay.bigBlind).round();

  String bb(int chips) {
    if (replay.bigBlind <= 0) return formatChips(chips);
    final v = chips / replay.bigBlind;
    return v >= 10
        ? '${v.round()}bb'
        : '${v.toStringAsFixed(1).replaceAll('.0', '')}bb';
  }

  ReplaySeat? seatFor(String playerId) => replay.seatOf(playerId);

  /// Every signature-move id that fired for [playerId] at any point in this
  /// hand, in the order they fired — the fact `_moveTag`/`entryVerdict` ground
  /// a personality callout in, instead of a blind archetype-label splice.
  List<String> movesFiredBy(String playerId) => [
        for (final s in replay.streets)
          for (final t in s.triggers)
            if (t.playerId == playerId) t.triggerId,
      ];

  ReplaySeat? seatByName(String name) =>
      replay.seats.where((s) => s.name == name).firstOrNull;

  /// The winner's exact equity at the moment the money went in, or null when
  /// nobody was ever all-in pre-showdown (`equityWhenAllIn` is null) or the
  /// winner wasn't one of the all-in contenders (a side-pot winner who wasn't
  /// actually at risk in the all-in itself).
  double? get winnerEquityWhenAllIn {
    final eq = replay.equityWhenAllIn;
    if (eq == null) return null;
    final winner = seatByName(replay.winnerName);
    if (winner == null) return null;
    return eq[winner.playerId];
  }

  String holding(ReplaySeat seat) => seat.cards.map(_pretty).join('');

  List<Card> cardsOf(ReplaySeat seat) =>
      [for (final c in seat.cards) Card.fromCode(c)];

  List<Card> boardCards(ReplayStreet street) =>
      [for (final c in street.boardAfter) Card.fromCode(c)];

  HandRank? rankOn(ReplaySeat seat, ReplayStreet street) {
    final board = boardCards(street);
    if (board.length < 3) return null;
    return HandEvaluator.evaluate([...cardsOf(seat), ...board]).rank;
  }

  HandValue? valueOn(ReplaySeat seat, ReplayStreet street) {
    final board = boardCards(street);
    if (board.length < 3) return null;
    return HandEvaluator.evaluate([...cardsOf(seat), ...board]);
  }

  String made(ReplaySeat seat, ReplayStreet street) {
    final rank = rankOn(seat, street);
    return rank == null
        ? holding(seat)
        : _phraseFor(rank, cardsOf(seat), boardCards(street));
  }

  String finalHand(ReplaySeat seat) {
    final rank = seat.finalRank;
    return rank == null
        ? holding(seat)
        : _phraseFor(rank, cardsOf(seat), boardCards(replay.streets.last));
  }

  /// The players still live on a street, in position order.
  List<ReplaySeat> liveOn(ReplayStreet street) => [
    for (final s in replay.seats)
      if (s.foldedOn == null ||
          s.foldedOn!.index >= street.round.index)
        s,
  ];

  /// The player with the best hand at this point in the hand.
  ReplaySeat? leaderOn(ReplayStreet street) {
    final live = liveOn(street);
    if (live.isEmpty) return null;
    ReplaySeat? best;
    HandValue? bestValue;
    for (final s in live) {
      final v = valueOn(s, street);
      if (v == null) continue;
      if (bestValue == null || v > bestValue) {
        bestValue = v;
        best = s;
      }
    }
    return best;
  }

  /// Who was ahead on the street *before* this one, so a runout can say whether
  /// the card that just landed changed the answer. Null on the flop, where
  /// there is no previous board to compare against.
  ReplaySeat? previousLeader(ReplayStreet street) {
    final i = replay.streets.indexOf(street);
    if (i <= 0) return null;
    final prev = replay.streets[i - 1];
    if (prev.boardAfter.length < 3) return null; // preflop: no board yet
    return leaderOn(prev);
  }

  /// Whether this seat currently holds the best hand among the live players.
  ///
  /// The commentary can see every hole card, so this is exact — and it is a far
  /// better basis for calling a bet "value" or "a bluff" than a hand-rank
  /// threshold, which mislabelled top pair as air.
  bool hasBestHand(ReplaySeat seat, ReplayStreet street) {
    final leader = leaderOn(street);
    return leader != null && leader.playerId == seat.playerId;
  }

  /// Whether [seat] has clearly been overtaken on [street] — the new leader
  /// is a whole hand-rank *category* better (e.g. two pair over one pair),
  /// not just a better kicker within the same category. The commentary can
  /// see the exact `HandValue` either way, but a kicker-level "actually
  /// they're behind" isn't the obvious read a real analyst would flag —
  /// only a genuine category jump is.
  bool obviouslyOvertaken(ReplaySeat seat, ReplayStreet street) {
    final leader = leaderOn(street);
    if (leader == null || leader.playerId == seat.playerId) return false;
    final mine = rankOn(seat, street);
    final theirs = rankOn(leader, street);
    return mine != null && theirs != null && theirs.index > mine.index;
  }

  /// The first post-flop street [seat] actually held the best hand, or null
  /// if they led from the flop onward. Used to tell "got it in ahead and
  /// stayed ahead" apart from "was behind and caught up" — summarizing the
  /// latter as wire-to-wire was the exact complaint: a real hand can lead on
  /// the flop, get outdrawn on the turn, and retake the lead on the river,
  /// and the money going in ahead on the river says nothing about the flop
  /// or turn. Preflop is never checked — there is no board yet to rank hands
  /// by, so "ahead preflop" isn't a comparable claim to "ahead on the flop".
  ReplayStreet? tookLeadOn(ReplaySeat seat) {
    ReplayStreet? firstBoardStreet;
    for (final s in replay.streets) {
      if (s.boardAfter.length < 3) continue; // preflop: no board to compare
      firstBoardStreet ??= s;
      if (hasBestHand(seat, s)) {
        return identical(s, firstBoardStreet) ? null : s;
      }
    }
    return null;
  }

  /// Effective-stack depth for [seat] at the *start* of the hand — depth is a
  /// preflop concept and stays constant through the hand (see
  /// `StackContext`), which is exactly why it belongs on the hand-start
  /// stack rather than whatever is left after this street's betting.
  _StackDepth depthOf(ReplaySeat seat) {
    final bb = seat.stackBb(replay.bigBlind);
    if (bb <= 25) return _StackDepth.short;
    if (bb <= 60) return _StackDepth.mid;
    return _StackDepth.deep;
  }

  /// Whether [seat]'s only preflop action(s) were calls — they flatted
  /// rather than opened or 3-bet. A cold call is judged by a completely
  /// different standard than a raise (see [wasLooseEntry]), so this has to
  /// be checked before applying an opening-frequency bar to it at all.
  bool wasColdCall(ReplaySeat seat) {
    final acts = allActions.where(
      (a) => a.playerId == seat.playerId && a.street == BettingRound.preflop,
    );
    return acts.isNotEmpty && acts.every((a) => a.type == ActionType.call);
  }

  /// Whether this seat's entry was looser than its position warrants.
  bool wasLooseEntry(ReplaySeat seat) {
    // The big blind gets a price to defend, so it is judged separately.
    if (seat.position == TablePosition.bigBlind) return false;
    final cards = cardsOf(seat);
    // A pocket pair that only ever called preflop, with the depth behind to
    // realise implied odds, is a set-mine — a fundamentally different
    // decision from opening the pot first in, which is all
    // `openingFrequency` measures. Judging a cold call by an opening bar is
    // exactly what flagged a deep 44 cold-call behind two other callers
    // (five saw the flop) as "no business playing": it is a standard,
    // profitable call, not a leak, and an opening-frequency threshold was
    // never the right bar for it to clear.
    if (cards[0].rank == cards[1].rank &&
        wasColdCall(seat) &&
        depthOf(seat) != _StackDepth.short) {
      return false;
    }
    // `playabilityOf`, not `preflopOf` — hand *selection* has to account for
    // suitedness/connectedness/pair value, not just raw heads-up equity
    // (see `HandStrength.playabilityOf`'s doc for the K4o-over-76s bug this
    // exact mixup caused before).
    final strength = HandStrength.playabilityOf(cards[0], cards[1]);
    return strength <
        PreflopRanges.thresholdForFraction(seat.position.openingFrequency);
  }

  List<ReplayAction> get allActions => [
    for (final s in replay.streets) ...s.actions,
  ];

  int aggressiveStreetsFor(String playerId) => replay.streets
      .where(
        (s) => s.actions.any((a) => a.playerId == playerId && a.isAggressive),
      )
      .length;

  /// The street on which the pot grew the most — where the hand was decided.
  ReplayStreet? pivotStreet() {
    ReplayStreet? best;
    var bestGrowth = 0;
    var prev = 0;
    for (final s in replay.streets) {
      final growth = s.potAfter - prev;
      if (growth > bestGrowth && s.round != BettingRound.preflop) {
        bestGrowth = growth;
        best = s;
      }
      prev = s.potAfter;
    }
    return bestGrowth >= replay.pot * 0.4 ? best : null;
  }

  /// Whether this seat put in the last bet or raise of the hand — the
  /// difference between a failed bluff and a bad call.
  bool wasLastAggressor(ReplaySeat seat) {
    ReplayAction? last;
    for (final a in allActions) {
      if (a.isAggressive) last = a;
    }
    return last != null && last.playerId == seat.playerId;
  }

  /// Whether a player folded the best hand to a bet from someone with less.
  bool wasBluffedOut(ReplaySeat seat) {
    final street = seat.foldedOn;
    if (street == null || street == BettingRound.preflop) return false;
    final rs = replay.streets.where((s) => s.round == street).firstOrNull;
    if (rs == null) return false;

    final bettor = rs.actions.where((a) => a.isAggressive).lastOrNull;
    if (bettor == null) return false;
    final bs = seatFor(bettor.playerId);
    if (bs == null) return false;

    final bettorValue = valueOn(bs, rs);
    final folderValue = valueOn(seat, rs);
    if (bettorValue == null || folderValue == null) return false;
    return folderValue > bettorValue;
  }

  /// Three of a kind is "a set" only when it's made from a pocket pair plus
  /// one matching board card — the live-poker distinction Bart's commentary
  /// is supposed to be making. The same rank made from a single hole card
  /// matching a paired board is "trips", a materially different (and weaker
  /// to play, since two of the four cards of that rank are already visible
  /// to the table) hand — collapsing both into "a set" was a real
  /// misread, not just looser phrasing.
  static String _phraseFor(HandRank rank, List<Card> hole, List<Card> board) {
    if (rank == HandRank.threeOfAKind) {
      final counts = <int, int>{};
      for (final c in [...hole, ...board]) {
        counts[c.rank.value] = (counts[c.rank.value] ?? 0) + 1;
      }
      final tripValue = counts.entries
          .firstWhere((e) => e.value == 3, orElse: () => counts.entries.first)
          .key;
      final holeMatches = hole.where((c) => c.rank.value == tripValue).length;
      return holeMatches == 2 ? 'a set' : 'trips';
    }
    return _phrase(rank);
  }

  static String _phrase(HandRank rank) => switch (rank) {
    HandRank.highCard => 'nothing but high card',
    HandRank.pair => 'one pair',
    HandRank.twoPair => 'two pair',
    HandRank.threeOfAKind => 'a set',
    HandRank.straight => 'a straight',
    HandRank.flush => 'a flush',
    HandRank.fullHouse => 'a full house',
    HandRank.fourOfAKind => 'quads',
    HandRank.straightFlush => 'a straight flush',
  };

  /// `"Ah"` -> `"A♥"`.
  static String _pretty(String code) {
    if (code.length < 2) return code;
    final rank = code.substring(0, code.length - 1);
    final suit = switch (code[code.length - 1].toLowerCase()) {
      'h' => '♥',
      'd' => '♦',
      's' => '♠',
      _ => '♣',
    };
    return '$rank$suit';
  }
}
