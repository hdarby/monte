import 'package:meta/meta.dart';
import 'package:monte/core/util/format.dart';
import 'package:monte/features/tournament/domain/field_builder.dart';

/// The permanent record of one finished tournament.
///
/// Separate from the hand log on purpose: `eval_hands.jsonl` is per-hand and
/// knows nothing about buy-ins, finishing places or prizes, so it can describe
/// how somebody played and never whether they cashed. Career statistics — ROI,
/// cash rate, tournaments played — need the event, not the hands.
///
/// Written when the tournament reaches a champion, including the part played out
/// headless after the human busted, so a career page has full fields rather than
/// only the events its owner survived.
@immutable
class TournamentResult {
  const TournamentResult({
    required this.timestampMs,
    required this.structureName,
    required this.buyIn,
    required this.entrants,
    required this.finishes,
    this.tournamentId = '',
  });

  final int timestampMs;
  final String structureName;
  final int buyIn;
  final int entrants;

  /// Every entrant's finish, champion first.
  final List<TournamentFinish> finishes;

  /// The sitting this result came from — stable across every save/restore of
  /// the *same* event (see `TournamentController.tournamentId`), unlike
  /// [timestampMs] which is just when this particular result was written.
  /// Lets the controller refuse to record (or reload) the same tournament
  /// twice: saving near the end and replaying that stretch over and over
  /// would otherwise double- (or infinitely-) count one entry's buy-in and
  /// prize in the career ledger. Empty for results written before this field
  /// existed, which are never matched by the dedup check.
  final String tournamentId;

  /// The human's finish, or null for an all-bots event.
  TournamentFinish? get human => finishes.where((f) => f.isHuman).firstOrNull;

  factory TournamentResult.fromJson(Map<String, dynamic> j) => TournamentResult(
    timestampMs: j['timestampMs'] as int,
    structureName: j['structureName'] as String? ?? '',
    buyIn: j['buyIn'] as int? ?? 0,
    entrants: j['entrants'] as int? ?? 0,
    finishes: [
      for (final f
          in (j['finishes'] as List? ?? const []).cast<Map<String, dynamic>>())
        TournamentFinish.fromJson(f),
    ],
    tournamentId: j['tournamentId'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'timestampMs': timestampMs,
    'structureName': structureName,
    'buyIn': buyIn,
    'entrants': entrants,
    'finishes': [for (final f in finishes) f.toJson()],
    'tournamentId': tournamentId,
  };
}

/// Where one entrant finished, and what it paid.
@immutable
class TournamentFinish {
  const TournamentFinish({
    required this.profileId,
    required this.name,
    required this.place,
    required this.prize,
    this.isHuman = false,
    this.facedHuman = false,
    this.generated = false,
    this.rebuysUsed = 0,
  });

  /// The personality's stable id, so results accumulate across events even
  /// though seat ids and generated names do not.
  final String profileId;
  final String name;
  final int place;
  final int prize;
  final bool isHuman;

  /// Whether this entrant ever shared a table with the human. A field-wide
  /// record is more complete; this is the column that makes it *meaningful*,
  /// since these are the only players actually played against.
  final bool facedHuman;

  /// Anonymous auto-filled field-filler rather than a named personality.
  /// [CareerRow.from] ignores these entirely — a big field reuses a small
  /// template pool for filler (same profileId at hundreds of seats at once),
  /// so they have no meaningful individual career, only inflated numbers.
  final bool generated;

  /// Re-entries this entrant bought during the event (see
  /// `TournamentPlayer.rebuysUsed`) — their true cost was `(1 + rebuysUsed)`
  /// buy-ins, not the flat one `TournamentResult.buyIn` a freezeout assumes.
  /// Zero for every event recorded before re-entry existed, which is exactly
  /// the freezeout cost those events actually had.
  final int rebuysUsed;

  factory TournamentFinish.fromJson(Map<String, dynamic> j) => TournamentFinish(
    profileId: j['profileId'] as String? ?? '',
    name: j['name'] as String? ?? '',
    place: j['place'] as int? ?? 0,
    prize: j['prize'] as int? ?? 0,
    isHuman: j['isHuman'] as bool? ?? false,
    facedHuman: j['facedHuman'] as bool? ?? false,
    generated: j['generated'] as bool? ?? false,
    rebuysUsed: j['rebuysUsed'] as int? ?? 0,
  );

  Map<String, dynamic> toJson() => {
    'profileId': profileId,
    'name': name,
    'place': place,
    'prize': prize,
    if (isHuman) 'isHuman': true,
    if (facedHuman) 'facedHuman': true,
    if (generated) 'generated': true,
    if (rebuysUsed > 0) 'rebuysUsed': rebuysUsed,
  };
}

/// A personality's career across many events.
@immutable
class CareerRow {
  const CareerRow({
    required this.profileId,
    required this.name,
    required this.played,
    required this.cashes,
    required this.buyIns,
    required this.won,
    required this.bestPlace,
    required this.facedYou,
    this.wins = 0,
  });

  final String profileId;
  final String name;
  final int played;
  final int cashes;
  final int buyIns;
  final int won;
  final int bestPlace;
  final int facedYou;

  /// Tournaments won outright (finished 1st) — a different number from [won],
  /// which is money.
  final int wins;

  double get cashRate => played == 0 ? 0 : 100 * cashes / played;

  /// Return on investment as a percentage: +100% means doubling the money in.
  double get roi => buyIns == 0 ? 0 : 100 * (won - buyIns) / buyIns;
  int get net => won - buyIns;

  /// Aggregates [results] into one row per personality, best ROI first.
  ///
  /// Generated (anonymous field-filler) entrants are ignored entirely — a big
  /// field reuses a small template pool for filler, so the same profileId can
  /// sit at hundreds of tables in one event. They have no meaningful
  /// individual career, only inflated numbers if counted, and this is the
  /// career screen for the personalities the owner actually picked.
  static List<CareerRow> from(List<TournamentResult> results) {
    final acc = <String, List<dynamic>>{};
    for (final r in results) {
      final seenThisEvent = <String>{};
      for (final f in r.finishes) {
        if (f.generated) continue;
        final key = f.isHuman ? 'human' : f.profileId;
        if (key.isEmpty || !seenThisEvent.add(key)) continue;
        final a = acc.putIfAbsent(
          key,
          () => [f.name, 0, 0, 0, 0, 1 << 30, 0, 0],
        );
        a[0] = f.name;
        a[1] = (a[1] as int) + 1;
        if (f.prize > 0) a[2] = (a[2] as int) + 1;
        // Every re-entry is another buy-in actually paid, not just the one
        // freezeout entry `r.buyIn` alone would credit.
        a[3] = (a[3] as int) + r.buyIn * (1 + f.rebuysUsed);
        a[4] = (a[4] as int) + f.prize;
        if (f.place < (a[5] as int)) a[5] = f.place;
        if (f.facedHuman) a[6] = (a[6] as int) + 1;
        if (f.place == 1) a[7] = (a[7] as int) + 1;
      }
    }
    final rows = [
      for (final e in acc.entries)
        CareerRow(
          profileId: e.key,
          name: e.value[0] as String,
          played: e.value[1] as int,
          cashes: e.value[2] as int,
          buyIns: e.value[3] as int,
          won: e.value[4] as int,
          bestPlace: e.value[5] as int,
          facedYou: e.value[6] as int,
          wins: e.value[7] as int,
        ),
    ];
    rows.sort((a, b) {
      final byRoi = b.roi.compareTo(a.roi);
      return byRoi != 0 ? byRoi : compareByLastName(a.name, b.name);
    });
    return rows;
  }
}

/// A personality's (or the human's) hardware haul: WSOP Main Event
/// bracelets, WSOP Circuit rings and Super High Roller crowns, so the standings can flag past
/// large-field champions as "special" without the standings panel itself
/// needing to know anything about tournament structures.
@immutable
class WinDecorations {
  const WinDecorations({this.bracelets = 0, this.rings = 0, this.crowns = 0});
  final int bracelets;
  final int rings;

  /// Super High Roller titles — a buy-in tier rather than a structure, so it
  /// is detected by price ([FieldBuilder.superHighRollerBuyIn]).
  final int crowns;

  bool get isEmpty => bracelets == 0 && rings == 0 && crowns == 0;

  /// One row per champion, keyed the same way [CareerRow.from] groups a
  /// career — `'human'` for the human, else the profile id — so a
  /// generated field-filler's incidental win (the same template reused at
  /// hundreds of tables) never counts. Only [TournamentStructure]'s two
  /// real named events carry hardware; every other preset (turbo/standard/
  /// deep) is a home-game-style structure with no ring or bracelet on the
  /// line.
  static Map<String, WinDecorations> fromResults(
    List<TournamentResult> results,
  ) {
    final bracelets = <String, int>{};
    final rings = <String, int>{};
    final crowns = <String, int>{};
    for (final r in results) {
      final isBracelet =
          r.structureName == 'WSOP Main Event' ||
          r.structureName == 'WSOP Super High Roller';
      final isRing = r.structureName.startsWith('WSOP Circuit');
      final isCrown = r.buyIn >= FieldBuilder.superHighRollerBuyIn;
      if (!isBracelet && !isRing && !isCrown) continue;
      for (final f in r.finishes) {
        if (f.generated || f.place != 1) continue;
        final key = f.isHuman ? 'human' : f.profileId;
        if (key.isEmpty) continue;
        if (isBracelet) bracelets[key] = (bracelets[key] ?? 0) + 1;
        if (isRing) rings[key] = (rings[key] ?? 0) + 1;
        if (isCrown) crowns[key] = (crowns[key] ?? 0) + 1;
      }
    }
    final keys = {...bracelets.keys, ...rings.keys, ...crowns.keys};
    return {
      for (final k in keys)
        k: WinDecorations(
          bracelets: bracelets[k] ?? 0,
          rings: rings[k] ?? 0,
          crowns: crowns[k] ?? 0,
        ),
    };
  }
}
