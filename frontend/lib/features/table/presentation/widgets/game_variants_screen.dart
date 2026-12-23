import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:monte/core/domain/game/game_variant_settings.dart';
import 'package:monte/core/theme/app_theme.dart';
import 'package:monte/features/settings/domain/game_settings.dart';
import 'package:monte/features/settings/presentation/settings_controller.dart';

/// Full-screen editor for the cash table's house-rule variants: bomb pots,
/// straddles, the 7-2 bounty, and the stand-up side game. Opened from a
/// button on the table itself (not buried in general Settings), since these
/// are table rules the player dials in per session.
///
/// [currentSeats] (stable identity -> display name — 'human', or a named
/// bot's catalog profile id; seats with no trackable identity are omitted)
/// seeds the stand-up participant picker — passed in rather than read live
/// so the dialog shows a stable list for the duration of the edit even if
/// seats change under it.
class GameVariantsScreen extends ConsumerStatefulWidget {
  const GameVariantsScreen({super.key, required this.currentSeats});

  final Map<String, String> currentSeats;

  @override
  ConsumerState<GameVariantsScreen> createState() => _GameVariantsScreenState();
}

class _GameVariantsScreenState extends ConsumerState<GameVariantsScreen> {
  late GameVariantSettings _draft;

  @override
  void initState() {
    super.initState();
    _draft =
        (ref.read(settingsControllerProvider).value ?? const GameSettings())
            .variants;
  }

  void _save() {
    final settings =
        ref.read(settingsControllerProvider).value ?? const GameSettings();
    // Drop any stand-up participant that isn't a currently-seated identity
    // before persisting. A replaced seat's old identity has no checkbox to
    // ever uncheck it with (the list below only shows *current* seats), so
    // without this every reseat over a long session left one more stale
    // identity stuck in the saved set for good — the total could climb well
    // past the actual seat count ("11 of 19 still on the hook" on a
    // 10-handed table).
    final cleanedStandUp = _draft.standUp.copyWith(
      participantIds: _draft.standUp.participantIds.intersection(
        widget.currentSeats.keys.toSet(),
      ),
    );
    ref
        .read(settingsControllerProvider.notifier)
        .save(
          settings.copyWith(variants: _draft.copyWith(standUp: cleanedStandUp)),
        );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Game Variants'),
        backgroundColor: AppTheme.surface,
        automaticallyImplyLeading: false,
        leading: IconButton(
          tooltip: 'Cancel',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'House rules for this table, same idea as a home '
                        'game deciding its own quirks before the cards go '
                        'out. All off by default.',
                        style: TextStyle(color: Colors.white60, fontSize: 13),
                      ),
                      const SizedBox(height: 24),
                      _bombPotSection(),
                      const Divider(color: Colors.white12, height: 48),
                      _straddleSection(),
                      const Divider(color: Colors.white12, height: 48),
                      _sevenDeuceSection(),
                      const Divider(color: Colors.white12, height: 48),
                      _standUpSection(),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: _save,
                        child: const Text('Save'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- Bomb pot --------------------------------------------------------

  Widget _bombPotSection() {
    final bp = _draft.bombPot;
    return _Section(
      title: 'Bomb pots',
      subtitle:
          'Everyone antes a fixed amount and the betting starts on '
          'the flop — no preflop round at all.',
      enabled: bp.enabled,
      onChanged: (v) => setState(
        () => _draft = _draft.copyWith(bombPot: bp.copyWith(enabled: v)),
      ),
      children: [
        _Question(
          label: 'What triggers one?',
          child: DropdownButton<BombPotTrigger>(
            value: bp.trigger,
            dropdownColor: AppTheme.surface,
            isExpanded: true,
            items: [
              for (final t in BombPotTrigger.values)
                DropdownMenuItem(value: t, child: Text(t.label)),
            ],
            onChanged: (t) => setState(
              () => _draft = _draft.copyWith(bombPot: bp.copyWith(trigger: t)),
            ),
          ),
        ),
        if (bp.trigger == BombPotTrigger.everyNHands)
          _Question(
            label: 'Every how many hands? (currently ${bp.everyNHands})',
            child: Slider(
              value: bp.everyNHands.toDouble(),
              min: 2,
              max: 30,
              divisions: 28,
              label: '${bp.everyNHands}',
              onChanged: (v) => setState(
                () => _draft = _draft.copyWith(
                  bombPot: bp.copyWith(everyNHands: v.round()),
                ),
              ),
            ),
          ),
        if (bp.trigger == BombPotTrigger.randomChance)
          _Question(
            label:
                'Chance per hand? '
                '(currently ${(bp.chancePerHand * 100).round()}%)',
            child: Slider(
              value: bp.chancePerHand,
              min: 0.02,
              max: 0.30,
              divisions: 28,
              label: '${(bp.chancePerHand * 100).round()}%',
              onChanged: (v) => setState(
                () => _draft = _draft.copyWith(
                  bombPot: bp.copyWith(chancePerHand: v),
                ),
              ),
            ),
          ),
        _Question(
          label:
              'Ante size, as a multiple of the big blind '
              '(currently ${bp.anteMultiplier}x)',
          child: Slider(
            value: bp.anteMultiplier.toDouble(),
            min: 2,
            max: 30,
            divisions: 28,
            label: '${bp.anteMultiplier}x',
            onChanged: (v) => setState(
              () => _draft = _draft.copyWith(
                bombPot: bp.copyWith(anteMultiplier: v.round()),
              ),
            ),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Double board'),
          subtitle: const Text(
            'Run two boards for a bigger swing (not yet simulated — single '
            'board for now regardless of this toggle).',
            style: TextStyle(color: Colors.white38, fontSize: 11),
          ),
          value: bp.doubleBoard,
          onChanged: (v) => setState(
            () =>
                _draft = _draft.copyWith(bombPot: bp.copyWith(doubleBoard: v)),
          ),
        ),
      ],
    );
  }

  // ---- Straddle ----------------------------------------------------------

  Widget _straddleSection() {
    final st = _draft.straddle;
    return _Section(
      title: 'Straddles',
      subtitle:
          'The seat left of the big blind can post an extra forced '
          'bet before the deal, which buys them last action preflop '
          "instead of the big blind. You'll get a checkbox at the table "
          "to declare it the hand before you're in that seat; bots "
          'volunteer on their own, more often the looser they play.',
      enabled: st.enabled,
      onChanged: (v) => setState(
        () => _draft = _draft.copyWith(straddle: st.copyWith(enabled: v)),
      ),
      children: [
        _Question(
          label:
              'Straddle size, as a multiple of the big blind '
              '(currently ${st.amountMultiplier}x)',
          child: Slider(
            value: st.amountMultiplier.toDouble(),
            min: 2,
            max: 10,
            divisions: 8,
            label: '${st.amountMultiplier}x',
            onChanged: (v) => setState(
              () => _draft = _draft.copyWith(
                straddle: st.copyWith(amountMultiplier: v.round()),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ---- 7-2 game ------------------------------------------------------

  Widget _sevenDeuceSection() {
    final sd = _draft.sevenDeuce;
    return _Section(
      title: 'The 7-2 game ("the Hammer")',
      subtitle:
          'Show down a winning hand holding 7-2 offsuit — the worst '
          'hand in hold\'em — and collect a bounty from everyone else at '
          'the table. Never fires on a bomb pot (everyone sees the flop '
          'there regardless of their cards).',
      enabled: sd.enabled,
      onChanged: (v) => setState(
        () => _draft = _draft.copyWith(sevenDeuce: sd.copyWith(enabled: v)),
      ),
      children: [
        _Question(
          label:
              'Bounty paid by *each* other player, as a multiple of the '
              'big blind (currently ${sd.bountyMultiplier}x)',
          child: Slider(
            value: sd.bountyMultiplier.toDouble(),
            min: 1,
            max: 10,
            divisions: 9,
            label: '${sd.bountyMultiplier}x',
            onChanged: (v) => setState(
              () => _draft = _draft.copyWith(
                sevenDeuce: sd.copyWith(bountyMultiplier: v.round()),
              ),
            ),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('River only'),
          subtitle: const Text(
            'Only pays if the hand actually saw a real river betting round '
            '— not if it was already decided by an earlier all-in and the '
            'river just ran out automatically.',
            style: TextStyle(color: Colors.white38, fontSize: 11),
          ),
          value: sd.riverOnly,
          onChanged: (v) => setState(
            () =>
                _draft = _draft.copyWith(sevenDeuce: sd.copyWith(riverOnly: v)),
          ),
        ),
      ],
    );
  }

  // ---- Stand-up ------------------------------------------------------

  Widget _standUpSection() {
    final su = _draft.standUp;
    return _Section(
      title: 'The stand-up game',
      subtitle:
          'A side wager among players you pick: everyone\'s "on the '
          'hook" for a buy-in until they win a single hand — busting '
          'doesn\'t get you off it. Bust without ever rebuying and winning '
          'one, and you still owe when the game ends; rebuy and you keep '
          'your chance.',
      enabled: su.enabled,
      onChanged: (v) => setState(
        () => _draft = _draft.copyWith(standUp: su.copyWith(enabled: v)),
      ),
      children: [
        _Question(
          label:
              'Buy-in per player, as a multiple of the big blind '
              '(currently ${su.buyInMultiplier}x)',
          child: Slider(
            value: su.buyInMultiplier.toDouble(),
            min: 5,
            max: 100,
            divisions: 19,
            label: '${su.buyInMultiplier}x',
            onChanged: (v) => setState(
              () => _draft = _draft.copyWith(
                standUp: su.copyWith(buyInMultiplier: v.round()),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        const Text('Who\'s in?', style: TextStyle(color: Colors.white70)),
        const SizedBox(height: 4),
        for (final entry in widget.currentSeats.entries)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(entry.value),
            value: su.participantIds.contains(entry.key),
            onChanged: (v) => setState(() {
              final ids = {...su.participantIds};
              if (v ?? false) {
                ids.add(entry.key);
              } else {
                ids.remove(entry.key);
              }
              _draft = _draft.copyWith(
                standUp: su.copyWith(participantIds: ids),
              );
            }),
          ),
        if (su.participantIds.length < 2)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Pick at least two players for the side bet to mean anything.',
              style: TextStyle(color: Colors.orangeAccent, fontSize: 11),
            ),
          ),
      ],
    );
  }
}

/// One variant's enable switch + title/subtitle, with its sub-questions only
/// shown once enabled — the same title/subtitle/control rhythm the general
/// Settings screen uses, so this doesn't feel like a different app.
class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.subtitle,
    required this.enabled,
    required this.onChanged,
    required this.children,
  });

  final String title;
  final String subtitle;
  final bool enabled;
  final ValueChanged<bool> onChanged;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            subtitle,
            style: const TextStyle(color: Colors.white60, fontSize: 13),
          ),
          value: enabled,
          onChanged: onChanged,
        ),
        if (enabled) ...[const SizedBox(height: 8), ...children],
      ],
    );
  }
}

/// One dial-in question under an enabled variant.
class _Question extends StatelessWidget {
  const _Question({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          child,
        ],
      ),
    );
  }
}
