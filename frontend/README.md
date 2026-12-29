# Monte — Flutter client

A client-only Texas Hold'em training app: cash games and multi-table tournaments
against personality bots, played out on-device. Built with **MVVM + Clean
Architecture** (feature-first, Riverpod) so that moving to a Ktor backend later
needs no UI rewrite.

## Run

```bash
flutter pub get
flutter run -d macos     # or -d chrome
flutter analyze
flutter test
```

## Architecture

Each layer has one job: **presentation** (Views + ViewModels), **domain**
(entities + interfaces, pure Dart), **data** (repository impls + sources). Domain
and data have no Flutter or Riverpod imports.

```text
lib/
├── core/       poker engine, bot intelligence, shared widgets, composition root
└── features/   table, tournament, settings, coach, history, landing,
                reads, eval_history, analytics
```

The file-by-file map is in [ARCHITECTURE.md](../ARCHITECTURE.md); the tournament
events are in [docs/tournaments.md](../docs/tournaments.md).

### The `GameRepository` seam

The cash table's ViewModel talks only to `GameRepository`, which exposes a
`Stream<TableSnapshot>` plus commands. Nothing above it knows whether the game
runs locally or on a server.

- **Today:** `LocalGameRepository` owns a `PokerGame` and the bots, applies the
  human's actions and records hand history.
- **Later:** implement `RemoteGameRepository` against the backend's `/ws/game`
  protocol and change one line in `core/di/game_providers.dart`. The engine in
  `core/domain/engine/` doubles as the reference for server-side validation.

### State & DI (Riverpod)

`game_providers.dart` is the composition root. ViewModels hold immutable state,
Views `watch` them, and tests override providers through `ProviderContainer`.

## Tools

Run from `frontend/`.

| Command | What it does |
| --- | --- |
| `tool/test.sh new` | Only the recent-feature tests |
| `dart run tool/create_player.dart` | Create or edit a player |
| `dart run tool/fidelity_sweep.dart` | Do the named players play their authored stats? |
| `dart run tool/bake_stakes_calibration.dart` | Rebuild the calibrations after changing buy-ins or a pro's targets |
| `dart run tool/tournaments_doc.dart` | Rebuild `docs/tournaments.md` |
| `dart run tool/pacing_report.dart` | Chart tournament pacing diagnostics |
