import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:monte/features/eval_history/domain/eval_hand.dart';

/// Persists the full-information tuning history — the permanent record used to
/// evaluate model behavior. Separate from anything a bot can see.
abstract class EvalHistoryStore {
  /// Appends one completed hand to the record.
  void record(EvalHand hand);

  /// Persists any buffered writes to disk.
  Future<void> flush();

  /// All recorded hands, oldest first (flushes first so nothing is missed).
  Future<List<EvalHand>> loadAll();

  /// Number of hands recorded so far.
  Future<int> count();

  /// Erases the entire tuning history — the reset for a clean tuning sample.
  /// Hands the human played are kept aside first, for `tool/human_profile.dart`.
  Future<void> wipe();

  /// Every hand the human has played, including those kept through a [wipe].
  Future<List<EvalHand>> loadHumanHands();
}

/// File-backed [EvalHistoryStore] writing one JSON object per line
/// (JSON Lines) to `eval_hands.jsonl` under [dir]. Appends stream through a
/// single lazily-opened [IOSink] so a long simulation doesn't reopen the file
/// per hand. [dir] is injected so tests can point at a temp directory.
class FileEvalHistoryStore implements EvalHistoryStore {
  FileEvalHistoryStore(this.dir);

  final Directory dir;

  static const _fileName = 'eval_hands.jsonl';

  IOSink? _sink;
  int? _count;
  int _sinceFlush = 0;

  /// Fire-and-forget flush cadence: bounds how many hands can sit unflushed
  /// (durable enough for interactive play; cheap during a big simulation).
  static const _flushEvery = 25;

  File get _file => File('${dir.path}/$_fileName');

  IOSink _openSink() =>
      _sink ??= _file.openWrite(mode: FileMode.writeOnlyAppend);

  @override
  void record(EvalHand hand) {
    dir.createSync(recursive: true);
    _openSink().writeln(jsonEncode(hand.toJson()));
    if (_count != null) _count = _count! + 1;
    if (++_sinceFlush >= _flushEvery) {
      _sinceFlush = 0;
      unawaited(flush());
    }
  }

  @override
  Future<void> flush() => _sink?.flush() ?? Future.value();

  @override
  Future<List<EvalHand>> loadAll() async {
    await flush();
    if (!_file.existsSync()) return const [];
    final out = <EvalHand>[];
    for (final line in await _file.readAsLines()) {
      if (line.trim().isEmpty) continue;
      out.add(EvalHand.fromJson(jsonDecode(line) as Map<String, dynamic>));
    }
    _count = out.length;
    return out;
  }

  @override
  Future<int> count() async {
    if (_count != null) return _count!;
    await flush();
    if (!_file.existsSync()) return _count = 0;
    var n = 0;
    for (final line in await _file.readAsLines()) {
      if (line.trim().isNotEmpty) n++;
    }
    return _count = n;
  }

  @override
  Future<void> wipe() async {
    await _sink?.close();
    _sink = null;
    if (_file.existsSync()) {
      await _keepHumanHands();
      await _file.delete();
    }
    _count = 0;
    _sinceFlush = 0;
  }

  static const _humanFileName = 'human_hands.jsonl';

  File get _humanFile => File('${dir.path}/$_humanFileName');

  @override
  Future<List<EvalHand>> loadHumanHands() async {
    await flush();
    final hands = <String, EvalHand>{};
    for (final file in [_humanFile, _file]) {
      if (!file.existsSync()) continue;
      for (final line in await file.readAsLines()) {
        if (!line.contains('"modelId":"human"')) continue;
        try {
          final h = EvalHand.fromJson(jsonDecode(line) as Map<String, dynamic>);
          hands['${h.sessionId}:${h.handNumber}:${h.timestampMs}'] = h;
        } on FormatException {
          continue; // a half-written last line
        }
      }
    }
    return hands.values.toList()
      ..sort((a, b) => (a.timestampMs ?? 0).compareTo(b.timestampMs ?? 0));
  }

  /// Appends the human's hands to a file nothing wipes. It feeds a report on
  /// how they play, never a bot.
  Future<void> _keepHumanHands() async {
    final mine = [
      for (final line in await _file.readAsLines())
        if (line.contains('"modelId":"human"')) line,
    ];
    if (mine.isEmpty) return;
    await _humanFile.writeAsString(
      '${mine.join('\n')}\n',
      mode: FileMode.append,
    );
  }
}

/// A store that records nothing — the default binding, so headless/test runs and
/// the pure engine don't touch disk. Production overrides it with a
/// [FileEvalHistoryStore] in `main`.
class NoopEvalHistoryStore implements EvalHistoryStore {
  const NoopEvalHistoryStore();

  @override
  void record(EvalHand hand) {}

  @override
  Future<void> flush() async {}

  @override
  Future<List<EvalHand>> loadAll() async => const [];

  @override
  Future<int> count() async => 0;

  @override
  Future<void> wipe() async {}

  @override
  Future<List<EvalHand>> loadHumanHands() async => const [];
}
