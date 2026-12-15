import 'dart:math' as math;

import 'package:monte/features/eval_history/domain/eval_metrics.dart';

/// How one measured stat stands against its reference.
enum FidelityVerdict {
  /// Measured within sampling noise of the target.
  onTarget,

  /// Off the target by more than sampling noise can explain.
  drifting,

  /// Too few opportunities to say either way.
  inconclusive,

  /// No reference exists for this stat — measured and reported only.
  noReference,
}

/// One stat line: what the bot did, what it was meant to do, and whether the
/// gap is real. Values are percentages (0–100).
class FidelityStat {
  const FidelityStat({
    required this.name,
    required this.measured,
    required this.opportunities,
    required this.target,
    required this.verdict,
    required this.z,
  });

  final String name;
  final double measured;

  /// The denominator the stat was measured over.
  final int opportunities;

  /// The profile's own target, or null when nothing authored exists.
  final double? target;
  final FidelityVerdict verdict;

  /// Standardised gap (measured − target over the binomial standard error at
  /// the target), or null without a target / with too few opportunities.
  final double? z;
}

/// Compares what a model *did* over a hand sample with what its profile says it
/// should do — and refuses to call a gap real until the sample could show one.
///
/// Targets only exist where the profile authors them (VPIP, PFR). The
/// conditional stats (c-bet, fold-to-c-bet, check-raise, fold-to-3-bet) have no
/// authored or sourced reference, so they come back as [FidelityVerdict
/// .noReference]: measured, visible, never judged. Inventing a target to judge
/// them against would make the report look rigorous while measuring nothing.
class FidelityReport {
  FidelityReport(this.stats);

  /// Fewer opportunities than this and a verdict is [FidelityVerdict
  /// .inconclusive]: at ~30 trials the standard error on a 25% stat is ~8
  /// points, wider than most real differences between players.
  static const minOpportunities = 30;

  /// |z| beyond this is treated as real drift (~95% two-sided).
  static const zThreshold = 2.0;

  final List<FidelityStat> stats;

  static FidelityReport of(ModelMetrics m) => FidelityReport([
    _judged('VPIP', m.vpip, m.hands, m.vpipTarget),
    _judged('PFR', m.pfr, m.hands, m.pfrTarget),
    _measured('C-bet', m.cbetPct, m.cbetOpportunities),
    _measured('Fold to c-bet', m.foldToCbet, m.facedCbet),
    _measured('Check-raise', m.checkRaisePct, m.checkRaiseOpportunities),
    _measured('Fold to 3-bet', m.foldToThreeBet, m.facedThreeBet),
  ]);

  /// Stats that have drifted, worst first.
  List<FidelityStat> get drifting => [
    for (final s in stats)
      if (s.verdict == FidelityVerdict.drifting) s,
  ]..sort((a, b) => b.z!.abs().compareTo(a.z!.abs()));

  static FidelityStat _measured(String name, double value, int n) =>
      FidelityStat(
        name: name,
        measured: value,
        opportunities: n,
        target: null,
        verdict: FidelityVerdict.noReference,
        z: null,
      );

  static FidelityStat _judged(
    String name,
    double value,
    int n,
    double? target,
  ) {
    if (target == null) return _measured(name, value, n);
    if (n < minOpportunities) {
      return FidelityStat(
        name: name,
        measured: value,
        opportunities: n,
        target: target,
        verdict: FidelityVerdict.inconclusive,
        z: null,
      );
    }
    final p = (target / 100).clamp(0.0, 1.0);
    // Standard error at the target; floored so a 0% or 100% target can't
    // divide by zero and turn any deviation into an infinite z.
    final se = math.max(math.sqrt(p * (1 - p) / n) * 100, 0.5);
    final z = (value - target) / se;
    return FidelityStat(
      name: name,
      measured: value,
      opportunities: n,
      target: target,
      verdict: z.abs() > zThreshold
          ? FidelityVerdict.drifting
          : FidelityVerdict.onTarget,
      z: z,
    );
  }
}
