import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'dart:isolate';

import 'package:monte/features/tournament/data/table_worker.dart';

/// Manages a pool of isolates for parallel background table simulation.
///
/// Background tables run completely independently:
/// - Each table has its own hand counter and seed
/// - Simulation paces itself based on the player's table speed
/// - Supports pause/resume (especially for hand-for-hand)
class BackgroundTableSimulator {
  BackgroundTableSimulator({int? poolSize})
    : _poolSize = poolSize ?? _defaultPoolSize();

  final int _poolSize;
  final List<_Worker> _workers = [];
  bool _initialized = false;
  bool _disposed = false;

  /// Leaves two cores for the UI and the human's own table.
  static int _defaultPoolSize() {
    try {
      return (Platform.numberOfProcessors - 2).clamp(1, 8);
    } catch (_) {
      return 1; // no dart:io (web)
    }
  }

  /// How many workers are running; zero means hands must be played in-thread.
  int get workerCount => _workers.length;

  /// User-initiated pause (via UI button)
  bool _userPaused = false;

  /// Automatic pause due to hand-for-hand
  bool _handForHandPaused = false;

  /// Automatic pause while the level recap dialog is on screen
  bool _recapPaused = false;

  /// Automatic pause while the standings snapshot is being computed/rendered,
  /// so a background table can't mutate stacks mid-read.
  bool _renderPaused = false;

  /// Automatic pause once the player's own hand has been open too long
  /// without an action — they've likely stepped away, and the field
  /// shouldn't keep blazing through blind levels and background hands
  /// unattended in the meantime.
  bool _awayPaused = false;

  /// Automatic pause while a modal (previous-hand replay, opponent range
  /// read, color-up) is on screen.
  bool _dialogPaused = false;

  /// Moving average of hand durations at the player's table (milliseconds)
  double _averageHandDurationMs = 5000.0; // Start with 5 second estimate
  static const _movingAverageFactor =
      0.3; // Exponential moving average smoothing

  /// Initialize the isolate pool
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      for (var i = 0; i < _poolSize; i++) {
        final worker = await _Worker.spawn();
        if (_disposed) {
          worker.close();
          return;
        }
        _workers.add(worker);
      }
    } catch (e) {
      // No isolates on this platform: tables are played in-thread instead.
      log('background workers unavailable: $e');
    }
  }

  /// User-initiated pause via UI button
  void pause() {
    _userPaused = true;
  }

  /// User-initiated resume via UI button
  void resume() {
    _userPaused = false;
  }

  /// Automatic pause due to hand-for-hand (all tables sync at same hand count)
  void pauseForHandForHand() {
    _handForHandPaused = true;
  }

  /// Automatic resume after hand-for-hand ends
  void resumeAfterHandForHand() {
    _handForHandPaused = false;
  }

  /// Automatic pause while the level recap dialog is on screen
  void pauseForRecap() {
    _recapPaused = true;
  }

  /// Automatic resume once the recap dialog closes
  void resumeAfterRecap() {
    _recapPaused = false;
  }

  /// Automatic pause while a standings snapshot is being read
  void pauseForRender() {
    _renderPaused = true;
  }

  /// Automatic resume once the standings snapshot has been read
  void resumeAfterRender() {
    _renderPaused = false;
  }

  /// Automatic pause while any other modal (previous-hand replay, opponent
  /// range read, color-up) is on screen — the human's shot clock reads this
  /// too, so a popup no longer keeps burning turn-clock time silently behind
  /// it.
  void pauseForDialog() {
    _dialogPaused = true;
  }

  /// Automatic resume once that modal closes.
  void resumeAfterDialog() {
    _dialogPaused = false;
  }

  /// Automatic pause once the player's hand has been open too long
  void pauseForAway() {
    _awayPaused = true;
  }

  /// Automatic resume once the player acts (or a new hand starts)
  void resumeFromAway() {
    _awayPaused = false;
  }

  /// Whether the pause is (at least partly) the user's own manual toggle,
  /// as opposed to purely automatic (recap/hand-for-hand/render/away) — the
  /// one flag an explicit player action should be allowed to clear.
  bool get isManuallyPaused => _userPaused;

  /// Check if simulation is paused (user, hand-for-hand, recap dialog, a
  /// standings read in progress, or the player appears to have stepped away)
  bool get isPaused =>
      _userPaused ||
      _handForHandPaused ||
      _recapPaused ||
      _renderPaused ||
      _awayPaused ||
      _dialogPaused;

  /// Check if user explicitly paused (not hand-for-hand pause)
  bool get isUserPaused => _userPaused;

  /// Update the moving average of hand duration (milliseconds).
  /// Called after each player table hand completes.
  void updateHandDuration(int durationMs) {
    _averageHandDurationMs =
        _averageHandDurationMs * (1 - _movingAverageFactor) +
        durationMs * _movingAverageFactor;
  }

  /// Get the current average hand duration estimate (milliseconds)
  double get averageHandDurationMs => _averageHandDurationMs;

  /// Plays [jobs] across the workers. Results come back in no particular
  /// order. Returns null if the workers are unavailable or died, in which case
  /// nothing was applied and the caller can play the hands itself.
  Future<List<TableResult>?> play(List<TableJob> jobs) async {
    if (_workers.isEmpty) return null;
    // By table id, so a table tends to stay with the worker that has already
    // built its seats' brains.
    final chunks = [for (var i = 0; i < _workers.length; i++) <TableJob>[]];
    for (final job in jobs) {
      chunks[job.tableId % _workers.length].add(job);
    }
    final replies = await Future.wait([
      for (var i = 0; i < _workers.length; i++)
        if (chunks[i].isNotEmpty) _workers[i].play(chunks[i]),
    ]);
    if (replies.any((r) => r == null)) return null;
    return [for (final r in replies) ...r!];
  }

  /// Cleanup isolates
  void dispose() {
    _disposed = true;
    for (final w in _workers) {
      w.close();
    }
    _workers.clear();
  }

  /// Static entry point for isolate
  static void _isolateEntryPoint(SendPort parent) {
    final inbox = ReceivePort();
    parent.send(inbox.sendPort);
    final runner = TableHandRunner();
    inbox.listen((dynamic message) {
      final jobs = (message as List).cast<TableJob>();
      parent.send([for (final job in jobs) _attempt(runner, job)]);
    });
  }

  static TableResult _attempt(TableHandRunner runner, TableJob job) {
    try {
      return runner.play(job);
    } catch (e, stack) {
      return TableResult(job: job, error: '$e\n$stack');
    }
  }
}

/// The main isolate's end of one worker. One request is in flight at a time.
class _Worker {
  _Worker._(this._isolate, this._port);

  final Isolate _isolate;
  final ReceivePort _port;
  late final SendPort _send;
  Completer<List<TableResult>?>? _pending;

  static Future<_Worker> spawn() async {
    final port = ReceivePort();
    // A null message is the isolate's exit notice.
    final isolate = await Isolate.spawn(
      BackgroundTableSimulator._isolateEntryPoint,
      port.sendPort,
      onExit: port.sendPort,
    );
    final worker = _Worker._(isolate, port);
    final ready = Completer<SendPort>();
    port.listen((dynamic message) {
      if (message is SendPort) {
        ready.complete(message);
      } else {
        worker._complete((message as List?)?.cast<TableResult>());
      }
    });
    worker._send = await ready.future;
    return worker;
  }

  Future<List<TableResult>?> play(List<TableJob> jobs) {
    final pending = _pending = Completer<List<TableResult>?>();
    _send.send(jobs);
    return pending.future;
  }

  void _complete(List<TableResult>? results) {
    final pending = _pending;
    _pending = null;
    pending?.complete(results);
  }

  void close() {
    _complete(null);
    _port.close();
    _isolate.kill(priority: Isolate.immediate);
  }
}
