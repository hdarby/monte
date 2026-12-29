import 'dart:math';

import 'package:monte/core/domain/ai/home_game_profiles.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/ai/player_profiles.dart';
import 'package:monte/core/util/format.dart';
import 'package:monte/features/tournament/domain/name_pool.dart';

/// Assembles the bot field for a tournament: the personalities the owner
/// explicitly picked (under their real names) plus an alternating
/// recreational/pro mix to fill the remaining seats.
///
/// Auto-filled seats play a real personality's *style* but wear a unique
/// generated name, so a large field never shows the same person twice.
///
/// Pure and seedable — pass a seeded [Random] to get a reproducible field. This
/// used to live inside the lobby widget's `State`, which made it untestable.
class FieldBuilder {
  FieldBuilder({
    required this.humanName,
    List<PlayerProfile>? recreational,
    List<PlayerProfile>? pros,
    Random? rng,
  }) : _rng = rng ?? Random(),
       recreational = _pool(recreational ?? homeGameProfiles, humanName),
       pros = _pool(pros ?? builtInProfiles, humanName);

  final String humanName;
  final Random _rng;

  /// The selectable pools, alphabetical **by last name** — sorted here at
  /// list-build time, not by hand-ordering the catalog files, since that's a
  /// losing battle the moment another personality gets added — and with the
  /// human's own namesake removed (you shouldn't face a bot playing "you").
  final List<PlayerProfile> recreational;
  final List<PlayerProfile> pros;

  static List<PlayerProfile> _pool(List<PlayerProfile> src, String humanName) {
    final me = humanName.trim().toLowerCase();
    return [
      for (final p in src)
        if (p.name.trim().toLowerCase() != me) p,
    ]..sort((a, b) => compareByLastName(a.name, b.name));
  }

  /// Every selectable profile, both pools combined.
  List<PlayerProfile> get all => [...recreational, ...pros];

  PlayerProfile? byId(String id) => all.where((p) => p.id == id).firstOrNull;

  /// Entrants for a lobby selection: exactly the chosen [fieldSize]. The field
  /// size is the field size — a long pick list never grows it. When more
  /// players are ticked than there are seats, [build] picks that many of them
  /// at random.
  int entrantsFor({required int fieldSize}) => fieldSize;

  /// Seats per table: short-handed only when the whole field fits on one table.
  int tableSizeFor(int entrants) => entrants <= 9 ? entrants.clamp(2, 9) : 9;

  /// Maps a [buyIn] to a 0–1 "stakes pressure": how much this event's price
  /// tightens the players and thins out the recreationals.
  ///
  /// Log-scaled, because the step from $100 to $1,000 means far more than the
  /// step from $9,000 to $10,000. 0 at a $100 event, 1 at the $10,000 Main.
  static double stakesPressure(int buyIn) {
    if (buyIn <= 100) return 0.0;
    if (buyIn >= 10000) return 1.0;
    return (log(buyIn / 100) / log(100)).clamp(0.0, 1.0);
  }

  /// Draws a recreational, weighted toward the competent ones.
  ///
  /// A uniform draw made Dave Coyle at 75% VPIP exactly as likely as Phil
  /// Depinto at 24%, which is fine for one home game and absurd as the sampling
  /// model for a thousand-runner field: every table got a maniac and pots ran
  /// five and six ways. Real large fields are mostly unremarkable players with
  /// a wild one occasionally.
  ///
  /// Weight rises steeply with skill, so the solid recs dominate the field and
  /// the caricatures still turn up — just at the frequency they actually do.
  PlayerProfile _drawRec(List<PlayerProfile> pool) {
    var total = 0.0;
    for (final p in pool) {
      total += _recWeight(p);
    }
    var roll = _rng.nextDouble() * total;
    for (final p in pool) {
      roll -= _recWeight(p);
      if (roll <= 0) return p;
    }
    return pool.last;
  }

  /// Cubed skill, then penalised for extreme looseness.
  ///
  /// Skill alone was not enough: at a cheap buy-in nothing tightens the pool
  /// (`atStakes` scales with stakes pressure, which is zero at $100), so the
  /// 40%+ VPIP profiles still made up a fifth of the field and pots still ran
  /// five ways. Looseness is the trait that actually causes it, so weight
  /// against it directly rather than hoping skill correlates.
  ///
  /// They are damped, never excluded — a large field does contain maniacs, and
  /// removing them would be its own kind of wrong.
  static double _recWeight(PlayerProfile p) {
    final s = p.skill.clamp(0.05, 1.0);
    final vpip = p.strategicBaseline.vpipTarget;
    // 1.0 at a normal 30% VPIP, falling away steeply past 40% — steeper and a
    // lower floor than the original 2.2/0.04, since even damped the loosest
    // caricatures (e.g. Dave Coyle's 75% "any two") still turned up often
    // enough in an 8000-runner field's feature hands to read as broken
    // preflop selection rather than an intended rare maniac sighting.
    final loose = vpip <= 0.32
        ? 1.0
        : (1.0 - 3.4 * (vpip - 0.32)).clamp(0.015, 1.0);
    return (0.02 + s * s * s) * loose;
  }

  /// The buy-in of the WSOP Super High Roller — the tier where the price itself
  /// is the filter. Real $100k-and-up fields are professionals, backers and a
  /// few wealthy amateurs, never a cross-section of the public.
  static const superHighRollerBuyIn = 100000;

  /// Hard ceiling on the amateur share at the Super High Roller, applied even
  /// over an explicit lobby choice: "no more than 10% amateurs" is a property of
  /// the event, not a default.
  static const superHighRollerMaxAmateurShare = 0.10;

  /// Below this buy-in the default field has no professionals at all.
  static const proFreeBuyInBelow = 100;

  /// The buy-ins the lobby offers. Lives here, not in the lobby widget, because
  /// `tool/bake_stakes_calibration.dart` pre-computes one calibration per
  /// distinct [stakesPressure] these produce — a buy-in outside this list still
  /// works, it just calibrates live (tens of seconds for a large field).
  static const lobbyBuyIns = [
    11,
    55,
    100,
    300,
    400,
    500,
    1000,
    1100,
    1700,
    10000,
    superHighRollerBuyIn,
  ];

  /// The amateur share (0–1) an event of this price draws when the player has
  /// not chosen one — the lobby's "Auto".
  ///
  /// Roughly 75% amateurs at $100, 52% at the $10k Main, thinning only above
  /// the Main, and 8 points fewer pros where re-entry is available (a cheap
  /// second shot draws the casual crowd; pros take the extra bullets, they
  /// don't show up in greater numbers for them).
  ///
  /// The shape is deliberate. A $100 tournament is almost entirely
  /// recreational; even the Main Event is overwhelmingly satellite winners,
  /// amateurs and businessmen — pros are a large minority at most, and only
  /// dominate in the high rollers, where the buy-in is itself the filter.
  ///
  /// The 25% pro floor is higher than the ~12% a real cheap field has, because
  /// the recreational pool is not a cross-section of amateurs but 29 specific
  /// people, several deliberate caricatures (50/8, 75/35, 44/14) built to be
  /// identifiable at one nine-handed table. A few among nine players is
  /// realistic; four-fifths of a thousand-runner field drawn from them is
  /// bingo (measured: a level-1 feature hand went seven ways).
  ///
  /// This was inline in [build] as a *pro* share; restated here from the
  /// amateur side now that the mix is a dial. The numbers are unchanged —
  /// except below [proFreeBuyInBelow], where Auto is **all amateurs**: no pro
  /// plays an $11 or $55 event, so the 25% pro floor above (which exists to
  /// keep the caricatures from dominating) does not apply there. That is only
  /// the default; the lobby's explicit share still overrides it.
  ///
  /// A buy-in of 0 means "none given" (tests, callers that don't price the
  /// event), not a free event, and keeps the ordinary curve.
  static double autoAmateurShare(int buyIn, {bool allowsRebuys = false}) {
    if (buyIn > 0 && buyIn < proFreeBuyInBelow) return 1.0;
    final pressure = buyIn > 0 ? stakesPressure(buyIn) : 0.0;
    final beyondMain = buyIn > 10000
        ? (log(buyIn / 10000) / log(10)).clamp(0.0, 1.0)
        : 0.0;
    final proShare =
        (0.25 +
                0.23 * pressure +
                0.40 * beyondMain -
                (allowsRebuys ? 0.08 : 0.0))
            .clamp(0.20, 0.85);
    return 1.0 - proShare;
  }

  /// The most amateurs an event of this price may have.
  static double maxAmateurShare(int buyIn) =>
      buyIn >= superHighRollerBuyIn ? superHighRollerMaxAmateurShare : 1.0;

  /// The amateur share actually used: the player's [requested] choice (or
  /// [autoAmateurShare] when null), never above [maxAmateurShare].
  static double amateurShareFor({
    required int buyIn,
    bool allowsRebuys = false,
    double? requested,
  }) => min(
    (requested ?? autoAmateurShare(buyIn, allowsRebuys: allowsRebuys)).clamp(
      0.0,
      1.0,
    ),
    maxAmateurShare(buyIn),
  );

  /// Builds the `entrants - 1` bot profiles, shuffled so the selected players
  /// aren't clustered at one table.
  ///
  /// [amateurShare] is the fraction of the bot field that should be
  /// recreationals, 0–1; null means [autoAmateurShare] for [buyIn]. Selected
  /// players count toward it — picking three recreationals leaves three fewer
  /// to draw — so the *whole* field lands on the share, not just the filler.
  ///
  /// When the selection alone is more than the mix supports — 40 pros chosen
  /// for a field that should hold 12 — the surplus on that side is dropped *at
  /// random* until the field is balanced; the mix wins over the pick list. Only
  /// the side that is over is trimmed, and nothing is dropped if either pool is
  /// empty (there is nothing to balance against).
  ///
  /// Every player in [favoriteIds] is in the field whether or not they are
  /// selected, and is dropped last: a favorite loses a seat only when there are
  /// more favorites than the mix or the field has room for.
  ///
  /// Seat counts are exact, not dithered: a dither can put the first amateur at
  /// seat two of eight, which is 12.5% against a 10% cap.
  List<PlayerProfile> build({
    required Set<String> selectedIds,
    required int entrants,
    int buyIn = 0,
    bool allowsRebuys = false,
    double? amateurShare,
    Set<String> favoriteIds = const {},
  }) {
    // Both halves of the buy-in effect: a tougher *mix* (fewer recreationals as
    // the price climbs), and every player sharpening up (`atStakes`).
    final pressure = buyIn > 0 ? stakesPressure(buyIn) : 0.0;
    final field = [
      for (final id in {...selectedIds, ...favoriteIds}) byId(id),
    ].whereType<PlayerProfile>().toList();

    final botsNeeded = entrants - 1;

    final share = amateurShareFor(
      buyIn: buyIn,
      allowsRebuys: allowsRebuys,
      requested: amateurShare,
    );
    // Rounded for the target, but never past the event's hard cap — flooring
    // the cap is what keeps 8 seats at 10% to zero amateurs, not one.
    final wanted = min(
      (share * botsNeeded).round(),
      (maxAmateurShare(buyIn) * botsNeeded).floor(),
    );
    final recIds = {for (final p in recreational) p.id};
    if (recreational.isNotEmpty && pros.isNotEmpty) {
      _dropSurplus(
        field,
        (p) => recIds.contains(p.id),
        keep: wanted,
        favoriteIds: favoriteIds,
      );
      _dropSurplus(
        field,
        (p) => !recIds.contains(p.id),
        keep: botsNeeded - wanted,
        favoriteIds: favoriteIds,
      );
    }
    // More picked than there are seats: the seats go to a random subset, not
    // to whoever happens to come first in the selection.
    _dropSurplus(
      field,
      (_) => true,
      keep: botsNeeded,
      favoriteIds: favoriteIds,
    );
    final used = <String>{humanName, for (final p in field) p.name};
    final selectedAmateurs = field.where((p) => recIds.contains(p.id)).length;
    final seatsToFill = max(0, botsNeeded - field.length);
    var amateurSeats = min(max(0, wanted - selectedAmateurs), seatsToFill);
    var proSeats = seatsToFill - amateurSeats;
    // An empty pool can't supply its seats; the other one covers them.
    if (recreational.isEmpty) {
      proSeats += amateurSeats;
      amateurSeats = 0;
    }
    if (pros.isEmpty) {
      amateurSeats += proSeats;
      proSeats = 0;
    }

    PlayerProfile fresh(PlayerProfile base) =>
        base.atStakes(pressure).renamed(uniqueName(used), generated: true);
    for (var k = 0; k < amateurSeats; k++) {
      field.add(fresh(_drawRec(recreational)));
    }
    for (var k = 0; k < proSeats; k++) {
      field.add(fresh(pros[_rng.nextInt(pros.length)]));
    }
    return field.take(botsNeeded).toList()..shuffle(_rng);
  }

  /// Removes random members of [field] matching [inGroup] until at most [keep]
  /// of them remain, taking [favoriteIds] only once no one else is left.
  void _dropSurplus(
    List<PlayerProfile> field,
    bool Function(PlayerProfile) inGroup, {
    required int keep,
    required Set<String> favoriteIds,
  }) {
    final group = field.where(inGroup).toList();
    if (group.length <= max(0, keep)) return;
    group.shuffle(_rng);
    final ranked = [
      ...group.where((p) => favoriteIds.contains(p.id)),
      ...group.where((p) => !favoriteIds.contains(p.id)),
    ];
    final doomed = ranked.skip(max(0, keep)).toSet();
    field.removeWhere(doomed.contains);
  }

  /// Draws a "First Last" name not already in [used], adding it to the set.
  /// Falls back to a numeric suffix once the pool is exhausted (huge fields).
  String uniqueName(Set<String> used) {
    for (var attempt = 0; attempt < 1000; attempt++) {
      final name = _randomName();
      if (used.add(name)) return name;
    }
    final base = _randomName();
    var n = 2;
    while (!used.add('$base $n')) {
      n++;
    }
    return '$base $n';
  }

  String _randomName() =>
      '${firstNames[_rng.nextInt(firstNames.length)]} '
      '${lastNames[_rng.nextInt(lastNames.length)]}';
}
