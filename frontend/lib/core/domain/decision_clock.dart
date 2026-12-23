/// A per-decision "shot clock": every human turn gets [baseDuration] before
/// something (today: the local engine standing in for a future server — see
/// the client/server plan) auto-acts on the player's behalf. A small,
/// session-scoped time bank can extend exactly one overtime decision at a
/// time, the same way real online rooms let a player dip into a limited pool
/// for the rare genuinely hard spot rather than never having more than the
/// base clock.
///
/// Pure Dart, no engine/UI dependency — one instance is owned per sitting
/// (a cash session or a tournament), not per hand, since the bank is a
/// session-wide resource that never refills mid-sitting.
class DecisionClock {
  DecisionClock({
    this.baseDuration = const Duration(seconds: 18),
    Duration bankTotal = maxBank,
  }) : _bankRemaining = bankTotal;

  final Duration baseDuration;

  Duration _bankRemaining;

  /// The bank never holds more than this, however it's topped up — the flop
  /// grant, a money-bubble reset, or a final-table reset all clamp to it
  /// rather than stacking past it.
  static const maxBank = Duration(seconds: 60);

  /// How much bank time is left to draw on. For display only — [extend]
  /// is what actually consumes it.
  Duration get bankRemaining => _bankRemaining;

  /// The most a single overtime decision may draw from the bank at once —
  /// caps one slow decision from silently draining the whole session's pool.
  static const _bankGrantCap = Duration(seconds: 30);

  /// A fresh deadline for a turn that just became live.
  DateTime startTurn() => DateTime.now().add(baseDuration);

  /// Called once the current deadline has passed with no action. Returns a
  /// new, later deadline if the bank had anything left (consuming what it
  /// grants), or null if the bank is empty and the turn should auto-act now.
  DateTime? extend() {
    if (_bankRemaining <= Duration.zero) return null;
    final grant = _bankRemaining < _bankGrantCap
        ? _bankRemaining
        : _bankGrantCap;
    _bankRemaining -= grant;
    return DateTime.now().add(grant);
  }

  /// Tops the bank up by [amount], clamped at [maxBank] — the flop-recharge
  /// mechanic. Never lets a run of hands stack the bank past its cap.
  void credit(Duration amount) {
    final next = _bankRemaining + amount;
    _bankRemaining = next > maxBank ? maxBank : next;
  }

  /// Refills the bank to [maxBank] outright — the money-bubble and
  /// final-table resets, which are a fresh start rather than a top-up.
  void refill() {
    _bankRemaining = maxBank;
  }
}
