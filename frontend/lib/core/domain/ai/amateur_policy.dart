import 'dart:math';

import 'package:monte/core/domain/ai/amateur_quirks.dart';
import 'package:monte/core/domain/ai/draw_read.dart';
import 'package:monte/core/domain/ai/background_quality.dart';
import 'package:monte/core/domain/ai/barrel_read.dart' as barrel;
import 'package:monte/core/domain/ai/hand_range.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/ai/mental_state.dart';
import 'package:monte/core/domain/ai/open_sizing.dart';
import 'package:monte/core/domain/ai/open_ranges.dart';
import 'package:monte/core/domain/ai/postflop_equity.dart';
import 'package:monte/core/domain/ai/stack_context.dart';
import 'package:monte/core/domain/ai/preflop_ranges.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/bet_sizing.dart';
import 'package:monte/core/domain/engine/decision_policy.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/hand_evaluator.dart';
import 'package:monte/core/domain/engine/hand_strength.dart';
import 'package:monte/core/domain/engine/player.dart';

/// A weaker, mistake-prone home-game player. It is **not** a different brain
/// philosophy from the pros — it is the same range-aware equity substrate
/// ([ProfilePolicy]/[ProfilePostflopPolicy]) degraded by a single dial,
/// `profile.skill`, plus the profile's own style.
///
/// Every leak is a product of `k = 1 − skill` and a non-negative style bias, so
/// higher skill means strictly closer-to-optimal decisions (monotonic by
/// construction) and a `skill == 1` amateur would collapse onto the disciplined
/// pro thresholds. The leaks modelled:
/// - **noisy hand reads** — Gaussian noise on the equity estimate;
/// - **misjudged ranges** — nits imagine everyone is nitty (overfold), stations
///   imagine everyone bluffs (call down light);
/// - **loose/tight pot-odds discipline** — calling too wide or overfolding;
/// - **distorted value/bluff thresholds**;
/// - **the occasional plausible blunder** (bounded ≤ 8%).
///
/// Preflop leaks are expressed as a *widened* analytic range (loose calling,
/// limping via the VPIP≫PFR gap, wider raise-calling, under-3-betting) rather
/// than ad-hoc thresholds, so the style stays a real poker profile.
class AmateurPolicy implements DecisionPolicy {
  AmateurPolicy(
    this.profile, {
    Random? random,
    PreflopRanges? ranges,
    this.mental,
    this._tableCountProvider,
  }) : _random = random ?? Random(),
       _k = (1.0 - profile.skill).clamp(0.0, 1.0),
       _loose = ((profile.strategicBaseline.vpipTarget - 0.24) / 0.30).clamp(
         0.0,
         1.0,
       ),
       _tight = ((0.24 - profile.strategicBaseline.vpipTarget) / 0.14).clamp(
         0.0,
         1.0,
       ),
       _rangesByType = ByGameType(
         (t) => ranges ?? _leakyRanges(profile, gameType: t),
       );

  final PlayerProfile profile;
  final Random _random;

  /// Reports the number of tables still live in the tournament this seat
  /// belongs to (null outside a tournament) — read live at decision time so
  /// the equity-iteration count (see [_equityIterations]) ramps back up as
  /// the field consolidates. Mirrors `ProfilePostflopPolicy`'s provider.
  final int Function()? _tableCountProvider;

  /// Incompetence: `1 − skill`. All leaks scale with this and vanish at 0.
  final double _k;

  /// Style biases derived from VPIP (loose/station vs tight/nit); one is 0.
  final double _loose;
  final double _tight;

  final ByGameType<PreflopRanges> _rangesByType;

  /// The particular ways *this* amateur plays badly: how they chase draws,
  /// whether they can lay down an overpair, what their bet sizes give away.
  late final AmateurQuirks _quirks = AmateurQuirks.of(
    profile,
    incompetence: _k,
    loose: _loose,
    tight: _tight,
  );

  /// How rattled each seat is (see [MentalReads]). Null = nobody tilts.
  final MentalReads? mental;

  /// Amateurs "think" less than the pros' 160 — cheaper and thematically right;
  /// the shortfall also adds a little natural read noise.
  static const _equityIterations = 96;

  /// Facing escalation, the premium cutoffs that stop junk raise-wars (copied
  /// from `ProfilePolicy` so amateurs stay believable rather than insane).
  /// Amateurs re-raise/4-bet only genuine premiums (top ~1.2%) — recreational
  /// players rarely put in a third bet, so this keeps preflop aggression low.
  static final ByGameType<double> _vs3betCall = ByGameType(
    (t) => PreflopRanges.thresholdForFraction(0.055, gameType: t),
  );
  static final ByGameType<double> _stackOff = ByGameType(
    (t) => PreflopRanges.thresholdForFraction(0.012, gameType: t),
  );

  /// The profile's preflop targets widened by its leaks: loose players enter
  /// wider (`vpip`), everyone under-raises (passive VPIP≫PFR gap → limps) and
  /// under-3-bets. Bands stay nested.
  static PreflopRanges _leakyRanges(
    PlayerProfile p, {
    GameType gameType = GameType.holdem,
  }) {
    final b = p.strategicBaseline;
    final k = (1.0 - p.skill).clamp(0.0, 1.0);
    final loose = ((b.vpipTarget - 0.24) / 0.30).clamp(0.0, 1.0);
    final vpipEff = (b.vpipTarget * (1 + 0.6 * k * loose)).clamp(0.0, 0.9);
    final pfrEff = (b.pfrTarget * (1 - 0.3 * k)).clamp(0.0, vpipEff);
    final tbEff = (b.threeBetFrequency * (1 - 0.5 * k)).clamp(0.0, pfrEff);
    return PreflopRanges.forTargets(
      vpipTarget: vpipEff,
      pfrTarget: pfrEff,
      threeBetTarget: tbEff,
      gameType: gameType,
    );
  }

  /// Whether this seat is on the button.
  static bool _isButton(PokerGame game, Player p) =>
      game.players.indexOf(p) == game.buttonIndex;

  /// Whether this seat is the small blind (the button, heads-up).
  static bool _isSmallBlind(PokerGame game, Player p) {
    final n = game.players.length;
    if (n < 2) return false;
    final sb = n == 2 ? game.buttonIndex : (game.buttonIndex + 1) % n;
    return game.players.indexOf(p) == sb;
  }

  /// A standard-normal sample from the injected (seeded) RNG — Box–Muller.
  double _gaussian() {
    final u1 = 1.0 - _random.nextDouble(); // in (0, 1]
    final u2 = _random.nextDouble();
    return sqrt(-2.0 * log(u1)) * cos(2 * pi * u2);
  }

  /// First-in bet sizing (leading into an empty pot: c-bets, river value/
  /// bluff leads) — randomised around the old fixed 0.55 pot fraction rather
  /// than always landing on exactly the same number, so hands don't all feel
  /// the same. The ceiling is raised about 50% (0.9 → 1.35 pot) for the
  /// occasional big one; not universal — only some amateurs reach for it
  /// (proxied by [sizeScale], their own risk-appetite dial), and only when
  /// they're actually sitting on a strong made hand on the flop, which is
  /// the specific "always slams pot with top pair/an overpair" tell some
  /// recreational players have and others don't.
  double _firstInSizeFraction({
    required double sizeScale,
    required bool onFlop,
    required bool strongMade,
    required double strength,
  }) {
    const base = 0.55;
    final spread =
        _gaussian() * 0.14; // averages around base, wanders both ways
    final potSlam =
        (onFlop && strongMade && sizeScale > 1.1 && _random.nextDouble() < 0.45)
        ? 0.35
        : 0.0;
    // Bet size leaks hand strength for most amateurs (see [AmateurQuirks.sizeTell]).
    return _quirks
        .tellScaled((base + spread + potSlam) * sizeScale, strength)
        .clamp(0.30, 1.35);
  }

  @override
  GameAction decide(PokerGame game, Player p) =>
      game.board.isEmpty ? _preflop(game, p) : _postflop(game, p);

  GameAction _preflop(PokerGame game, Player p) {
    final gameType = game.gameType;
    final ranges = _rangesByType[gameType];
    // Recreational hand selection: the classic leak is overvaluing raw high
    // cards — "K4 is two big cards" — which is precisely what ranking by all-in
    // equity ([HandStrength.preflopOf]) does. So a rec's ranking is blended back
    // toward that naive metric in proportion to their incompetence, while the
    // *cutoffs* stay where they are. The result is that they let K4o in and fold
    // 76s, which is the mistake real recreational players actually make. A
    // skill-1.0 player would use pure playability and pick hands like a pro.
    final naive = HandStrength.preflop(p);
    final skilled = HandStrength.playability(p);
    final bias = (_k * 0.8).clamp(0.0, 1.0);
    final s = skilled * (1 - bias) + naive * bias;
    final toCall = game.callAmount(p);
    final bb = game.bigBlind;
    final raises = game.raiseCountThisRound;
    final canRaise = p.stack > toCall;

    // Personality touches size here too — the same clamp `ProfilePolicy` and
    // `ProfilePostflopPolicy` already use — so a loose-aggressive rec's raises
    // look different from a nit's, not just how often they come.
    final sizeScale = profile.behavioralModifiers.riskPremiumCoefficient.clamp(
      0.6,
      1.6,
    );

    // Escalated pots stay on a pot fraction; a first-in open is sized from
    // stack depth and dead money. See [OpenSizing].
    GameAction raiseBy(double potFraction) =>
        GameAction.raise(potRaiseTo(game, p, potFraction * sizeScale));
    GameAction openRaise() => GameAction.raise(
      OpenSizing.raiseToFor(game, p, sizeScale: sizeScale, random: _random),
    );

    // Deep-stack discipline (dormant at ≤100 BB): even a loose amateur doesn't
    // ship hundreds of BB in preflop — the deeper the stack, the tighter the
    // range that keeps raising toward a stack-off.
    final deepFactor = StackContext.of(game, p).depthPressure;

    // Facing a 3-bet+: only premiums keep raising; loose amateurs cold-call a
    // touch wider than a pro, but nobody raise-wars junk to all-in.
    if (raises >= 2) {
      final stackOffBase = _stackOff[gameType];
      final vs3betCallBase = _vs3betCall[gameType];
      final stackOff = (stackOffBase + 0.12 * deepFactor).clamp(0.0, 1.0);
      if (s >= stackOff && canRaise) return raiseBy(0.6);
      final vs3Call = (vs3betCallBase - 0.02 * _k * _loose + 0.08 * deepFactor)
          .clamp(0.0, 1.0);
      if (s >= vs3Call) return const GameAction.call();
      return const GameAction.fold();
    }

    // How many opponents have *voluntarily* put money in. Deliberately not
    // "currentBet > 0", which counts the big blind's forced post and makes a
    // single limper look like a multiway pot.
    final alreadyIn = game.players
        .where((x) => !identical(x, p) && !x.hasFolded && x.vpip)
        .length;

    // Facing a single open: 3-bet the top range, flat the (widened) VPIP range.
    if (raises == 1) {
      if (s >= ranges.threeBet && canRaise) return raiseBy(0.6);
      // The button is defended backwards. Heads-up against a lone raiser a rec
      // *under*-defends — it feels like a coin flip with nothing in the middle,
      // so they pass — while the moment the pot goes multiway they *over*-defend,
      // because the price on offer feels like it justifies any two cards. The
      // real edge runs the other way: position heads-up is where the button is
      // worth defending, and a multiway pot is where a weak holding is
      // dominated by three people at once.
      var cut = ranges.vpip;
      if (_isButton(game, p)) {
        cut += (alreadyIn <= 1 ? 0.06 : -0.07) * _k;
      }
      if (s >= cut.clamp(0.0, 1.0)) return const GameAction.call();
      return const GameAction.fold();
    }

    // Unraised.
    // Position and dead money for an unopened pot (see [OpenRanges]). Recs feel
    // this less than a pro does — they under-steal and don't count the antes —
    // so the effect is damped by their incompetence rather than absent.
    var pfrCut = ranges.pfr;
    var vpipCut = ranges.vpip;
    if (raises == 0) {
      // A recreational player's curve from under the gun to the button is much
      // flatter than a pro's — they play roughly the same hands from everywhere,
      // which is one of the clearest tells separating them. That flattening is
      // expressed by their `position_awareness` (0.5 by default against a pro's
      // 0.9) rather than by a separate skill fudge.
      final baseFrac = PreflopRanges.fractionForThreshold(
        ranges.pfr,
        gameType: gameType,
      );
      final open = OpenRanges.forSeat(
        game,
        p,
        base: baseFrac,
        positionAwareness: profile.generalTraits.positionAwareness,
      );
      var shift = open - baseFrac;
      // Tilt and boredom. A recreational player is where this bites hardest —
      // low tilt resistance is most of what makes them recreational — and the
      // *shape* still comes from their tilt characteristic, so a rec with none
      // accumulates pressure and plays exactly as before.
      final mind = mental?.stateFor(p.id);
      if (mind != null) {
        shift += MentalModel.boredom(mind) * 0.06;
        if (mind.isTilted) {
          final t = mind.tiltPressure;
          shift += 0.24 * t * profile.proficiencyOf('Tilt_Blowup');
          shift += 0.22 * t * profile.proficiencyOf('Tilt_Chase');
          shift -= 0.15 * t * profile.proficiencyOf('Tilt_Shutdown');
        }
      }
      if (shift != 0) {
        final vpipFrac = PreflopRanges.fractionForThreshold(
          ranges.vpip,
          gameType: gameType,
        );
        pfrCut = PreflopRanges.thresholdForFraction(
          open.clamp(0.02, 0.90),
          gameType: gameType,
        );
        vpipCut = PreflopRanges.thresholdForFraction(
          (vpipFrac + shift).clamp(0.02, 0.95),
          gameType: gameType,
        );
      }
    }

    // The small blind completing into a multiway limped pot. A rec sees half a
    // bet to call against a pot four or five big blinds deep and treats the
    // price as sufficient on its own, ignoring that they will play every street
    // out of position against several opponents. This is the single most
    // reliable chip leak in a home game, so it is modelled explicitly rather
    // than left to the generic VPIP widening.
    if (raises == 0 && toCall > 0 && toCall <= bb && _isSmallBlind(game, p)) {
      final multiway = alreadyIn >= 2;
      if (multiway && _random.nextDouble() < 0.75 * _k) {
        return const GameAction.call();
      }
    }

    if (toCall == 0) {
      if (s >= pfrCut && p.stack > bb) return openRaise();
      return const GameAction.check();
    }
    // First in / over limpers: raise the PFR range; the rest of the VPIP range
    // limps along (the passive gap), everything else folds.
    if (s >= pfrCut && canRaise) return openRaise();
    if (s >= vpipCut) return const GameAction.call();
    return const GameAction.fold();
  }

  GameAction _postflop(PokerGame game, Player p) {
    final toCall = game.callAmount(p);
    final bb = game.bigBlind;
    final raises = game.raiseCountThisRound;
    final canRaise = p.stack > toCall;
    final onRiver = game.round == BettingRound.river;

    // Deep-stack commitment discipline (dormant ≤100 BB): even a rec doesn't get
    // hundreds of BB in with a marginal hand. deepFactor 0 at ≤100 BB → normal
    // (leaky) play; ramps by ~300 BB. Kept lighter than the pro gate so recs
    // still stack off a touch lighter (they remain the losers).
    final ctx = StackContext.of(game, p);
    final deepFactor = ctx.depthPressure;

    // NB: recreational players are deliberately left overvaluing hands multiway
    // and splashing in deep pots — that's a realistic leak and a big part of why
    // they lose to pros (patching it makes them beat a pro field). Only the pro
    // brain (ProfilePostflopPolicy) gets the multiway/deep-stack discipline.
    final adherence = profile.strategicBaseline.gtoAdherenceWeight;
    final exploit =
        ((1 - adherence) * profile.behavioralModifiers.exploitativeWeight)
            .clamp(0.0, 1.0);
    final sizeScale = profile.behavioralModifiers.riskPremiumCoefficient.clamp(
      0.6,
      1.6,
    );

    // Perceived range: a nit imagines nits (narrow → overfolds to aggression), a
    // station imagines bluffers (wide → calls down light). Pro reads top 40%.
    // Bet being faced as a fraction of the pot — big bets shrink the perceived
    // range (see `HandRange.narrowedBy`). A read-noisy amateur still trails a
    // pro here, but even a station stops crediting an overbet with a wide range.
    final potBeforeCall = game.pot - toCall;
    final betFraction = potBeforeCall > 0 ? toCall / potBeforeCall : 0.0;
    final dead = {...p.hole, ...game.board};
    final perceivedTop = (0.40 - 0.20 * _k * _tight + 0.10 * _k * _loose).clamp(
      0.15,
      0.65,
    );
    final range = HandRange.top(perceivedTop, dead: dead).narrowedBy(
      raiseCount: raises,
      street: game.round,
      betFraction: betFraction,
    );
    final eq = PostflopEquity.equity(
      p.hole,
      game.board,
      range,
      iterations:
          (_equityIterations *
                  equityIterationScale(_tableCountProvider?.call()))
              .round()
              .clamp(20, 1 << 30),
      random: _random,
    );
    // Draw recognition uses the honest equity; decisions use the misread one.
    // Read-noise is the primary, *style-independent* skill dial: even a
    // neutral-style amateur misreads hands, so it trails every pro. Kept
    // moderate — the realism guards below stop it from producing absurd actions
    // (calling off with air, shipping junk) while it still costs EV believably.
    final isDraw = eq >= 0.32 && eq <= 0.55;
    var noisy = (eq + _gaussian() * 0.26 * _k).clamp(0.0, 1.0);

    // Chasing: a real flush or straight draw is overvalued — the rule of four
    // applied on the turn too, when it doubles the truth. The decision equity
    // rises by that overestimate, scaled by this player's optimism.
    final draw = DrawRead.of(p.hole, game.board);
    final drawNow = isDraw || draw.outs >= 4;
    if (draw.isDraw) {
      noisy = (noisy + _quirks.drawOptimism * draw.overestimate).clamp(
        0.0,
        1.0,
      );
    }
    // Cannot lay down a big overpair on a coordinated board.
    final stickyHand =
        _quirks.stickyOverpair &&
        AmateurQuirks.isConnectedOverpair(p.hole, game.board);

    GameAction betBy(double fraction) =>
        GameAction.bet(potBetTo(game, p, fraction));

    GameAction raiseBy(double fraction) =>
        GameAction.raise(potRaiseTo(game, p, fraction));

    // Occasional plausible blunder (bounded), scaled purely by incompetence.
    // Kept believable: a small stab or spew-fold, never a big call-off with air.
    final blunderP = (0.12 * _k).clamp(0.0, 0.08);
    if (_random.nextDouble() < blunderP) {
      if (toCall == 0) {
        return (_random.nextBool() && p.stack > bb)
            ? betBy((0.5 * sizeScale).clamp(0.33, 0.9)) // spazz stab
            : const GameAction.check();
      }
      // Facing a bet: spazz-fold, or a small overcall — never call off a big bet.
      if (toCall > 4 * bb) return const GameAction.fold();
      return _random.nextBool()
          ? const GameAction.fold()
          : const GameAction.call();
    }

    // No bet to face: value-bet or bluff, with style-shifted thresholds.
    if (toCall == 0) {
      // The river bar is higher — thin river value bets just get called by
      // better and bloat the pot into a stack-off, so amateurs value-bet the
      // end more selectively.
      final valueCut =
          ((0.60 - 0.08 * exploit) +
                  0.12 * _k * _tight -
                  0.10 * _k * _loose +
                  (onRiver ? 0.10 : 0.0))
              .clamp(0.40, 0.90);
      final wantsValue = noisy > valueCut;
      // A draw is bet (semi-bluffed) by aggressive players and checked by
      // passive ones — a style, not a skill difference.
      final drawBetWeight = 0.10 + 0.60 * _quirks.drawAggro;
      final bluffChance =
          ((0.10 + 0.30 * exploit) + 0.15 * _k * _loose) *
          ((1 - noisy) * 0.6 + (drawNow ? drawBetWeight : 0.0));
      final wantsBluff = _random.nextDouble() < bluffChance;
      if ((wantsValue || wantsBluff) && p.stack > bb) {
        return betBy(
          _firstInSizeFraction(
            sizeScale: sizeScale,
            onFlop: game.round == BettingRound.flop,
            strongMade: noisy > 0.72,
            strength: noisy,
          ),
        );
      }
      return const GameAction.check();
    }

    // Facing a bet.
    final potOdds = toCall / (game.pot + toCall);
    final commit =
        toCall / (p.stack + toCall); // share of remaining stack risked

    // A rec isn't blind to a villain who just won't stop firing — "that guy
    // bets every street no matter what" is table talk even casual players
    // say out loud — but they're not running `ProfilePostflopPolicy`'s actual
    // range math to act on it (see `barrel_read.dart` for the real-poker
    // rationale shared with the pro brain). A plain, skill-scaled nudge to
    // the call bar is the honest amateur version: noticeably less (lower
    // per-street coefficient than the pro's 0.05) and scaled to ~0 for a true
    // novice (`_k` near 1), not the full reasoned range adjustment.
    final barrelBonus = toCall > 0
        ? (1 - _k) *
              0.035 *
              (barrel.barrelStreets(
                        game,
                        barrel.currentBettor(game, p, toCall),
                      ) -
                      1)
                  .clamp(0, 2)
        : 0.0;

    // The overpair they cannot release: "but I had kings". Calls whatever is
    // bet (the deep-stack commitment gate still applies, so it is a leak, not
    // a spew).
    if (stickyHand && _deepCommitOk(game, p, toCall, eq, deepFactor)) {
      return const GameAction.call();
    }

    // River discipline floor: never call a real bet with a hand that can't beat
    // a pair. Amateurs pay off with weak *made* hands (stations call with a
    // pair), but not with literal air — no calling off with king-high on the
    // end. Uses the actual made hand, so noise can't override it.
    if (onRiver && toCall > bb) {
      final made = HandEvaluator.evaluate([...p.hole, ...game.board]).rank;
      if (made == HandRank.highCard) return const GameAction.fold();
    }

    // Short-stack / committed play: once calling would put more than ~40% of the
    // remaining stack in, amateurs jam or fold — they rarely just flat a big
    // chunk. Continue only with a genuine hand or live draw (honest-equity floor
    // so a noisy read can't ship air), and prefer shoving for the fold equity.
    if (commit > 0.4) {
      final strongEnough = noisy >= 0.45 && eq >= 0.42;
      if (!strongEnough || !_deepCommitOk(game, p, toCall, eq, deepFactor)) {
        return const GameAction.fold();
      }
      return canRaise
          ? GameAction.raise(game.maxRaiseTo(p)) // jam
          : const GameAction.call(); // already facing a (near) all-in
    }

    // Not committed: a value-raise needs *genuine* strength (honest equity), not
    // just a noisy read — so amateurs don't ship weak hands. And don't re-raise
    // into an already-raised pot without a premium: this stops the multi-raise
    // all-in wars with holdings that don't support them.
    final valueRaiseCut =
        ((0.74 - 0.06 * exploit) + 0.12 * _k * _tight - 0.08 * _k * _loose)
            .clamp(0.55, 0.95);
    final wantsValueRaise = noisy > valueRaiseCut && eq > 0.60;
    // Passive players just call a draw; aggressive ones raise it as a
    // semi-bluff.
    final wantsBluffRaise =
        drawNow &&
        raises == 0 &&
        _random.nextDouble() < 0.01 + 0.26 * _quirks.drawAggro + 0.10 * exploit;
    final mayRaise = canRaise && (raises == 0 || eq > 0.80);
    if (mayRaise && (wantsValueRaise || wantsBluffRaise)) {
      final r = raiseBy(
        _quirks.tellScaled((0.5 * sizeScale), noisy).clamp(0.33, 0.9),
      );
      if (_deepCommitOk(game, p, r.amount - p.currentBet, eq, deepFactor)) {
        return r;
      }
    }

    // Discipline leak: stations call a bit below pot odds, nits overfold above —
    // bounded so it stays a believable leak, not a spew.
    var callThreshold =
        (potOdds + 0.10 * _k * _tight - 0.10 * _k * _loose - barrelBonus).clamp(
          0.0,
          1.0,
        );
    // "I'll get paid when it hits": a draw discounts the price of the call,
    // but only against a small bet — nobody fantasises past a pot-sized one.
    if (draw.isDraw) {
      final fantasy =
          1 + 0.6 * _quirks.drawOptimism * (1 - betFraction.clamp(0.0, 1.0));
      callThreshold = (callThreshold / fantasy).clamp(0.0, 1.0);
    }
    final mood = mental?.stateFor(p.id);
    if (mood != null && mood.isTilted) {
      final t = mood.tiltPressure;
      callThreshold =
          (callThreshold -
                  0.18 * t * profile.proficiencyOf('Tilt_Chase') +
                  0.15 * t * profile.proficiencyOf('Tilt_Shutdown'))
              .clamp(0.0, 1.0);
    }
    if (noisy < callThreshold) return const GameAction.fold();
    // The commitment gate applies to *every* call, not just one that crosses the
    // 40%-of-stack branch above. `commit` measures this single call against the
    // remaining stack, so a pot built up over three streets — each call under
    // the threshold — walked past the check entirely and ended in a 300 BB
    // stack-off with trips-and-a-bad-kicker. `_deepCommitOk` measures the
    // *cumulative* commitment, which is the number that actually matters.
    if (!_deepCommitOk(game, p, toCall, eq, deepFactor)) {
      return const GameAction.fold();
    }
    return const GameAction.call();
  }

  /// Deep-stack commitment gate: the larger the fraction of a deep stack an
  /// action commits, the stronger the hand must be. Lighter than the pro gate
  /// (recs stack off a bit looser, staying net losers), dormant at ≤100 BB.
  bool _deepCommitOk(
    PokerGame game,
    Player p,
    int risked,
    double equity,
    double deepFactor,
  ) {
    if (deepFactor <= 0 || risked <= 0) return true;
    final effTotal = p.totalContributed + p.stack;
    if (effTotal <= 0) return true;
    // Same fix as the pro gate (`HeuristicPostflopEvaluator.commitOk`), and
    // for the same reason it has to be pot-relative rather than
    // stack-relative: a hero already pot-committed from a big turn call,
    // facing a short stack's token river shove, was inheriting an equity bar
    // meant for genuinely large bets, because `commitFrac` below is
    // dominated by history, not by what this decision actually risks. Even a
    // rec doesn't need a made hand to call off pennies. A *stack*-relative
    // exemption would also wave through every routine continuation bet deep
    // in a hand (a normal bet is a small fraction of a 300 BB stack even
    // early on) — exactly the "pot built up over three streets, each call
    // under the threshold" spew this gate exists to catch (see the call
    // site's doc). Pot-relative tells a token shove apart from an ordinary
    // bet; stack-relative doesn't.
    final potOddsFrac = game.pot + risked > 0
        ? risked / (game.pot + risked)
        : 0.0;
    if (potOddsFrac < 0.05) return true;
    final commitFrac = ((p.totalContributed + risked) / effTotal).clamp(
      0.0,
      1.0,
    );
    if (commitFrac < 0.32) return true;
    final bar = (0.49 + 0.44 * commitFrac * deepFactor).clamp(0.0, 0.92);
    return equity >= bar;
  }
}
