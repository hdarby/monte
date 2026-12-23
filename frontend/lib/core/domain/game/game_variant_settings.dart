/// House-rule variants for the cash table, layered on top of standard NLHE.
///
/// All four were picked deliberately because none of them need a different
/// hand *evaluator* — they're structural (forced bets, action order, which
/// street betting starts on) or side bookkeeping (a bounty, a side wager),
/// never a different way of ranking five cards. `HandEvaluator`/`HandRank`
/// are untouched by any of this.
library;

/// What causes a bomb pot to get dealt.
enum BombPotTrigger {
  /// Exactly every [BombPotSettings.everyNHands] hands.
  everyNHands('Every N hands'),

  /// A random, independent chance on every hand.
  randomChance('Random chance per hand'),

  /// Never automatic — only ever dealt when the player presses the "Deal
  /// bomb pot" button at the table.
  manualOnly('Manual only (button at the table)');

  const BombPotTrigger(this.label);
  final String label;
}

/// A hand where every player antes a fixed amount and the betting starts on
/// the flop — no preflop round at all. See `PokerGame.startBombPotHand`.
class BombPotSettings {
  const BombPotSettings({
    this.enabled = false,
    this.trigger = BombPotTrigger.everyNHands,
    this.everyNHands = 10,
    this.chancePerHand = 0.08,
    this.anteMultiplier = 10,
    this.doubleBoard = false,
  });

  final bool enabled;
  final BombPotTrigger trigger;

  /// Deal a bomb pot every this many hands (only read when [trigger] is
  /// [BombPotTrigger.everyNHands]).
  final int everyNHands;

  /// Independent probability [0, 1] of the *next* hand being a bomb pot
  /// (only read when [trigger] is [BombPotTrigger.randomChance]).
  final double chancePerHand;

  /// Each player's forced contribution, as a multiple of the big blind —
  /// e.g. `10` at a 1/2 cash table means everyone antes 20 to see the flop.
  final int anteMultiplier;

  /// Deal (and pay out) two complete boards instead of one, for a bigger
  /// swing — the common "double-board bomb pot" variant.
  final bool doubleBoard;

  BombPotSettings copyWith({
    bool? enabled,
    BombPotTrigger? trigger,
    int? everyNHands,
    double? chancePerHand,
    int? anteMultiplier,
    bool? doubleBoard,
  }) => BombPotSettings(
    enabled: enabled ?? this.enabled,
    trigger: trigger ?? this.trigger,
    everyNHands: everyNHands ?? this.everyNHands,
    chancePerHand: chancePerHand ?? this.chancePerHand,
    anteMultiplier: anteMultiplier ?? this.anteMultiplier,
    doubleBoard: doubleBoard ?? this.doubleBoard,
  );

  String encode() =>
      '$enabled:${trigger.name}:$everyNHands:$chancePerHand:$anteMultiplier:$doubleBoard';

  static BombPotSettings decode(String s) {
    final parts = s.split(':');
    if (parts.length != 6) return const BombPotSettings();
    return BombPotSettings(
      enabled: parts[0] == 'true',
      trigger: BombPotTrigger.values.firstWhere(
        (t) => t.name == parts[1],
        orElse: () => BombPotTrigger.everyNHands,
      ),
      everyNHands: int.tryParse(parts[2]) ?? 10,
      chancePerHand: double.tryParse(parts[3]) ?? 0.08,
      anteMultiplier: int.tryParse(parts[4]) ?? 10,
      doubleBoard: parts[5] == 'true',
    );
  }
}

/// An extra forced bet posted by the seat left of the big blind before the
/// deal, which buys that seat last action preflop (instead of the big
/// blind). See `PokerGame.startHand`'s `straddle` parameter.
class StraddleSettings {
  const StraddleSettings({this.enabled = false, this.amountMultiplier = 2});

  final bool enabled;

  /// The straddle size, as a multiple of the big blind (2x is standard).
  final int amountMultiplier;

  StraddleSettings copyWith({bool? enabled, int? amountMultiplier}) =>
      StraddleSettings(
        enabled: enabled ?? this.enabled,
        amountMultiplier: amountMultiplier ?? this.amountMultiplier,
      );

  String encode() => '$enabled:$amountMultiplier';

  static StraddleSettings decode(String s) {
    final parts = s.split(':');
    if (parts.length != 2) return const StraddleSettings();
    return StraddleSettings(
      enabled: parts[0] == 'true',
      amountMultiplier: int.tryParse(parts[1]) ?? 2,
    );
  }
}

/// "The Hammer": whoever shows down a *winning* hand holding 7-2 offsuit —
/// the worst hand in hold'em — collects a bounty from every other player at
/// the table. Never fires on a bomb-pot hand (see
/// `LocalGameRepositoryVariants._payoutSevenDeuceBounty`) — a bomb pot deals
/// everyone into the flop regardless of their cards, so showing up with 7-2
/// there isn't the same "played it and it held" feat the bounty rewards.
class SevenDeuceSettings {
  const SevenDeuceSettings({
    this.enabled = false,
    this.bountyMultiplier = 1,
    this.riverOnly = false,
  });

  final bool enabled;

  /// Bounty paid by *each* other player, as a multiple of the big blind.
  final int bountyMultiplier;

  /// The stricter house rule: pays only if the hand reached a genuine river
  /// betting round (someone actually acted on the river) — not if it was
  /// already effectively decided by an earlier all-in and the river just ran
  /// out automatically, or if it won uncontested on an earlier street.
  final bool riverOnly;

  SevenDeuceSettings copyWith({
    bool? enabled,
    int? bountyMultiplier,
    bool? riverOnly,
  }) => SevenDeuceSettings(
    enabled: enabled ?? this.enabled,
    bountyMultiplier: bountyMultiplier ?? this.bountyMultiplier,
    riverOnly: riverOnly ?? this.riverOnly,
  );

  String encode() => '$enabled:$bountyMultiplier:$riverOnly';

  static SevenDeuceSettings decode(String s) {
    final parts = s.split(':');
    if (parts.length != 3) return const SevenDeuceSettings();
    return SevenDeuceSettings(
      enabled: parts[0] == 'true',
      bountyMultiplier: int.tryParse(parts[1]) ?? 1,
      riverOnly: parts[2] == 'true',
    );
  }
}

/// A side wager among a chosen subset of players: everyone's "on the hook"
/// for their buy-in until they win a single hand, at which point they're off
/// it for good. Busting doesn't change that by itself — bust without ever
/// rebuying and winning a hand, and you're still on the hook when the game
/// ends; rebuy and win one later and you're off it. Independent of the main
/// game's chip stacks and of the usual reload/replace flow — see
/// `StandUpTracker`.
class StandUpSettings {
  const StandUpSettings({
    this.enabled = false,
    this.buyInMultiplier = 20,
    this.participantIds = const <String>{},
  });

  final bool enabled;

  /// Each participant's side-wager buy-in, as a multiple of the big blind.
  final int buyInMultiplier;

  /// Stable identities in the side bet — `profile.id` for a named bot, or
  /// `'human'`. Seat ids aren't used: a busted seat can be reseated with a
  /// different player entirely, which must not hand that seat's elimination
  /// (or survival) to whoever sits there next.
  final Set<String> participantIds;

  StandUpSettings copyWith({
    bool? enabled,
    int? buyInMultiplier,
    Set<String>? participantIds,
  }) => StandUpSettings(
    enabled: enabled ?? this.enabled,
    buyInMultiplier: buyInMultiplier ?? this.buyInMultiplier,
    participantIds: participantIds ?? this.participantIds,
  );

  String encode() => '$enabled:$buyInMultiplier:${participantIds.join(',')}';

  static StandUpSettings decode(String s) {
    final parts = s.split(':');
    if (parts.length != 3) return const StandUpSettings();
    return StandUpSettings(
      enabled: parts[0] == 'true',
      buyInMultiplier: int.tryParse(parts[1]) ?? 20,
      participantIds: parts[2].isEmpty ? {} : parts[2].split(',').toSet(),
    );
  }
}

/// All four variant configurations together, as one persisted unit.
class GameVariantSettings {
  const GameVariantSettings({
    this.bombPot = const BombPotSettings(),
    this.straddle = const StraddleSettings(),
    this.sevenDeuce = const SevenDeuceSettings(),
    this.standUp = const StandUpSettings(),
  });

  final BombPotSettings bombPot;
  final StraddleSettings straddle;
  final SevenDeuceSettings sevenDeuce;
  final StandUpSettings standUp;

  /// Whether any variant is switched on — cheap check for the table screen to
  /// decide whether to show variant-related UI (the straddle checkbox, the
  /// bomb-pot button) at all.
  bool get anyEnabled =>
      bombPot.enabled ||
      straddle.enabled ||
      sevenDeuce.enabled ||
      standUp.enabled;

  GameVariantSettings copyWith({
    BombPotSettings? bombPot,
    StraddleSettings? straddle,
    SevenDeuceSettings? sevenDeuce,
    StandUpSettings? standUp,
  }) => GameVariantSettings(
    bombPot: bombPot ?? this.bombPot,
    straddle: straddle ?? this.straddle,
    sevenDeuce: sevenDeuce ?? this.sevenDeuce,
    standUp: standUp ?? this.standUp,
  );

  /// Encodes each sub-section with `|` between them (none of the sub-encodings
  /// ever contain `|`, only `:` and `,`).
  String encode() =>
      '${bombPot.encode()}|${straddle.encode()}|${sevenDeuce.encode()}|${standUp.encode()}';

  static GameVariantSettings decode(String s) {
    final parts = s.split('|');
    if (parts.length != 4) return const GameVariantSettings();
    return GameVariantSettings(
      bombPot: BombPotSettings.decode(parts[0]),
      straddle: StraddleSettings.decode(parts[1]),
      sevenDeuce: SevenDeuceSettings.decode(parts[2]),
      standUp: StandUpSettings.decode(parts[3]),
    );
  }
}
