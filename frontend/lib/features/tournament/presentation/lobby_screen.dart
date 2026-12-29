import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:monte/core/di/game_providers.dart';
import 'package:monte/core/presentation/widgets/career_icon.dart';
import 'package:monte/core/presentation/widgets/table_loading_view.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/engine/game_type.dart';
import 'package:monte/core/util/format.dart';
import 'package:monte/features/tournament/domain/field_builder.dart';
import 'package:monte/features/tournament/domain/player_search.dart';
import 'package:monte/features/tournament/domain/tournament_preset.dart';
import 'package:monte/features/tournament/presentation/favorites_controller.dart';
import 'package:monte/features/tournament/domain/tournament_structure.dart';
import 'package:monte/features/tournament/presentation/career_screen.dart';
import 'package:monte/features/tournament/presentation/tournament_screen.dart';
import 'package:monte/features/tournament/presentation/widgets/lobby_widgets.dart';
import 'package:monte/features/tournament/presentation/widgets/saved_tournaments_dialog.dart';
import 'package:monte/features/eval_history/presentation/eval_history_provider.dart';

/// Tournament lobby: pick a structure, size and buy-in, choose which
/// personalities play, and let the rest of the field auto-fill with a mix of
/// reg-like and pro-like players.
///
/// Field composition itself lives in [FieldBuilder] (domain) — this screen only
/// collects the choices and hands them over.
class LobbyScreen extends ConsumerStatefulWidget {
  const LobbyScreen({super.key, this.humanName = 'You'});

  final String humanName;

  @override
  ConsumerState<LobbyScreen> createState() => _LobbyScreenState();
}

class _LobbyScreenState extends ConsumerState<LobbyScreen> {
  // 1,700 is the current WSOP Circuit Main Event buy-in.
  static const _buyIns = FieldBuilder.lobbyBuyIns;

  /// Share of the field that is recreational, in percent. `null` is Auto: the
  /// mix the buy-in implies, and the default. Anything else is the owner's
  /// choice, still capped by the event (see [FieldBuilder.maxAmateurShare]).
  static const _amateurChoices = <int?>[null, 0, 10, 25, 50, 75, 90, 100];

  /// Seats per table. 0 means "let the field decide" — the previous behaviour,
  /// and still the right default for a large event. The rest are the formats
  /// real tournaments are actually dealt at.
  static const _tableSizes = [0, 2, 6, 9, 10];

  late final FieldBuilder _builder = FieldBuilder(humanName: widget.humanName);

  final _search = TextEditingController();
  final _scroll = ScrollController();

  /// Measures the settings block, which is where the player list starts.
  final _settingsKey = GlobalKey();

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  static const _kPreset = 'lobby_preset';
  static const _kFieldSize = 'lobby_field_size';
  static const _kBuyIn = 'lobby_buy_in';
  static const _kTableSizeChoice = 'lobby_table_size_choice';
  static const _kLevelMinutes = 'lobby_level_minutes';
  static const _kGameFormat = 'lobby_game_format';
  static const _kAmateurPct = 'lobby_amateur_pct'; // -1 (or unset) = Auto

  TournamentPreset _preset = TournamentPreset.turbo;
  int _fieldSize = 9;
  int _buyIn = 100;
  int? _amateurPct; // null = Auto (scaled to the buy-in)
  int _tableSizeChoice = 0; // 0 = auto
  int _levelMinutes = TournamentPreset.defaultLevelMinutes;
  GameFormat _gameFormat = GameFormat.holdem;

  /// Profile ids the owner explicitly added. Defaults to everyone — the usual
  /// intent is to play the full cast.
  late final Set<String> _selected = {for (final p in _builder.all) p.id};

  @override
  void initState() {
    super.initState();
    _loadLastChoices();
  }

  /// Restores structure/field size/buy-in/table size from the last time the
  /// lobby was used, so registering for another tournament doesn't mean
  /// re-picking the same options every time.
  Future<void> _loadLastChoices() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _preset = _enumByName(
        TournamentPreset.values,
        prefs.getString(_kPreset),
        _preset,
      );
      _fieldSize = prefs.getInt(_kFieldSize) ?? _fieldSize;
      if (!TournamentPreset.lobbyFieldSizes.contains(_fieldSize)) {
        _fieldSize = 9;
      }
      _buyIn = prefs.getInt(_kBuyIn) ?? _buyIn;
      if (!_buyIns.contains(_buyIn)) _buyIn = 100;
      final savedPct = prefs.getInt(_kAmateurPct);
      _amateurPct = _amateurChoices.contains(savedPct) ? savedPct : null;
      _tableSizeChoice = prefs.getInt(_kTableSizeChoice) ?? _tableSizeChoice;
      if (!_tableSizes.contains(_tableSizeChoice)) _tableSizeChoice = 0;
      _levelMinutes = prefs.getInt(_kLevelMinutes) ?? _levelMinutes;
      if (!TournamentPreset.lobbyLevelMinutes.contains(_levelMinutes)) {
        _levelMinutes = TournamentPreset.defaultLevelMinutes;
      }
      _gameFormat = _enumByName(
        GameFormat.values,
        prefs.getString(_kGameFormat),
        _gameFormat,
      );
    });
  }

  Future<void> _persistChoices() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPreset, _preset.name);
    await prefs.setInt(_kFieldSize, _fieldSize);
    await prefs.setInt(_kBuyIn, _buyIn);
    await prefs.setInt(_kAmateurPct, _amateurPct ?? -1);
    await prefs.setInt(_kTableSizeChoice, _tableSizeChoice);
    await prefs.setInt(_kLevelMinutes, _levelMinutes);
    await prefs.setString(_kGameFormat, _gameFormat.name);
  }

  static T _enumByName<T extends Enum>(
    List<T> values,
    String? name,
    T fallback,
  ) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return fallback;
  }

  int get _entrants => _builder.entrantsFor(fieldSize: _fieldSize);

  /// Seats per table: the explicit choice, or the field-derived default.
  ///
  /// Capped at the number of entrants, since a 10-max table cannot be dealt to
  /// six people — picking heads-up for a 180-runner field is legitimate, but
  /// picking 10-max for a six-handed one is not.
  int get _tableSize => _tableSizeChoice == 0
      ? _builder.tableSizeFor(_entrants)
      : _tableSizeChoice.clamp(2, _entrants);

  /// How many players the lobby is putting forward: everyone ticked, plus the
  /// favorites, who join whether ticked or not.
  int get _added => {
    ..._selected,
    for (final id in ref.watch(favoritesControllerProvider).value ?? const {})
      if (_builder.byId(id) != null) id,
  }.length;

  void _setSelected(String id, bool on) => setState(() {
    if (on) {
      _selected.add(id);
    } else {
      _selected.remove(id);
    }
  });

  /// Offers to wipe the accumulated reads before dealing in.
  ///
  /// The exploitative pros act on persistent per-opponent stats, so a field that
  /// remembers how you played last month is playing against a player who may no
  /// longer exist — and after any change to how you play, those reads describe a
  /// game that is over. Asking here beats relying on the player to remember a
  /// button buried in settings.
  Future<void> _offerWipe() async {
    final svc = ref.read(opponentStatsServiceProvider);
    if (svc == null) return;
    final wipe = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear opponent reads?'),
        content: const Text(
          'The pros in this field remember how you have played and will exploit '
          'it. Clearing gives you a fresh table where nobody has a book on you.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep reads'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear and play'),
          ),
        ],
      ),
    );
    if (wipe ?? false) await svc.wipe();
  }

  /// Opens the saved-tournaments browser and, if the player picks one,
  /// pushes straight into it — this is the only way to resume a save now
  /// that in-tournament icons for it are gone, since getting to a save used
  /// to require starting a fresh tournament first just to reach the button.
  Future<void> _openSaves() async {
    final chosen = await SavedTournamentsDialog.show(
      context,
      ref.read(tournamentSaveStoreProvider),
    );
    if (chosen == null || !mounted) return;
    final structure = chosen.structure;
    if (structure == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'That save uses an unknown blind structure '
            '("${chosen.structureName}") and cannot be loaded.',
          ),
        ),
      );
      return;
    }
    // Refuse a save whose tournament already ran to completion — normally
    // `_recordCareer` deletes a save the moment its event finishes, but a
    // save taken *after* that (unlikely, but not impossible) or one that
    // predates this check could still be sitting around. Loading it would
    // let the same deep run be replayed for a second shot at the same
    // prize/career credit.
    if (chosen.tournamentId.isNotEmpty) {
      final results = await ref.read(tournamentResultStoreProvider).loadAll();
      if (!mounted) return;
      final alreadyFinished = results.any(
        (r) => r.tournamentId == chosen.tournamentId,
      );
      if (alreadyFinished) {
        await ref.read(tournamentSaveStoreProvider).delete(chosen.id);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'That tournament already finished and cannot be replayed — '
              'the stale save has been removed.',
            ),
          ),
        );
        return;
      }
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TournamentScreen(
          structure: structure,
          field: const [],
          buyIn: chosen.buyIn,
          tableSize: chosen.tableSize,
          humanName: chosen.humanName,
          restore: chosen,
        ),
      ),
    );
  }

  Future<void> _start() async {
    await _offerWipe();
    if (!mounted) return;
    // Building a large field (up to 8,000 entrants) is real synchronous work —
    // push the animated loading screen first so it actually paints a frame
    // before that work runs, instead of freezing on the lobby with no
    // feedback.
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _TournamentBuildingScreen(
          buildField: () => _builder.build(
            selectedIds: _selected,
            entrants: _entrants,
            // The buy-in shapes the field: a $10k Main draws a tougher mix,
            // and everyone in it plays tighter and harder than for $100.
            buyIn: _eventBuyIn,
            allowsRebuys: _preset.structure.allowsRebuys,
            amateurShare: _amateurPct == null ? null : _amateurPct! / 100,
            favoriteIds:
                ref.read(favoritesControllerProvider).value ?? const {},
          ),
          structure: _preset.structure
              .withLevelMinutes(_levelMinutes)
              .withGameFormat(_gameFormat),
          buyIn: _eventBuyIn,
          tableSize: _tableSize,
          humanName: widget.humanName,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tournament lobby'),
        leading: IconButton(
          tooltip: 'Back to home',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            tooltip: 'Load a saved tournament',
            icon: const Icon(Icons.folder_open_outlined),
            onPressed: _openSaves,
          ),
          IconButton(
            tooltip: 'Career',
            icon: const CareerIcon(),
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const CareerScreen())),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: _page(context)),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _summary(context),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.emoji_events),
                    label: const Text('Register & play'),
                    onPressed: _start,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The settings and the player list as one scrolling page, with the search
  /// bar staying at the top once the settings have scrolled away.
  Widget _page(BuildContext context) {
    final favorites = ref.watch(favoritesControllerProvider).value ?? const {};
    final query = _search.text;
    List<PlayerProfile> matching(List<PlayerProfile> pool) => [
      for (final p in pool)
        if (matchesPlayerSearch(p, query)) p,
    ];
    final recreational = matching(_builder.recreational);
    final pros = matching(_builder.pros);

    return Scrollbar(
      controller: _scroll,
      thumbVisibility: true,
      interactive: true,
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverToBoxAdapter(
            child: KeyedSubtree(key: _settingsKey, child: _settings(context)),
          ),
          PinnedHeaderSliver(child: _playersHeader(context)),
          if (recreational.isEmpty && pros.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text('No players match "${query.trim()}".'),
              ),
            ),
          ..._section('Recreational', recreational, favorites),
          ..._section('Pros', pros, favorites),
        ],
      ),
    );
  }

  List<Widget> _section(
    String title,
    List<PlayerProfile> players,
    Set<String> favorites,
  ) => [
    if (players.isNotEmpty) ...[
      SliverToBoxAdapter(
        child: LobbySectionHeader('$title (${players.length})'),
      ),
      SliverList.builder(
        itemCount: players.length,
        itemBuilder: (_, i) => _tile(players[i], favorites),
      ),
    ],
  ];

  Widget _settings(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LobbyChoiceRow<TournamentPreset>(
          title: 'Structure',
          options: TournamentPreset.values,
          selected: _preset,
          labelOf: (p) => p.label,
          onSelect: (v) {
            setState(() => _preset = v);
            _persistChoices();
          },
        ),
        const SizedBox(height: 12),
        LobbyChoiceRow<int>(
          title: 'Field size',
          options: TournamentPreset.lobbyFieldSizes,
          selected: _fieldSize,
          labelOf: formatChips,
          onSelect: (v) {
            setState(() => _fieldSize = v);
            _persistChoices();
          },
        ),
        const SizedBox(height: 12),
        LobbyChoiceRow<int>(
          title: 'Buy-in',
          // A titled event is offered at its own price only.
          options: _preset.buyIn == null ? _buyIns : [_eventBuyIn],
          selected: _eventBuyIn,
          labelOf: (b) => b == FieldBuilder.superHighRollerBuyIn
              ? '\$${formatChips(b)} · WSOP Super High Roller'
              : '\$${formatChips(b)}',
          onSelect: (v) {
            if (_preset.buyIn != null) return;
            setState(() => _buyIn = v);
            _persistChoices();
          },
        ),
        const SizedBox(height: 12),
        LobbyChoiceRow<int?>(
          title: 'Amateurs in the field',
          options: _amateurChoices,
          selected: _amateurPct,
          labelOf: (pct) => pct == null ? 'Auto' : '$pct%',
          onSelect: (v) {
            setState(() => _amateurPct = v);
            _persistChoices();
          },
        ),
        const SizedBox(height: 12),
        LobbyChoiceRow<int>(
          title: 'Seats per table',
          options: _tableSizes,
          selected: _tableSizeChoice,
          labelOf: (n) => switch (n) {
            0 => 'Auto',
            // Deliberately not "heads-up": a heads-up tournament is a
            // seeded bracket of one-on-one matches with fresh stacks each
            // round, not an MTT whose tables happen to seat two. Calling it
            // that would promise a format this does not implement.
            2 => '2-handed',
            _ => '$n-max',
          },
          onSelect: (v) {
            setState(() => _tableSizeChoice = v);
            _persistChoices();
          },
        ),
        const SizedBox(height: 12),
        LobbyChoiceRow<int>(
          title: 'Level length',
          options: TournamentPreset.lobbyLevelMinutes,
          selected: _levelMinutes,
          labelOf: (m) => '$m min',
          onSelect: (v) {
            setState(() => _levelMinutes = v);
            _persistChoices();
          },
        ),
        const SizedBox(height: 12),
        LobbyChoiceRow<GameFormat>(
          title: 'Game',
          options: GameFormat.values,
          selected: _gameFormat,
          labelOf: (f) => f.label,
          onSelect: (v) {
            setState(() => _gameFormat = v);
            _persistChoices();
          },
        ),
      ],
    ),
  );

  Widget _playersHeader(BuildContext context) => Material(
    // Opaque, so rows don't show through while it is pinned.
    color: Theme.of(context).scaffoldBackgroundColor,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        children: [
          Row(
            children: [
              const LobbyLabel('Players'),
              const Spacer(),
              Text(
                _added > _entrants - 1
                    ? '$_added added · ${_entrants - 1} drawn at random'
                    : '$_added added · '
                          '${_entrants - 1 - _added} auto-filled',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              TextButton(
                onPressed: () => setState(
                  () => _selected
                    ..clear()
                    ..addAll(_builder.all.map((p) => p.id)),
                ),
                child: const Text('Select all'),
              ),
              if (_selected.isNotEmpty)
                TextButton(
                  onPressed: () => setState(_selected.clear),
                  child: const Text('Clear'),
                ),
            ],
          ),
          TextField(
            controller: _search,
            onChanged: (_) => _onSearchChanged(),
            decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              prefixIcon: const Icon(Icons.search),
              hintText: 'Search by name or style',
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _search.clear();
                        _onSearchChanged();
                      },
                    ),
            ),
          ),
        ],
      ),
    ),
  );

  /// Refilters, and if the page was scrolled down into the list, returns to the
  /// top of it so the first matches are in view under the search bar.
  void _onSearchChanged() {
    final listTop = _settingsKey.currentContext?.size?.height;
    if (listTop != null && _scroll.hasClients && _scroll.offset > listTop) {
      _scroll.jumpTo(listTop);
    }
    setState(() {});
  }

  Widget _tile(PlayerProfile profile, Set<String> favorites) => LobbyPlayerTile(
    profile: profile,
    selected: _selected.contains(profile.id),
    onChanged: (on) => _setSelected(profile.id, on),
    favorite: favorites.contains(profile.id),
    onFavoriteChanged: (on) => ref
        .read(favoritesControllerProvider.notifier)
        .setFavorite(profile.id, on),
  );

  /// The event's fixed price, or the player's choice where it has none. The
  /// choice is kept while a titled event is selected.
  int get _eventBuyIn => _preset.buyInFor(_buyIn);

  /// What the field will actually be, after Auto and the event's cap.
  double get _effectiveAmateurShare => FieldBuilder.amateurShareFor(
    buyIn: _eventBuyIn,
    allowsRebuys: _preset.structure.allowsRebuys,
    requested: _amateurPct == null ? null : _amateurPct! / 100,
  );

  Widget _summary(BuildContext context) {
    final s = _preset.structure;
    final startingBb = (s.startingStack / s.levels.first.bigBlind).round();
    final paidApprox = _entrants <= 9 ? 3 : (_entrants * 0.15).round();
    return Text(
      '${_preset.label} · $_entrants runners · '
      '${_tableSize == 2 ? "2-handed" : "$_tableSize-max"} · '
      'start ${s.startingStack} ($startingBb BB) · '
      'pool \$${_eventBuyIn * _entrants} · top ~$paidApprox paid · '
      '~${(_effectiveAmateurShare * 100).round()}% amateurs',
      style: Theme.of(context).textTheme.bodySmall,
    );
  }
}

/// Shows the animated loading view for one frame, then runs [buildField]
/// (potentially expensive for a large field) and replaces itself with the
/// dealt [TournamentScreen] — so the field build never freezes the lobby with
/// no feedback.
class _TournamentBuildingScreen extends StatefulWidget {
  const _TournamentBuildingScreen({
    required this.buildField,
    required this.structure,
    required this.buyIn,
    required this.tableSize,
    required this.humanName,
  });

  final List<PlayerProfile> Function() buildField;
  final TournamentStructure structure;
  final int buyIn;
  final int tableSize;
  final String humanName;

  @override
  State<_TournamentBuildingScreen> createState() =>
      _TournamentBuildingScreenState();
}

class _TournamentBuildingScreenState extends State<_TournamentBuildingScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final field = widget.buildField();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => TournamentScreen(
            structure: widget.structure,
            field: field,
            buyIn: widget.buyIn,
            tableSize: widget.tableSize,
            humanName: widget.humanName,
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) => const TableLoadingView(
    messages: [
      'Building the field…',
      'Seating players…',
      'Collecting buy-ins…',
      'Shuffling the deck…',
    ],
  );
}
