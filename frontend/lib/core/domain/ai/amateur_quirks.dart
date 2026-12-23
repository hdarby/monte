import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/engine/board_texture.dart';
import 'package:monte/core/domain/engine/card.dart';

/// The particular ways *this* amateur plays badly.
///
/// Every amateur shares one flaw dial (`1 − skill`); what separates them from
/// each other, and makes a table of them read as different people, is which
/// flaws they have. These are fixed per profile — derived from the profile's
/// id by a hand-written hash, never `String.hashCode` (unstable across
/// processes) and never a fresh random draw — so the same player is the same
/// kind of bad every session, and the style biases (loose, tight) tilt which
/// quirks are likelier without deciding them.
class AmateurQuirks {
  AmateurQuirks._({
    required this.drawOptimism,
    required this.drawAggro,
    required this.stickyOverpair,
    required this.sizeTell,
  });

  /// How much this player overvalues draws (rule of four on every street,
  /// "I'll get paid when it hits"), in `[0, 1]`. Everyone has some, scaled by
  /// incompetence; looser players more.
  final double drawOptimism;

  /// How a draw is played: `0` passively (check, call, never raise) up to `1`
  /// aggressively (bet it, raise it as a semi-bluff).
  final double drawAggro;

  /// Cannot lay down an overpair on a well-connected board, however much is
  /// bet — the classic "but I had kings" call.
  final bool stickyOverpair;

  /// How bet size leaks hand strength. Positive: bets bigger with a strong
  /// hand and smaller with a weak one. Negative: the inverted tell — small
  /// bets to keep a monster in. Zero: no tell. Magnitude scales with
  /// incompetence.
  final double sizeTell;

  factory AmateurQuirks.of(
    PlayerProfile profile, {
    required double incompetence,
    required double loose,
    required double tight,
  }) {
    double u(String salt) => _unit('${profile.id}#$salt');

    final drawOptimism = (0.85 * incompetence + 0.25 * loose).clamp(0.0, 1.0);
    final drawAggro = (0.05 + 0.80 * u('draw') + 0.15 * loose).clamp(0.0, 1.0);
    final sticky =
        u('sticky') <
        (0.25 + 0.35 * loose + 0.20 * incompetence - 0.20 * tight).clamp(
          0.05,
          0.85,
        );
    final tellRoll = u('tell');
    final magnitude = (0.20 + 0.50 * incompetence).clamp(0.0, 0.6);
    final sizeTell = tellRoll > 0.90
        ? 0.0 // no tell at all
        : tellRoll < 0.20
        ? -magnitude // the inverted tell
        : magnitude;
    return AmateurQuirks._(
      drawOptimism: drawOptimism,
      drawAggro: drawAggro,
      stickyOverpair: sticky,
      sizeTell: sizeTell,
    );
  }

  /// A pocket pair above every board card, on a board that hands out straight
  /// or flush equity — the hand a sticky player won't release.
  static bool isConnectedOverpair(List<Card> hole, List<Card> board) {
    if (hole.length != 2 || hole[0].rank != hole[1].rank) return false;
    if (board.length < 3) return false;
    if (board.any((c) => c.rank.value >= hole[0].rank.value)) return false;
    final texture = BoardTexture.maybeOf(board);
    if (texture == null) return false;
    return texture.connectedness == Connectedness.connected ||
        texture.wetness >= 0.4;
  }

  /// Scales a bet fraction by how strong the player believes their hand is
  /// ([strength] in `[0, 1]`) according to their [sizeTell].
  double tellScaled(double fraction, double strength) =>
      (fraction * (1 + sizeTell * (strength - 0.5) * 1.6)).clamp(0.25, 1.5);

  /// FNV-1a over the characters, mapped to `[0, 1)`.
  static double _unit(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h / 0x100000000;
  }
}
