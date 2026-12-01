/// How a hand's legal betting is capped.
enum BettingLimit {
  /// Any wager up to the player's whole stack.
  noLimit,

  /// A bet/raise can never exceed the size of the pot (see
  /// [PokerGame.maxRaiseTo]).
  potLimit,
}

/// Which poker variant a hand is dealt as — how many hole cards each player
/// gets, how they combine with the board, and what caps a bet.
enum GameType {
  /// Texas Hold'em: 2 hole cards, any 5 of the 7 (hole + board) play, no-limit
  /// betting.
  holdem(holeCards: 2, bettingLimit: BettingLimit.noLimit, label: "Hold'em"),

  /// Pot-Limit Omaha (high only — no hi-lo split): 4 hole cards, and a hand
  /// must use *exactly* 2 of them with *exactly* 3 board cards — unlike
  /// Hold'em, a made hand that ignores the hole-card count is illegal (see
  /// `HandEvaluator.evaluateOmaha`). Betting is capped at the pot.
  omahaHi(holeCards: 4, bettingLimit: BettingLimit.potLimit, label: 'PLO');

  const GameType({
    required this.holeCards,
    required this.bettingLimit,
    required this.label,
  });

  /// How many hole cards a hand of this type deals each player.
  final int holeCards;
  final BettingLimit bettingLimit;

  /// Short display name ("Hold'em", "PLO").
  final String label;
}

/// What the player actually picks when starting a game/tournament: a single
/// variant played every hand, or an alternating mix. Distinct from
/// [GameType] — [GameFormat.mixed] doesn't correspond to any one hand's deal,
/// it's resolved hand by hand via `GameFormatSchedule`.
enum GameFormat {
  holdem(label: "Hold'em"),
  omahaHi(label: 'PLO'),

  /// One full orbit of Hold'em, then one full orbit of Omaha, repeating. An
  /// "orbit" is as many hands as there are players currently active — the
  /// button travels all the way around the table once per segment.
  mixed(label: "Mixed (Hold'em / PLO)");

  const GameFormat({required this.label});
  final String label;
}

