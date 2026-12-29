import 'dart:math' show max, pow;

import 'package:meta/meta.dart';

import 'package:monte/core/domain/engine/game_type.dart';

/// How a tournament's blind levels advance.
enum LevelClockMode {
  /// Each level lasts a fixed number of real minutes (a visible countdown).
  minutes,

  /// Each level lasts a fixed number of hands dealt (deterministic, pace-free).
  hands,
}

/// One rung of the blind schedule. Antes are modelled as a single **big-blind
/// ante** (the modern MTT standard: the big blind posts one ante for the table),
/// so `ante` is the whole-table amount, not per player.
@immutable
class BlindLevel {
  const BlindLevel({
    required this.level,
    required this.smallBlind,
    required this.bigBlind,
    this.ante = 0,
    this.durationMinutes,
    this.durationHands,
    this.isBreak = false,
  }) : assert(level >= 1),
       assert(smallBlind >= 0 && bigBlind >= smallBlind),
       assert(ante >= 0);

  /// 1-indexed level number (breaks share the number of the level they follow).
  final int level;
  final int smallBlind;
  final int bigBlind;

  /// Big-blind ante for the table (0 = no ante). Posted by the big blind.
  final int ante;

  /// Length in minutes ([LevelClockMode.minutes]); null in hands mode.
  final int? durationMinutes;

  /// Length in hands ([LevelClockMode.hands]); null in minutes mode.
  final int? durationHands;

  /// A break (no hands dealt) rather than a playing level.
  final bool isBreak;

  BlindLevel copyWith({
    int? level,
    int? smallBlind,
    int? bigBlind,
    int? ante,
    int? durationMinutes,
    int? durationHands,
    bool? isBreak,
  }) => BlindLevel(
    level: level ?? this.level,
    smallBlind: smallBlind ?? this.smallBlind,
    bigBlind: bigBlind ?? this.bigBlind,
    ante: ante ?? this.ante,
    durationMinutes: durationMinutes ?? this.durationMinutes,
    durationHands: durationHands ?? this.durationHands,
    isBreak: isBreak ?? this.isBreak,
  );
}

/// A tournament's full configuration: the blind schedule, how levels advance,
/// the starting stack, and the re-entry / rebuy policy. Pure data — the live
/// tournament state lives in `TournamentState` and the clock is driven by the
/// controller.
@immutable
class TournamentStructure {
  const TournamentStructure({
    required this.name,
    required this.levels,
    required this.clockMode,
    required this.startingStack,
    this.reentryLevelCutoff = 0,
    this.gameFormat = GameFormat.holdem,
  }) : assert(levels.length > 0);

  final String name;
  final List<BlindLevel> levels;
  final LevelClockMode clockMode;
  final int startingStack;

  /// Which variant(s) the tournament deals. Tournament-wide (not per-table):
  /// every table in the field plays the same format, and a Mixed table's
  /// orbit position is tracked per-table (see `GameFormatSchedule`) because
  /// each table's own active-player count — which can differ table to
  /// table as the field shrinks — decides how long its orbit runs.
  final GameFormat gameFormat;

  /// Rebuys/re-entries are allowed, as many as a player likes, while the
  /// current level number is `<=` this cutoff (0 = freezeout).
  final int reentryLevelCutoff;

  bool get allowsRebuys => reentryLevelCutoff > 0;

  /// Growth applied to blinds/ante for every level past the structure's last
  /// defined one (see [levelAt]) — chosen independently of whatever ratio the
  /// last two defined rungs happen to use, so a short or unusually-shaped
  /// custom ramp can't accidentally produce a near-1.0 (or degenerate) growth
  /// rate right where it matters most.
  static const double _extendedGrowth = 1.5;

  /// The level at [index] (0-based). Past the last defined level, blinds and
  /// ante keep escalating geometrically by [_extendedGrowth] per level rather
  /// than plateauing.
  ///
  /// A structure that caps at its final rung can stall a tournament
  /// indefinitely: a short stack that survives by winning just enough
  /// blind-only pots to stay alive at a fixed, affordable level can do so
  /// forever once blinds stop rising, and the covering stack's own decider
  /// declining to contest that isn't a bug in the schedule to route around —
  /// it's the schedule's job to make that "affordable level" not exist for
  /// long. No stack, however large, should be able to survive an
  /// unboundedly-escalating ante forever.
  /// Hard ceiling on the escalation exponent. `1.5^250` is already ~10^44 —
  /// unaffordable by any stack a chip count could ever represent — well
  /// before `pow` would overflow to `double.infinity` (around exponent
  /// ~1700 for this base), which `.round()` cannot convert to an int. A very
  /// long-running stalemate (bounded by `TournamentController`'s own
  /// `maxHands` safety net, not by anything here) must still get a finite
  /// number back, not a crash.
  static const int _maxExtendedLevels = 250;

  /// The smallest physical chip denomination a tournament is ever played
  /// with (`ChipSet.wsop()`'s first entry) — duplicated as a constant here,
  /// rather than importing `chip_set.dart`, to keep this domain free of a
  /// dependency on the display-chip model. [scale] rounds to a multiple of
  /// this so extended levels stay chip-aligned; see its own doc for why that
  /// matters.
  static const int _smallestChip = 25;

  BlindLevel levelAt(int index) {
    if (index < levels.length) return levels[index];
    final last = levels.last;
    final n = (index - (levels.length - 1)).clamp(0, _maxExtendedLevels);
    final growth = pow(_extendedGrowth, n).toDouble();
    // Rounds to the nearest whole chip, not just the nearest integer.
    // Rounding `smallBlind`/`bigBlind`/`ante` independently to the nearest
    // *integer* let their common chip-denomination divisor drift apart after
    // enough compounding — e.g. bb=91125 (a clean multiple of 25) alongside
    // sb=45563 (91125/2 rounded to an odd integer, not a multiple of
    // anything a real chip set carries). Every wager is later snapped to
    // whatever `ChipSet.smallestChip` reports for the level, so a blind that
    // isn't itself chip-aligned corrupts every pot built from it — the
    // tournament ran long enough (a stalemate near the money, or a huge
    // field) to reach these extended levels at all, which is exactly when
    // whole-chip alignment matters most.
    int scale(int v) => ((v * growth) / _smallestChip).round() * _smallestChip;
    final smallBlind = scale(last.smallBlind);
    final bigBlind = max(scale(last.bigBlind), smallBlind);
    return last.copyWith(
      level: last.level + n,
      smallBlind: smallBlind,
      bigBlind: bigBlind,
      ante: last.ante > 0 ? scale(last.ante) : 0,
    );
  }

  /// The playing duration of the level at [index] under the active clock mode,
  /// falling back to a sane default if a level omits it.
  int durationOf(int index) {
    final l = levelAt(index);
    return switch (clockMode) {
      LevelClockMode.minutes => l.durationMinutes ?? _defaultMinutes,
      LevelClockMode.hands => l.durationHands ?? _defaultHands,
    };
  }

  static const _defaultMinutes = 10;
  static const _defaultHands = 12;

  /// Overrides every level's length to a fixed number of real minutes and
  /// switches the clock to [LevelClockMode.minutes] — the lobby's "how long
  /// should each level last" setting, applied on top of whichever preset's
  /// blind ramp the player picked. Blinds/antes/starting stack are untouched;
  /// only pacing changes.
  TournamentStructure withLevelMinutes(int minutes) => TournamentStructure(
    name: name,
    levels: [for (final l in levels) l.copyWith(durationMinutes: minutes)],
    clockMode: LevelClockMode.minutes,
    startingStack: startingStack,
    reentryLevelCutoff: reentryLevelCutoff,
    gameFormat: gameFormat,
  );

  /// The lobby's "which variant(s)" setting, applied on top of a preset —
  /// mirrors [withLevelMinutes] (pacing) as the other lobby choice layered
  /// onto a preset's blind ramp.
  TournamentStructure withGameFormat(GameFormat format) => TournamentStructure(
    name: name,
    levels: levels,
    clockMode: clockMode,
    startingStack: startingStack,
    reentryLevelCutoff: reentryLevelCutoff,
    gameFormat: format,
  );

  // ---- Presets -------------------------------------------------------------

  /// Events that allow re-entry allow it through this level.
  static const reentryLevels = 5;

  /// A geometric-ish blind ramp shared by the presets: SB doubles-ish each level
  /// with a matching BB, antes kicking in from level 3. [minutes]/[hands] set
  /// the per-level duration for the two clock modes.
  static List<BlindLevel> _ramp({required int minutes, required int hands}) {
    // (sb, bb, ante) rungs — a conventional MTT ladder.
    const rungs = <List<int>>[
      [25, 50, 0],
      [50, 100, 0],
      [75, 150, 150],
      [100, 200, 200],
      [150, 300, 300],
      [200, 400, 400],
      [300, 600, 600],
      [400, 800, 800],
      [600, 1200, 1200],
      [800, 1600, 1600],
      [1000, 2000, 2000],
      [1500, 3000, 3000],
      [2000, 4000, 4000],
      [3000, 6000, 6000],
      [4000, 8000, 8000],
    ];
    return [
      for (var i = 0; i < rungs.length; i++)
        BlindLevel(
          level: i + 1,
          smallBlind: rungs[i][0],
          bigBlind: rungs[i][1],
          ante: rungs[i][2],
          durationMinutes: minutes,
          durationHands: hands,
        ),
    ];
  }

  /// Fast structure: short levels, steep enough to end quickly.
  factory TournamentStructure.turbo({
    LevelClockMode clockMode = LevelClockMode.hands,
    int startingStack = 5000,
  }) => TournamentStructure(
    name: 'Turbo',
    levels: _ramp(minutes: 5, hands: 6),
    clockMode: clockMode,
    startingStack: startingStack,
  );

  /// Balanced structure.
  factory TournamentStructure.standard({
    LevelClockMode clockMode = LevelClockMode.hands,
    int startingStack = 10000,
  }) => TournamentStructure(
    name: 'Standard',
    levels: _ramp(minutes: 12, hands: 12),
    clockMode: clockMode,
    startingStack: startingStack,
    reentryLevelCutoff: reentryLevels,
  );

  /// Deep-stack structure: long levels, lots of play.
  factory TournamentStructure.deep({
    LevelClockMode clockMode = LevelClockMode.hands,
    int startingStack = 20000,
  }) => TournamentStructure(
    name: 'Deep',
    levels: _ramp(minutes: 20, hands: 20),
    clockMode: clockMode,
    startingStack: startingStack,
    reentryLevelCutoff: reentryLevels,
  );

  /// The real WSOP Main Event structure: a 60k starting stack and a long, slow
  /// blind ladder, designed for the big-field 8,000-runner event.
  ///
  /// Opens at 100/200 (as the event actually does — there is no 100/100 level),
  /// with antes from level 4.
  ///
  /// Levels are 2 hours, which is **50 hands** in hands mode: live poker runs
  /// ~25 hands an hour. This matters more than it looks — it sets how many hands
  /// a Day 1 actually contains (5 levels x 50 = ~250), and therefore how much
  /// play there is before the blinds start to bite.
  factory TournamentStructure.wsopMainEvent({
    LevelClockMode clockMode = LevelClockMode.hands,
  }) {
    const rungs = <List<int>>[
      [100, 200, 0],
      [200, 300, 0],
      [200, 400, 0],
      [300, 500, 500],
      [300, 600, 600],
      [400, 800, 800],
      [500, 1000, 1000],
      [600, 1200, 1200],
      [800, 1600, 1600],
      [1000, 2000, 2000],
      [1500, 2500, 2500],
      [1500, 3000, 3000],
      [2000, 4000, 4000],
      [2500, 5000, 5000],
      [3000, 6000, 6000],
      [4000, 8000, 8000],
      [5000, 10000, 10000],
      [6000, 12000, 12000],
      [8000, 16000, 16000],
      [10000, 20000, 20000],
      [15000, 30000, 30000],
      [20000, 40000, 40000],
      [25000, 50000, 50000],
      [30000, 60000, 60000],
      [40000, 80000, 80000],
      [50000, 100000, 100000],
      [60000, 120000, 120000],
      [80000, 160000, 160000],
      [100000, 200000, 200000],
    ];
    return TournamentStructure(
      name: 'WSOP Main Event',
      levels: [
        for (var i = 0; i < rungs.length; i++)
          BlindLevel(
            level: i + 1,
            smallBlind: rungs[i][0],
            bigBlind: rungs[i][1],
            ante: rungs[i][2],
            durationMinutes: 120,
            durationHands: 50,
          ),
      ],
      clockMode: clockMode,
      startingStack: 60000,
    );
  }

  /// The WSOP Circuit ring-event ladder, antes from level 4. Every circuit
  /// event plays it; they differ in stack, level length and re-entry. A title
  /// with a name starting `WSOP Circuit` awards a ring.
  static const _circuitRungs = <List<int>>[
    [100, 100, 0],
    [100, 200, 0],
    [200, 300, 0],
    [200, 400, 400],
    [300, 500, 500],
    [300, 600, 600],
    [400, 800, 800],
    [500, 1000, 1000],
    [600, 1200, 1200],
    [800, 1600, 1600],
    [1000, 2000, 2000],
    [1500, 3000, 3000],
    [2000, 4000, 4000],
    [3000, 5000, 5000],
    [3000, 6000, 6000],
    [4000, 8000, 8000],
    [5000, 10000, 10000],
    [6000, 12000, 12000],
    [8000, 16000, 16000],
    [10000, 20000, 20000],
    [15000, 30000, 30000],
    [20000, 40000, 40000],
    [30000, 60000, 60000],
    [40000, 80000, 80000],
    [50000, 100000, 100000],
  ];
  static TournamentStructure _circuitEvent(
    String name, {
    required LevelClockMode clockMode,
    required int startingStack,
    required int minutes,
    required int hands,
    bool reentry = true,
  }) => TournamentStructure(
    name: name,
    levels: [
      for (var i = 0; i < _circuitRungs.length; i++)
        BlindLevel(
          level: i + 1,
          smallBlind: _circuitRungs[i][0],
          bigBlind: _circuitRungs[i][1],
          ante: _circuitRungs[i][2],
          durationMinutes: minutes,
          durationHands: hands,
        ),
    ],
    clockMode: clockMode,
    startingStack: startingStack,
    reentryLevelCutoff: reentry ? reentryLevels : 0,
  );

  /// The circuit's flagship: 25k and 40-minute / ~18-hand levels, sized for
  /// the ~1,000-runner fields.
  factory TournamentStructure.wsopCircuit({
    LevelClockMode clockMode = LevelClockMode.hands,
  }) => _circuitEvent(
    'WSOP Circuit',
    clockMode: clockMode,
    startingStack: 25000,
    minutes: 40,
    hands: 18,
  );

  /// The opening event: a shorter stack and quicker levels.
  factory TournamentStructure.circuitOpener({
    LevelClockMode clockMode = LevelClockMode.hands,
  }) => _circuitEvent(
    'WSOP Circuit Opener',
    clockMode: clockMode,
    startingStack: 20000,
    minutes: 30,
    hands: 15,
  );

  /// The Seniors event, a freezeout.
  factory TournamentStructure.circuitSeniors({
    LevelClockMode clockMode = LevelClockMode.hands,
  }) => _circuitEvent(
    'WSOP Circuit Seniors',
    clockMode: clockMode,
    startingStack: 25000,
    minutes: 30,
    hands: 15,
    reentry: false,
  );

  /// The Monster Stack: deep for its price.
  factory TournamentStructure.circuitMonsterStack({
    LevelClockMode clockMode = LevelClockMode.hands,
  }) => _circuitEvent(
    'WSOP Circuit Monster Stack',
    clockMode: clockMode,
    startingStack: 40000,
    minutes: 40,
    hands: 18,
  );

  /// The Mini Main: the flagship's shape at a fraction of the price.
  factory TournamentStructure.circuitMiniMain({
    LevelClockMode clockMode = LevelClockMode.hands,
  }) => _circuitEvent(
    'WSOP Circuit Mini Main',
    clockMode: clockMode,
    startingStack: 30000,
    minutes: 40,
    hands: 18,
  );

  /// The WSOP Super High Roller structure: a 100k stack (100 big blinds — a far
  /// shallower start than the Main Event's 300) and hour-long levels, which is
  /// ~25 hands of live play. A big-blind ante is posted from the very first
  /// level, as it is in the real $100,000-and-up events, so there is dead money
  /// in every pot from hand one. No re-entry: these are freezeouts for the
  /// field that can afford them.
  ///
  /// The buy-in is a separate lobby dial ([FieldBuilder.superHighRollerBuyIn]);
  /// this is only the blind ladder.
  factory TournamentStructure.wsopSuperHighRoller({
    LevelClockMode clockMode = LevelClockMode.hands,
  }) {
    const rungs = <List<int>>[
      [500, 1000, 1000],
      [600, 1200, 1200],
      [800, 1600, 1600],
      [1000, 2000, 2000],
      [1500, 3000, 3000],
      [2000, 4000, 4000],
      [2500, 5000, 5000],
      [3000, 6000, 6000],
      [4000, 8000, 8000],
      [5000, 10000, 10000],
      [6000, 12000, 12000],
      [8000, 16000, 16000],
      [10000, 20000, 20000],
      [15000, 30000, 30000],
      [20000, 40000, 40000],
      [25000, 50000, 50000],
      [30000, 60000, 60000],
      [40000, 80000, 80000],
      [50000, 100000, 100000],
      [60000, 120000, 120000],
      [80000, 160000, 160000],
      [100000, 200000, 200000],
    ];
    return TournamentStructure(
      name: 'WSOP Super High Roller',
      levels: [
        for (var i = 0; i < rungs.length; i++)
          BlindLevel(
            level: i + 1,
            smallBlind: rungs[i][0],
            bigBlind: rungs[i][1],
            ante: rungs[i][2],
            durationMinutes: 60,
            durationHands: 25,
          ),
      ],
      clockMode: clockMode,
      startingStack: 100000,
    );
  }

  /// Every id [presetByName] knows.
  static const presetIds = [
    'turbo',
    'standard',
    'deep',
    'circuit',
    'circuitopener',
    'circuitseniors',
    'circuitmonster',
    'circuitmini',
    'wsop',
    'superhighroller',
  ];

  /// The built-in presets by id (lowercase name).
  static TournamentStructure? presetByName(String name) => switch (name) {
    'turbo' => TournamentStructure.turbo(),
    'standard' => TournamentStructure.standard(),
    'deep' => TournamentStructure.deep(),
    'circuit' => TournamentStructure.wsopCircuit(),
    'circuitopener' => TournamentStructure.circuitOpener(),
    'circuitseniors' => TournamentStructure.circuitSeniors(),
    'circuitmonster' => TournamentStructure.circuitMonsterStack(),
    'circuitmini' => TournamentStructure.circuitMiniMain(),
    'wsop' => TournamentStructure.wsopMainEvent(),
    'superhighroller' => TournamentStructure.wsopSuperHighRoller(),
    _ => null,
  };
}
