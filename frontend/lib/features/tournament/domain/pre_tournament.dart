import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/util/format.dart';
import 'package:monte/features/tournament/domain/tournament_result.dart';
import 'package:monte/features/tournament/domain/tournament_snapshot.dart';

/// Who is seated at the human's table as the tournament opens — what the
/// controller knows, before any career numbers are attached.
class RosterEntry {
  const RosterEntry({
    required this.seatId,
    required this.name,
    required this.identity,
    required this.isHuman,
    required this.generated,
    required this.kind,
  });

  final String seatId;
  final String name;

  /// The key career results are filed under: `'human'`, a personality's
  /// profile id, or `gen:<seat>` for anonymous field-filler (which has no
  /// career — see [TournamentFinish.generated]).
  final String identity;
  final bool isHuman;
  final bool generated;
  final StandingKind kind;
}

/// One player's all-time numbers, with where they rank by net.
class LedgerEntry {
  const LedgerEntry({
    required this.key,
    required this.name,
    required this.won,
    required this.net,
    required this.wins,
    required this.played,
    required this.rank,
  });

  final String key;
  final String name;

  /// Total prize money won across every event.
  final int won;

  /// Prize money minus buy-ins paid (re-entries included).
  final int net;

  /// Tournaments won outright.
  final int wins;
  final int played;

  /// 1-based position by [net], best first, among everyone with a result.
  final int rank;
}

/// Every named personality's (and the human's) career, ranked by net winnings.
///
/// Built from the same [CareerRow] aggregation the career screen uses, so the
/// two can never disagree. Anonymous field-filler is never in here — a big
/// field reuses a small template pool for filler, so counting it would credit a
/// template with hundreds of tournaments (see [CareerRow.from]).
class CareerLedger {
  CareerLedger._(this._byKey, this.ranked);

  static final empty = CareerLedger._(const {}, 0);

  final Map<String, LedgerEntry> _byKey;

  /// How many players have any result at all.
  final int ranked;

  factory CareerLedger.from(List<TournamentResult> results) {
    final rows = CareerRow.from(results).where((r) => r.played > 0).toList()
      ..sort((a, b) {
        final byNet = b.net.compareTo(a.net);
        return byNet != 0 ? byNet : compareByLastName(a.name, b.name);
      });
    return CareerLedger._({
      for (var i = 0; i < rows.length; i++)
        rows[i].profileId: LedgerEntry(
          key: rows[i].profileId,
          name: rows[i].name,
          won: rows[i].won,
          net: rows[i].net,
          wins: rows[i].wins,
          played: rows[i].played,
          rank: i + 1,
        ),
    }, rows.length);
  }

  /// The career for [key], or null when they have never finished an event.
  LedgerEntry? of(String key) => _byKey[key];
}

/// One line of the pre-tournament seating screen.
class SeatingEntry {
  const SeatingEntry({
    required this.name,
    required this.isHuman,
    required this.isFavorite,
    required this.career,
    required this.ranked,
  });

  final String name;
  final bool isHuman;
  final bool isFavorite;

  /// Null when this player has no results yet (including all field-filler).
  final LedgerEntry? career;

  /// How many players the rank is out of.
  final int ranked;
}

/// Turns a table roster and the career ledger into the order the seating screen
/// reveals them: best net to worst.
abstract final class SeatingBoard {
  /// Ranked players first, by net, best to worst; then everyone with no results
  /// yet, alphabetically by last name, so the order is stable between runs.
  static List<SeatingEntry> build({
    required List<RosterEntry> roster,
    required CareerLedger ledger,
    required Set<String> favoriteIds,
  }) {
    final entries = [
      for (final r in roster)
        SeatingEntry(
          name: r.name,
          isHuman: r.isHuman,
          isFavorite: !r.generated && favoriteIds.contains(r.identity),
          career: r.generated ? null : ledger.of(r.identity),
          ranked: ledger.ranked,
        ),
    ];
    entries.sort((a, b) {
      final ra = a.career?.rank, rb = b.career?.rank;
      if (ra != null && rb != null) return ra.compareTo(rb);
      if (ra != null) return -1;
      if (rb != null) return 1;
      return compareByLastName(a.name, b.name);
    });
    return entries;
  }
}

/// The favorites actually entered in this field, alphabetical by last name.
/// Anonymous filler wearing a favorite's template id is not the favorite.
List<String> favoritesInField(
  List<PlayerProfile> field,
  Set<String> favoriteIds,
) =>
    [
      for (final p in field)
        if (!p.generated && favoriteIds.contains(p.id)) p.name,
    ]..sort(compareByLastName);
