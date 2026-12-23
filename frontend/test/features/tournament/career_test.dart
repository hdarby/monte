import 'package:flutter_test/flutter_test.dart';
import 'package:monte/features/tournament/domain/tournament_result.dart';

TournamentResult _ev(int buyIn, List<(String, int, int, bool)> f) =>
    TournamentResult(
      timestampMs: 1,
      structureName: 'Turbo',
      buyIn: buyIn,
      entrants: f.length,
      finishes: [
        for (final (id, place, prize, faced) in f)
          TournamentFinish(
            profileId: id,
            name: id,
            place: place,
            prize: prize,
            facedHuman: faced,
          ),
      ],
    );

/// Like [_ev] but with real "First Last" names distinct from the profile id,
/// for tests about name-based tiebreaks.
TournamentResult _evNamed(int buyIn, List<(String, String, int, int)> f) =>
    TournamentResult(
      timestampMs: 1,
      structureName: 'Turbo',
      buyIn: buyIn,
      entrants: f.length,
      finishes: [
        for (final (id, name, place, prize) in f)
          TournamentFinish(
            profileId: id,
            name: name,
            place: place,
            prize: prize,
          ),
      ],
    );

TournamentFinish _genFinish(String id, int place, int prize) =>
    TournamentFinish(
      profileId: id,
      name: id,
      place: place,
      prize: prize,
      generated: true,
    );

void main() {
  _crownTests();
  test('ROI is measured against money in, not events played', () {
    // Two $100 events, one 500 cash: 200 in, 500 out, +150%.
    final rows = CareerRow.from([
      _ev(100, [('P1', 1, 500, true), ('P2', 2, 0, false)]),
      _ev(100, [('P2', 1, 500, false), ('P1', 2, 0, true)]),
    ]);
    final p1 = rows.firstWhere((r) => r.profileId == 'P1');
    expect(p1.played, 2);
    expect(p1.cashes, 1);
    expect(p1.cashRate, 50);
    expect(p1.buyIns, 200);
    expect(p1.won, 500);
    expect(p1.net, 300);
    expect(p1.roi, 150);
    expect(p1.bestPlace, 1);
    expect(p1.facedYou, 2, reason: 'both events shared a table');
  });

  test('accumulates by profile id, not by the generated name', () {
    // FieldBuilder renames duplicates, so names are not stable across events.
    final rows = CareerRow.from([
      _ev(100, [('P1', 1, 200, false)]),
      _ev(100, [('P1', 3, 0, false)]),
    ]);
    expect(rows, hasLength(1));
    expect(rows.first.played, 2);
  });

  test('a losing personality reports a negative ROI', () {
    final rows = CareerRow.from([
      _ev(1000, [('P9', 40, 0, false)]),
    ]);
    expect(rows.first.roi, -100);
    expect(rows.first.net, -1000);
  });

  test('a tie on ROI is broken alphabetically by last name, then first', () {
    // Same buy-in, same prize, same place -> identical ROI for all three.
    final rows = CareerRow.from([
      _evNamed(100, [
        ('a', 'Bo Reg', 2, 50),
        ('b', 'Al Pro', 2, 50),
        ('c', 'Ann Reg', 2, 50),
      ]),
    ]);
    expect(rows.map((r) => r.name).toList(), ['Al Pro', 'Ann Reg', 'Bo Reg']);
  });

  test('generated field-filler is ignored entirely, not just deduped', () {
    // A big field's auto-filled seats reuse a small template pool by design
    // (FieldBuilder keeps the same id so a template plays identically
    // wherever it's seated), so the same profileId can appear at hundreds of
    // seats in one event. Rather than count that as one appearance, these
    // don't have a meaningful individual career at all — skip them outright.
    final rows = CareerRow.from([
      TournamentResult(
        timestampMs: 1,
        structureName: 'Turbo',
        buyIn: 100,
        entrants: 4,
        finishes: [
          const TournamentFinish(
            profileId: 'P1',
            name: 'P1',
            place: 4,
            prize: 0,
          ),
          _genFinish('Nit', 1, 500),
          _genFinish('Nit', 2, 0),
          _genFinish('Nit', 3, 0),
        ],
      ),
    ]);
    expect(rows, hasLength(1));
    expect(rows.single.profileId, 'P1');
  });
}

void _crownTests() {
  group('WinDecorations crowns', () {
    test('a Super High Roller win earns a crown; a cheaper one does not', () {
      final deco = WinDecorations.fromResults([
        _ev(100000, [('P1', 1, 5000000, true), ('P2', 2, 2000000, true)]),
        _ev(1000, [('P2', 1, 50000, true), ('P3', 2, 20000, true)]),
      ]);
      expect(deco['P1']?.crowns, 1);
      expect(
        deco['P2']?.crowns ?? 0,
        0,
        reason: 'a \$1,000 win is not a crown',
      );
      expect(deco.containsKey('P3'), isFalse);
    });

    test('only first place wears it, and crowns accumulate', () {
      final deco = WinDecorations.fromResults([
        _ev(100000, [('P1', 1, 1, true), ('P2', 2, 1, true)]),
        _ev(100000, [('P1', 1, 1, true), ('P2', 2, 1, true)]),
      ]);
      expect(deco['P1']?.crowns, 2);
      expect(deco['P2'], isNull);
      expect(deco['P1']!.isEmpty, isFalse);
    });
  });
}
