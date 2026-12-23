import 'package:material_ui/material_ui.dart';

import 'package:monte/core/domain/ai/bot_spec.dart';
import 'package:monte/core/domain/ai/home_game_profiles.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/ai/player_profiles.dart';
import 'package:monte/core/theme/app_theme.dart';
import 'package:monte/core/util/format.dart';

/// A non-null, unselectable value backing dropdown section-header rows, so they
/// never collide with a real selection.
final PlayerProfile _sectionSentinel = const PlayerProfile(
  id: '__section__',
  name: '',
  archetype: '',
  strategicBaseline: StrategicBaseline(
    vpipTarget: 0,
    pfrTarget: 0,
    threeBetFrequency: 0,
    gtoAdherenceWeight: 0,
  ),
  behavioralModifiers: BehavioralModifiers(
    tiltResistance: 0,
    exploitativeWeight: 0,
    riskPremiumCoefficient: 0,
    weightOnOpponentHistory: 0,
  ),
);

/// A per-seat bot lineup editor: one row per seat choosing a named **Pro** or
/// **Home Game** personality.
///
/// Every seat is always a named personality now — there is no "custom" brain
/// + playing-style option any more. A generic bot has no stable identity
/// (nothing like `OpponentStatsService`'s per-opponent reads, or the cash
/// table's stand-up/7-2 variants, can track or pay out a seat that isn't
/// somebody in particular), so letting a seat be "Custom" meant it silently
/// couldn't take part in any of that. [specs] passed in with no profile (old
/// persisted settings from before this change) get a default personality
/// assigned the first time they're shown — see [onChanged]'s doc.
///
/// Stateless — the parent owns [specs] and gets a fresh list via [onChanged]
/// on every edit.
class BotLineupEditor extends StatelessWidget {
  const BotLineupEditor({
    super.key,
    required this.seatNames,
    required this.specs,
    required this.onChanged,
  });

  final List<String> seatNames;
  final List<BotSpec> specs;
  final ValueChanged<List<BotSpec>> onChanged;

  /// Every catalog personality, pros first then home-game, each sorted by
  /// last name — the one list every seat's dropdown and the auto-assignment
  /// fallback both draw from, so they can never disagree about what's
  /// available.
  static List<PlayerProfile> get _catalog => [
    ...[...builtInProfiles]..sort((a, b) => compareByLastName(a.name, b.name)),
    ...[...homeGameProfiles]..sort((a, b) => compareByLastName(a.name, b.name)),
  ];

  /// [specs] with every non-personality entry (old persisted "Custom" seats
  /// from before this editor dropped that option) replaced by the first
  /// catalog personality not already used by a sibling seat. Call this on
  /// whatever list a caller is about to show, before first passing it to
  /// [specs] — the editor itself never silently rewrites what it's given.
  static List<BotSpec> ensureProfiles(List<BotSpec> specs) {
    final used = {
      for (final s in specs)
        if (s.profile != null) s.profile!.id,
    };
    final pool = _catalog;
    var next = 0;
    PlayerProfile pick() {
      while (next < pool.length && used.contains(pool[next].id)) {
        next++;
      }
      final profile = next < pool.length
          ? pool[next]
          : pool[next % pool.length];
      used.add(profile.id);
      return profile;
    }

    return [for (final s in specs) s.isProfile ? s : s.withProfile(pick())];
  }

  void _replace(int i, BotSpec spec) {
    final next = List.of(specs);
    next[i] = spec;
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            SizedBox(width: 80, child: _Head('Seat')),
            Expanded(child: _Head('Personality')),
          ],
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < specs.length; i++) _seatRow(i),
      ],
    );
  }

  Widget _seatRow(int i) {
    final spec = specs[i];
    final name = i < seatNames.length ? seatNames[i] : 'Bot ${i + 1}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          SizedBox(
            width: 80,
            child: Text(
              name,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Expanded(
            child: _ProDropdown(
              value: spec.profile ?? _catalog.first,
              onChanged: (p) => _replace(i, spec.withProfile(p)),
            ),
          ),
        ],
      ),
    );
  }
}

class _Head extends StatelessWidget {
  const _Head(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: const TextStyle(
      color: Colors.white38,
      fontSize: 11,
      letterSpacing: 1.2,
      fontWeight: FontWeight.bold,
    ),
  );
}

class _ProDropdown extends StatelessWidget {
  const _ProDropdown({required this.value, required this.onChanged});

  final PlayerProfile value;
  final ValueChanged<PlayerProfile> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButton<PlayerProfile>(
      value: value,
      isExpanded: true,
      dropdownColor: AppTheme.surface,
      underline: const SizedBox.shrink(),
      borderRadius: BorderRadius.circular(8),
      items: [
        _header('PROS'),
        for (final p in [
          ...builtInProfiles,
        ]..sort((a, b) => compareByLastName(a.name, b.name)))
          DropdownMenuItem<PlayerProfile>(
            value: p,
            child: Text(p.name, style: const TextStyle(fontSize: 14)),
          ),
        _header('HOME GAME'),
        for (final p in [
          ...homeGameProfiles,
        ]..sort((a, b) => compareByLastName(a.name, b.name)))
          DropdownMenuItem<PlayerProfile>(
            value: p,
            child: Text(p.name, style: const TextStyle(fontSize: 14)),
          ),
      ],
      onChanged: (p) => onChanged(p!),
    );
  }

  /// A non-selectable section label. It shares a single sentinel value so it
  /// never collides with a real selection (which would trip
  /// `DropdownButton`'s one-item-per-value assertion).
  static DropdownMenuItem<PlayerProfile> _header(String label) =>
      DropdownMenuItem<PlayerProfile>(
        value: _sectionSentinel,
        enabled: false,
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white38,
            fontSize: 11,
            letterSpacing: 1.2,
            fontWeight: FontWeight.bold,
          ),
        ),
      );
}
