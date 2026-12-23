import 'package:material_ui/material_ui.dart';
import 'package:monte/features/eval_history/presentation/eval_history_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:monte/core/domain/ai/bot_spec.dart';
import 'package:monte/core/domain/ai/decider_factory.dart';
import 'package:monte/core/di/game_providers.dart';
import 'package:monte/core/presentation/bot_lineup_editor.dart';
import 'package:monte/core/presentation/new_game_dialog.dart';
import 'package:monte/core/theme/app_theme.dart';
import 'package:monte/features/settings/domain/game_settings.dart';
import 'package:monte/features/settings/domain/play_pace.dart';
import 'package:monte/features/settings/presentation/settings_controller.dart';

/// Lets the player choose the table size and display units, writing changes
/// through the [settingsControllerProvider] (which persists them).
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late int _count;
  late bool _showBigBlinds;
  late bool _showBehavior;
  late bool _allBots;
  late List<BotSpec> _specs;
  late PlayPace _playPace;
  late bool _animateCardDeal;
  late bool _allowRabbitHunt;
  late GameSettings _initial;
  final _sbController = TextEditingController();
  final _bbController = TextEditingController();
  final _stackController = TextEditingController();
  final _nameController = TextEditingController();
  late String _initialName;

  @override
  void initState() {
    super.initState();
    final settings =
        ref.read(settingsControllerProvider).value ?? const GameSettings();
    _initial = settings;
    _initialName = ref.read(playerNameProvider);
    // The placeholder defaults read like a prompt, not a name — start the
    // field blank rather than showing "Player"/"You" as if it were chosen.
    _nameController.text = (_initialName == 'Player' || _initialName == 'You')
        ? ''
        : _initialName;
    _count = settings.playerCount;
    _showBigBlinds = settings.showBigBlinds;
    _showBehavior = settings.showBehavior;
    _allBots = settings.allBots;
    _specs = settings.seatBotsFor(settings.botSeatCount);
    _playPace = settings.playPace;
    _animateCardDeal = settings.animateCardDeal;
    _allowRabbitHunt = settings.allowRabbitHunt;
    _sbController.text = '${settings.smallBlind}';
    _bbController.text = '${settings.bigBlind}';
    _stackController.text = '${settings.startingStack}';
  }

  /// The number of bot seats for the current draft (human takes one unless
  /// all-bots).
  int get _botSeatCount => _allBots ? _count : _count - 1;

  /// Pads or truncates the per-seat lineup to match the current bot-seat
  /// count — call inside setState after a change to player count or
  /// all-bots. New seats are a placeholder, profile-less spec for now;
  /// [_fillNewSeatsIfNeeded] is what actually assigns them a personality —
  /// every bot seat has to be a named one (see `BotLineupEditor`'s doc), so
  /// this count-matching step alone would otherwise leave freshly added
  /// seats as generic "stock" bots nobody ever chose.
  void _resizeSpecs() {
    final n = _botSeatCount;
    _specs = [
      for (var i = 0; i < n; i++)
        i < _specs.length
            ? _specs[i]
            : const BotSpec(brain: BotType.personality),
    ];
  }

  /// Prompts for a personality for any seat [_resizeSpecs] just added (or
  /// left over from before every bot seat had to be a named one) — the same
  /// picker the New Game dialog uses. Keeping the auto-assigned defaults is
  /// the fallback on Cancel, not a silent no-op: a seat without a profile
  /// can't take part in opponent reads or any of the cash-table variants.
  Future<void> _fillNewSeatsIfNeeded() async {
    if (_specs.every((s) => s.isProfile)) return;
    final chosen = await showNewGameDialog(
      context,
      seatNames: [for (var i = 0; i < _specs.length; i++) 'Bot ${i + 1}'],
      initial: _specs,
      title: 'Fill the new seats',
      explainer:
          'Every bot seat needs a named personality — pick one for '
          'each seat you just added.',
      confirmLabel: 'Confirm',
      askGameFormat: false,
    );
    if (!mounted) return;
    setState(
      () => _specs = chosen?.specs ?? BotLineupEditor.ensureProfiles(_specs),
    );
  }

  @override
  void dispose() {
    _sbController.dispose();
    _bbController.dispose();
    _stackController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  String get _countLabel {
    if (_count == 2) return 'Heads-up';
    if (_count == GameSettings.maxPlayers) return 'Full table';
    return '$_count players';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Table Settings'),
        backgroundColor: AppTheme.surface,
        // The default swipe-back gesture is still off — changes are a draft
        // until Cancel/Apply, and a gesture shouldn't silently discard a
        // toggle. The explicit button below is the same "discard and leave"
        // as Cancel, just reachable the same way every other screen's back
        // arrow is.
        automaticallyImplyLeading: false,
        leading: IconButton(
          tooltip: 'Back to home',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Player',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'What the bots and hand history call you. Changing it '
                        'wipes accumulated opponent reads — they were built '
                        'reading someone else.',
                        style: TextStyle(color: Colors.white60),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _nameController,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          labelText: 'Your name',
                          hintText: 'e.g. Alex',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        activeThumbColor: AppTheme.gold,
                        value: _allBots,
                        onChanged: (v) {
                          setState(() {
                            _allBots = v;
                            _resizeSpecs();
                          });
                          _fillNewSeatsIfNeeded();
                        },
                        title: const Text('Play as bot'),
                        subtitle: const Text(
                          'Your seat keeps your name but is piloted by a bot — '
                          'watch hands play out, or batch-simulate from Analytics.',
                          style: TextStyle(color: Colors.white54),
                        ),
                      ),
                      const SizedBox(height: 28),
                      const Divider(color: Colors.white12),
                      const SizedBox(height: 12),
                      const Text(
                        'Number of players',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'You plus the rest of the seats filled by bots.',
                        style: TextStyle(color: Colors.white60),
                      ),
                      const SizedBox(height: 24),
                      Center(
                        child: Column(
                          children: [
                            Text(
                              '$_count',
                              style: const TextStyle(
                                fontSize: 64,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.gold,
                                height: 1,
                              ),
                            ),
                            Text(
                              _countLabel,
                              style: const TextStyle(
                                fontSize: 16,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          activeTrackColor: AppTheme.gold,
                          thumbColor: AppTheme.gold,
                          overlayColor: AppTheme.gold.withValues(alpha: 0.2),
                        ),
                        child: Slider(
                          value: _count.toDouble(),
                          min: GameSettings.minPlayers.toDouble(),
                          max: GameSettings.maxPlayers.toDouble(),
                          divisions:
                              GameSettings.maxPlayers - GameSettings.minPlayers,
                          label: '$_count',
                          onChanged: (v) => setState(() {
                            _count = v.round();
                            _resizeSpecs();
                          }),
                          // Not `onChanged` — that fires on every intermediate
                          // value while dragging, which would pop the fill-
                          // seats dialog mid-drag. Once the player actually
                          // settles on a count is the right moment to ask.
                          onChangeEnd: (_) => _fillNewSeatsIfNeeded(),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Heads-up (2)',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              'Full table (10)',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 28),
                      const Divider(color: Colors.white12),
                      const SizedBox(height: 12),
                      const Text(
                        'Stakes',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Blinds and buy-in (each seat\'s starting stack). Changing '
                        'these starts a new game at the new stake.',
                        style: TextStyle(color: Colors.white60),
                      ),
                      const SizedBox(height: 16),
                      _stakeField('Small blind', _sbController),
                      _stakeField('Big blind', _bbController),
                      _stakeField('Buy-in (starting stack)', _stackController),
                      const SizedBox(height: 28),
                      const Divider(color: Colors.white12),
                      const SizedBox(height: 12),
                      const Text(
                        'Display amounts',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        activeThumbColor: AppTheme.gold,
                        value: _showBigBlinds,
                        onChanged: (v) => setState(() => _showBigBlinds = v),
                        title: Text(
                          _showBigBlinds ? 'Big blinds (BB)' : 'Dollars (\$)',
                        ),
                        subtitle: Text(
                          _showBigBlinds
                              ? 'Stacks and bets shown as multiples of the big blind.'
                              : 'Stacks and bets shown as actual chip amounts.',
                          style: const TextStyle(color: Colors.white54),
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        activeThumbColor: AppTheme.gold,
                        value: _showBehavior,
                        onChanged: (v) => setState(() => _showBehavior = v),
                        title: const Text('Show behavior model on seats'),
                        subtitle: const Text(
                          'Badge each bot with its brain and playing style '
                          '(e.g. "Maniac · MCTS").',
                          style: TextStyle(color: Colors.white54),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Divider(color: Colors.white12),
                      const SizedBox(height: 12),
                      const Text(
                        'Pace of play',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'How long opponents take to act. Slower settings spend the '
                        'extra time searching deeper — not idling.',
                        style: TextStyle(color: Colors.white60),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<PlayPace>(
                        initialValue: _playPace,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final p in PlayPace.values)
                            DropdownMenuItem(
                              value: p,
                              child: Text('${p.label}  ·  ${_paceHint(p)}'),
                            ),
                        ],
                        onChanged: (v) =>
                            setState(() => _playPace = v ?? _playPace),
                      ),
                      const SizedBox(height: 16),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        activeThumbColor: AppTheme.gold,
                        value: _animateCardDeal,
                        onChanged: (v) => setState(() => _animateCardDeal = v),
                        title: const Text('Animate card deal'),
                        subtitle: const Text(
                          'Show cards being dealt with a ~2 second animation.',
                          style: TextStyle(color: Colors.white54),
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        activeThumbColor: AppTheme.gold,
                        value: _allowRabbitHunt,
                        onChanged: (v) => setState(() => _allowRabbitHunt = v),
                        title: const Text('Allow rabbit hunting'),
                        subtitle: const Text(
                          "Lets you check a box during a hand to see the rest "
                          "of the board after folding. Off disables it "
                          "entirely — real learning doesn't happen when every "
                          "fold gets second-guessed against a card nobody "
                          "acted on.",
                          style: TextStyle(color: Colors.white54),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Divider(color: Colors.white12),
                      const SizedBox(height: 12),
                      const Text(
                        'Opponent reads',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      _clearReads(context),
                    ],
                  ),
                ),
              ),
              _footer(context),
            ],
          ),
        ),
      ),
    );
  }

  /// Clears every persisted opponent read.
  ///
  /// Reads are observed statistics — fold-to-c-bet, aggression factor, won-at-
  /// showdown — accumulated across sessions and keyed to a personality's durable
  /// id. When the bots' decision logic changes, everything gathered under the
  /// old behaviour is describing a game that no longer exists, and an
  /// exploitative bot will keep acting on it. Wiping is the honest reset.
  ///
  /// Distinct from Analytics' "Wipe tuning history", which clears the
  /// full-information EvalHand file and in-session memory but leaves the
  /// persisted `opponent_stats.json` untouched — so before this there was no way
  /// to clear it from inside the app at all.
  Widget _clearReads(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Everything the personalities have learned about how each player '
            'plays, kept across sessions. Clear it after changing how the bots '
            'think, or reads gathered under the old behaviour will keep driving '
            'their decisions.',
            style: TextStyle(color: Colors.white54),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => _confirmClearReads(context),
            icon: const Icon(Icons.delete_sweep_outlined, size: 18),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFEF5350),
              side: const BorderSide(color: Color(0x55EF5350)),
            ),
            label: const Text('Clear all opponent reads'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => _confirmClearCareer(context),
            icon: const Icon(Icons.payments_outlined, size: 18),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFEF5350),
              side: const BorderSide(color: Color(0x55EF5350)),
            ),
            label: const Text('Clear career results (won / lost)'),
          ),
        ],
      ),
    ),
  );

  /// Wipes the career record.
  ///
  /// A third wipe, and it clears a third thing: the opponent reads are what the
  /// bots know about you, the tuning history is the hand-by-hand record, and
  /// this is the money. None of them does another's job, which is worth saying
  /// out loud because two of them have been confused before.
  Future<void> _confirmClearCareer(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Clear career results?'),
        content: const Text(
          'Permanently deletes every finished tournament: buy-ins, prizes, '
          'finishing places and ROI, for you and for every personality. Hand '
          'histories and opponent reads are untouched. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFEF5350),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(tournamentResultStoreProvider).wipe();
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Career results cleared')));
  }

  Future<void> _confirmClearReads(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Clear all opponent reads?'),
        content: const Text(
          'Permanently deletes every statistic the personalities have gathered '
          'on you and on each other, across all sessions. They will start '
          'reading players from scratch. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFEF5350),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(opponentStatsServiceProvider)?.wipe();
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Opponent reads cleared')));
  }

  /// A short descriptor of what a pace step means for the player.
  static String _paceHint(PlayPace p) => switch (p) {
    PlayPace.instant => 'no delay, engine speed',
    PlayPace.fast => '~0.4s per decision',
    PlayPace.normal => '~0.7s (default)',
    PlayPace.slow => 'up to 3s, deeper search',
    PlayPace.study => 'up to 10s, deepest search',
  };

  /// A plain numeric text field for a stake amount (blank/invalid falls back to
  /// the loaded value on Apply).
  Widget _stakeField(String label, TextEditingController controller) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  /// Persists a changed player name and wipes accumulated opponent reads —
  /// they were built reading whoever played under the old name. A no-op if
  /// the name field wasn't touched (or was left blank).
  Future<void> _applyNameChange() async {
    final name = _nameController.text.trim();
    if (name.isEmpty || name == _initialName) return;
    await ref.read(opponentStatsServiceProvider)?.wipe();
    ref.read(playerNameProvider.notifier).set(name);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('player_name', name);
  }

  /// A pinned footer so Cancel/Apply are always visible — the settings list can
  /// scroll behind it, but the actions never disappear below the fold.
  Widget _footer(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(28, 12, 28, 16),
    decoration: const BoxDecoration(
      color: AppTheme.surface,
      border: Border(top: BorderSide(color: Colors.white12)),
    ),
    child: Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: () => Navigator.pop(context),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
            ),
            child: const Text('Cancel'),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.gold,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 16),
            ),
            onPressed: () async {
              // Blank/invalid entries keep the loaded value; then coerce into a
              // coherent stake (bb ≥ 1, sb ≤ bb, buy-in ≥ bb).
              final stake = GameSettings.sanitizeStake(
                int.tryParse(_sbController.text) ?? _initial.smallBlind,
                int.tryParse(_bbController.text) ?? _initial.bigBlind,
                int.tryParse(_stackController.text) ?? _initial.startingStack,
              );
              ref
                  .read(settingsControllerProvider.notifier)
                  .save(
                    GameSettings(
                      playerCount: _count,
                      showBigBlinds: _showBigBlinds,
                      showBehavior: _showBehavior,
                      allBots: _allBots,
                      // Global brain/personality are kept only as fallbacks;
                      // the per-seat lineup is the real bot config now.
                      botType: _initial.botType,
                      botPersonality: _initial.botPersonality,
                      smallBlind: stake.smallBlind,
                      bigBlind: stake.bigBlind,
                      startingStack: stake.startingStack,
                      seatBots: _specs,
                      playPace: _playPace,
                      animateCardDeal: _animateCardDeal,
                      allowRabbitHunt: _allowRabbitHunt,
                    ),
                  );
              await _applyNameChange();
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Apply'),
          ),
        ),
      ],
    ),
  );
}
