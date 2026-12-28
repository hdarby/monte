import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/card.dart';
import 'package:monte/core/domain/engine/game.dart' show BettingRound;
import 'package:monte/core/domain/engine/hand_evaluator.dart';
import 'package:monte/core/util/format.dart';
import 'package:monte/features/tournament/domain/chronicle/hand_replay.dart';

/// The situation behind a highlight: how the player got there, the board, the
/// size of the bet, and what the other side turned out to hold.
///
/// "Laid down two pair" or "overbet paid off" means nothing without these.
/// The player a line is about is described with their cards. Anyone else's hand
/// is named only if it could be seen (see [visible]) — a fold or an uncalled bet
/// keeps its secret.
///
/// All prose is in the past tense so it reads the same for "you" and a name.
class SpotStory {
  const SpotStory({
    required this.streets,
    required this.holes,
    required this.board,
    required this.bigBlind,
    required this.nameOf,
    required this.valueOf,
    this.visible = const {},
  });

  final List<ReplayStreet> streets;

  /// Hole cards by player id.
  final Map<String, List<Card>> holes;

  /// Every board card dealt this hand.
  final List<Card> board;

  final int bigBlind;

  /// The player's name, or "you" for the human.
  final String Function(String id) nameOf;

  /// A player's made hand with the first [boardCount] board cards, or null
  /// before the flop. Injected because the rule differs between game types.
  final HandValue? Function(String id, int boardCount) valueOf;

  /// Players whose cards the reader could see: those who showed down, and the
  /// human.
  final Set<String> visible;

  // ---- the highlights ----

  /// Why a big hand went in the muck: the hand, the board, the bet, and
  /// whether the fold was right.
  String? laydown(String playerId, BettingRound round) {
    final street = _street(round);
    if (street == null) return null;
    final at = street.actions.indexWhere(
      (a) => a.playerId == playerId && a.isFold,
    );
    if (at < 0) return null;
    final bet = street.actions.take(at).where((a) => a.isAggressive).lastOrNull;
    if (bet == null) return null;

    final n = street.boardAfter.length;
    final mine = valueOf(playerId, n);
    final theirs = valueOf(bet.playerId, n);
    final villain = nameOf(bet.playerId);
    final verdict =
        !visible.contains(bet.playerId) || mine == null || theirs == null
        ? ''
        : theirs > mine
        ? ' Good fold: $villain had ${_made(bet.playerId, n)}.'
        : mine > theirs
        ? ' Too tight: $villain only had ${_made(bet.playerId, n)}.'
        : ' $villain had the same strength of hand.';
    return '${_holding(playerId, n)}, ${_preflop(playerId)}. '
        '${_boardPhrase(street)}, ${_bet(bet)}.$verdict';
  }

  /// What a winning bluff was made of: the cards, the line, the size, and what
  /// it got to fold.
  String? bluff(String playerId, BettingRound round) {
    final street = _street(round);
    if (street == null) return null;
    final bet = street.actions
        .where((a) => a.playerId == playerId && a.isAggressive)
        .lastOrNull;
    if (bet == null) return null;
    return '${_holding(playerId, street.boardAfter.length)}, '
        '${_preflop(playerId)}. ${_boardPhrase(street)}, ${_bet(bet)}'
        '${_response(street, bet)}.';
  }

  /// The river bet a hero call picked off.
  String? heroCall(String callerId, String bettorId) {
    final street = _street(BettingRound.river);
    if (street == null) return null;
    final bet = street.actions
        .where((a) => a.playerId == bettorId && a.isAggressive)
        .lastOrNull;
    if (bet == null) return null;
    final n = street.boardAfter.length;
    return '${_holding(callerId, n)}, ${_preflop(callerId)}. '
        '${_boardPhrase(street)}, ${_bet(bet)}'
        '${visible.contains(bettorId) ? ' with ${_made(bettorId, n)}' : ''}.';
  }

  /// What a signature move actually did, from what spot, and how the others
  /// answered it. [folded] says the move was a fold, which cannot "win".
  ({String text, bool folded})? move(
    String triggerId,
    String playerId,
    BettingRound round,
  ) {
    final street = _street(round);
    if (street == null) return null;
    final mine = street.actions.where((a) => a.playerId == playerId).toList();
    if (mine.isEmpty) return null;
    final action = triggerId == 'Slow_Play_Trap'
        ? mine.first
        : mine.where((a) => a.isAggressive).lastOrNull ?? mine.last;

    final n = street.boardAfter.length;
    final where = round == BettingRound.preflop
        ? 'Preflop'
        : _boardPhrase(street);
    final line = round == BettingRound.preflop
        ? 'from ${action.position.phrase}'
        : _preflop(playerId);
    final purpose = action.isFold ? null : _purpose[triggerId];
    final text =
        '${_holding(playerId, n)}, $line. '
        '$where, ${_did(street, action)}${_response(street, action)}.'
        '${purpose == null ? '' : ' $purpose'}';
    return (text: text, folded: action.isFold);
  }

  /// What each move is *for* — the part the action alone doesn't show.
  static const _purpose = {
    'Leverage_Pressure':
        'The point of the size was to put a whole stack on the line.',
    'Geometric_Overbet_Execution':
        'The oversized bet builds toward getting stacks in.',
    'Slow_Play_Trap': 'The check was bait, hiding a monster.',
    'Float_And_Take_Away':
        'The earlier call was made to take the pot away once the bettor gave up.',
    'Check_Raise_Merchant': 'Checking first drew the bet worth raising.',
    'Soul_Read': 'Checked to last to act, weakness was there to attack.',
    'Positional_Warfare': 'The seat, more than the cards, made this a raise.',
    'Bubble_Predator': 'The pressure was about the pay jump.',
    'Limp_Reraise': 'The limp was there to invite a raise.',
  };

  // ---- pieces ----

  ReplayStreet? _street(BettingRound round) =>
      streets.where((s) => s.round == round).firstOrNull;

  String _size(int chips) {
    if (bigBlind <= 0) return formatChips(chips);
    final v = chips / bigBlind;
    final text = v >= 10
        ? formatChips(v.round())
        : v.toStringAsFixed(1).replaceAll('.0', '');
    return '$text BB';
  }

  /// "three-quarters of the pot", "2.5x the pot".
  static String _fraction(double f) {
    if (f < 0.29) return 'a quarter of the pot';
    if (f < 0.42) return 'a third of the pot';
    if (f < 0.58) return 'half the pot';
    if (f < 0.71) return 'two-thirds of the pot';
    if (f < 0.88) return 'three-quarters of the pot';
    if (f <= 1.15) return 'the size of the pot';
    return '${f.toStringAsFixed(1).replaceAll('.0', '')}x the pot';
  }

  /// Somebody else's bet, as the player facing it saw it.
  String _bet(ReplayAction a) {
    final who = nameOf(a.playerId);
    final barrels = streets
        .where(
          (s) =>
              s.round != BettingRound.preflop &&
              s.round.index <= a.street.index &&
              s.actions.any((x) => x.playerId == a.playerId && x.isAggressive),
        )
        .length;
    final again = switch (barrels) {
      2 => ' on a second straight barrel',
      >= 3 => ' on a third straight barrel',
      _ => '',
    };
    return '$who ${_wager(a)}$again';
  }

  String _wager(ReplayAction a) {
    if (a.street == BettingRound.preflop) {
      if (a.type == ActionType.allIn) {
        return 'moved all-in for ${_size(a.amount)}';
      }
      return 'raised to ${_size(a.amount)}';
    }
    final pot = _fraction(a.potFraction);
    if (a.type == ActionType.allIn) {
      return 'moved all-in for ${_size(a.amount)} ($pot)';
    }
    // toCall > 0 makes this a raise whatever the engine called it.
    if (a.toCall > 0) return 'raised to ${_size(a.amount)}';
    return 'bet ${_size(a.amount)} ($pot)';
  }

  String _did(ReplayStreet street, ReplayAction a) {
    if (a.isAggressive) return '${nameOf(a.playerId)} ${_wager(a)}';
    final bet = street.actions
        .take(street.actions.indexOf(a))
        .where((x) => x.isAggressive)
        .lastOrNull;
    final facing = bet == null ? '' : ' after ${_bet(bet)}';
    final verb = switch (a.type) {
      ActionType.fold => 'folded',
      ActionType.check => 'checked',
      _ => 'called',
    };
    return '${nameOf(a.playerId)} $verb$facing';
  }

  /// How the others answered [action] on the same street.
  String _response(ReplayStreet street, ReplayAction action) {
    final after = street.actions
        .skip(street.actions.indexOf(action) + 1)
        .where((a) => a.playerId != action.playerId)
        .toList();
    final n = street.boardAfter.length;
    final parts = <String>[
      for (final a in after)
        if (a.isFold && !action.isFold && action.isAggressive)
          // Preflop folds are routine; only a made hand thrown away is news.
          if (n >= 3)
            visible.contains(a.playerId)
                ? '${nameOf(a.playerId)} folded ${_made(a.playerId, n)}'
                : '${nameOf(a.playerId)} folded',
      for (final a in after)
        if (!a.isFold && a.type != ActionType.check)
          '${nameOf(a.playerId)} '
              '${!a.isAggressive
                  ? 'called'
                  : a.type == ActionType.bet
                  ? 'bet'
                  : 'raised'}'
              '${n >= 3 && visible.contains(a.playerId) ? ' with ${_made(a.playerId, n)}' : ''}',
    ];
    return parts.isEmpty ? '' : ', and ${parts.join(', ')}';
  }

  /// How [playerId] entered the pot.
  String _preflop(String playerId) {
    final preflop = _street(BettingRound.preflop);
    if (preflop == null) return 'from the blinds';
    var raises = 0;
    var limpers = 0;
    var high = bigBlind;
    String opener = '';
    String? story;
    var limped = false;
    for (final a in preflop.actions) {
      final isRaise =
          a.type == ActionType.raise ||
          a.type == ActionType.bet ||
          (a.type == ActionType.allIn && a.amount > high);
      if (a.playerId == playerId) {
        final seat = a.position.phrase;
        if (isRaise) {
          story = limped
              ? 'after limp-raising from $seat'
              : raises == 0
              ? (limpers > 0
                    ? 'after raising over limpers from $seat'
                    : 'after opening from $seat')
              : raises == 1
              ? 'after 3-betting from $seat'
              : 'after 4-betting or more from $seat';
        } else if (a.type == ActionType.call || a.type == ActionType.allIn) {
          if (raises == 0) {
            limped = true;
            story = 'after limping from $seat';
          } else {
            final what = raises == 1 ? 'a raise from $opener' : 'a 3-bet';
            story = 'after calling $what in $seat';
          }
        } else if (a.type == ActionType.check) {
          story ??= 'after a free look from $seat';
        }
      }
      if (isRaise) {
        raises++;
        if (raises == 1) opener = a.position.phrase;
        if (a.amount > high) high = a.amount;
      } else if (a.type == ActionType.call && raises == 0) {
        limpers++;
      }
    }
    return story ?? 'from the blinds';
  }

  String _holding(String playerId, int boardCount) {
    final cards = (holes[playerId] ?? const <Card>[])
        .map((c) => '${c.rank.label}${c.suit.symbol}')
        .join();
    final name = nameOf(playerId);
    final who = name == 'you' ? 'You' : name;
    final made = boardCount >= 3 ? ' (${_made(playerId, boardCount)})' : '';
    return '$who had $cards$made';
  }

  String _made(String playerId, int boardCount) {
    final value = valueOf(playerId, boardCount);
    if (value == null) return 'an unknown hand';
    return switch (value.rank) {
      HandRank.highCard => 'no pair',
      HandRank.pair => _pairName(playerId, boardCount),
      HandRank.twoPair => 'two pair',
      HandRank.threeOfAKind => 'three of a kind',
      HandRank.straight => 'a straight',
      HandRank.flush => 'a flush',
      HandRank.fullHouse => 'a full house',
      HandRank.fourOfAKind => 'quads',
      HandRank.straightFlush => 'a straight flush',
    };
  }

  String _pairName(String playerId, int boardCount) {
    final hole = [for (final c in holes[playerId] ?? <Card>[]) c.rank.value];
    final ranks = [for (final c in board.take(boardCount)) c.rank.value];
    if (ranks.toSet().length < ranks.length) return "only the board's pair";
    final top = ranks.reduce((a, b) => a > b ? a : b);
    final pocket = hole.toSet().length < hole.length;
    if (pocket && hole.first > top) return 'an overpair';
    if (hole.contains(top)) return 'top pair';
    return 'a small pair';
  }

  /// "On a Q♥J♥9♠ flop (a flush draw, three to a straight)".
  String _boardPhrase(ReplayStreet street) {
    final cards = board.take(street.boardAfter.length).toList();
    final shown = cards.map((c) => '${c.rank.label}${c.suit.symbol}').join(' ');
    final tags = texture(cards);
    return 'On a $shown ${street.name.toLowerCase()} board'
        '${tags.isEmpty ? '' : ' (${tags.join(', ')})'}';
  }

  /// What a board threatens, strongest warning first.
  static List<String> texture(List<Card> board) {
    final suits = <Suit, int>{};
    final ranks = <int, int>{};
    for (final c in board) {
      suits[c.suit] = (suits[c.suit] ?? 0) + 1;
      ranks[c.rank.value] = (ranks[c.rank.value] ?? 0) + 1;
    }
    final suited = suits.values.fold(0, (a, b) => a > b ? a : b);

    // Most distinct board ranks inside any five-card run; the ace also plays
    // low.
    final values = {...ranks.keys, if (ranks.containsKey(14)) 1};
    var run = 0;
    for (var low = 1; low <= 10; low++) {
      final inRun = values.where((v) => v >= low && v <= low + 4).length;
      if (inRun > run) run = inRun;
    }
    final most = ranks.values.fold(0, (a, b) => a > b ? a : b);
    final pairs = ranks.values.where((n) => n >= 2).length;

    final tags = [
      if (suited >= 4)
        'four to a flush'
      else if (suited == 3)
        'a flush possible'
      else if (suited == 2 && board.length < 5)
        'a flush draw',
      if (run >= 4)
        'four to a straight'
      else if (run == 3)
        'a straight possible',
      if (most >= 3)
        'trips on board'
      else if (pairs >= 2)
        'double-paired'
      else if (pairs == 1)
        'paired',
    ];
    return tags.isEmpty ? ['dry'] : tags;
  }
}
