import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/hand_evaluator.dart';

/// A flush or straight draw, as a player counting outs sees it.
///
/// Exists so a weaker player's *mis*-estimate of a draw can be compared with
/// the true number: the honest chance of hitting by the river, and the figure
/// the "rule of four" gives — which is right on the flop and roughly double
/// the truth on the turn, when only one card is left. Many recreational
/// players apply it on both streets, and that one habit is most of why they
/// pay too much to chase.
class DrawRead {
  const DrawRead._(this.outs, this.honest, this.ruleOfFour);

  /// Not drawing (made already, no draw, or the river).
  static const none = DrawRead._(0, 0, 0);

  /// Unseen cards that complete a straight or flush using a hole card.
  final int outs;

  /// The true chance of hitting by the river, in `[0, 1]`.
  final double honest;

  /// What "outs × 4" says, whatever the street — in `[0, 1]`.
  final double ruleOfFour;

  bool get isDraw => outs > 0;

  /// How far the rule of four overstates the true chance.
  double get overestimate => (ruleOfFour - honest).clamp(0.0, 1.0);

  /// Reads the draw for [hole] on a flop or turn [board]. Two-card holds only;
  /// anything else (preflop, river, other games) reads as [none].
  static DrawRead of(List<Card> hole, List<Card> board) {
    if (hole.length != 2 || board.length < 3 || board.length > 4) return none;
    final current = HandEvaluator.evaluate([...hole, ...board]).rank;
    if (current.index >= HandRank.straight.index) return none;

    final seen = {...hole, ...board};
    var outs = 0;
    var unseen = 0;
    for (final suit in Suit.values) {
      for (final rank in Rank.values) {
        final c = Card(rank, suit);
        if (seen.contains(c)) continue;
        unseen++;
        final made = HandEvaluator.evaluate([...hole, ...board, c]).rank;
        final completes =
            made == HandRank.straight ||
            made == HandRank.flush ||
            made == HandRank.straightFlush;
        if (!completes) continue;
        // On a turn board, ignore a straight/flush the board makes on its own.
        if (board.length == 4) {
          final onBoard = HandEvaluator.evaluate([...board, c]).rank;
          if (onBoard == made) continue;
        }
        outs++;
      }
    }
    if (outs == 0) return none;

    final cardsToCome = 5 - board.length;
    final honest = cardsToCome == 2
        ? 1 - (1 - outs / unseen) * (1 - outs / (unseen - 1))
        : outs / unseen;
    return DrawRead._(
      outs,
      honest.clamp(0.0, 1.0),
      (outs * 0.04).clamp(0.0, 0.7),
    );
  }
}
