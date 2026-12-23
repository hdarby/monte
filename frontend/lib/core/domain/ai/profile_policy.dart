import 'dart:math';

import 'package:monte/core/domain/ai/opponent_reads.dart';
import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/domain/ai/player_stats.dart';
import 'package:monte/core/domain/ai/mental_state.dart';
import 'package:monte/core/domain/ai/open_ranges.dart';
import 'package:monte/core/domain/ai/open_sizing.dart';
import 'package:monte/core/domain/ai/trigger_observer.dart';
import 'package:monte/core/domain/ai/preflop_ranges.dart';
import 'package:monte/core/domain/ai/stack_context.dart';
import 'package:monte/core/domain/engine/actions.dart';
import 'package:monte/core/domain/engine/bet_sizing.dart';
import 'package:monte/core/domain/engine/bot.dart';
import 'package:monte/core/domain/engine/decision_policy.dart';
import 'package:monte/core/domain/engine/game.dart';
import 'package:monte/core/domain/engine/hand_strength.dart';
import 'package:monte/core/domain/engine/player.dart';

/// Phase 1 of the player-profile engine: a policy whose **preflop** play is
/// calibrated to the profile's VPIP / PFR / 3-bet targets via [PreflopRanges].
/// Postflop is delegated to the competent heuristic baseline for now (Phase 1 is
/// about realising the preflop frequencies; skill/exploits/triggers come later).
class ProfilePolicy implements DecisionPolicy {
  /// [ranges] lets a caller inject calibrated thresholds (see
  /// `ProfileCalibrator`); when omitted they're derived analytically from the
  /// profile's targets (good for VPIP, looser for PFR/3-bet).
  ///
  /// [postflop] is the brain used once there's a board — inject an
  /// `IsmctsEngine` (depth scaled by `gtoAdherenceWeight`) for skilled play, or
  /// leave it as the fast heuristic baseline (used during calibration, which
  /// only measures preflop frequencies).
  ProfilePolicy(
    this.profile, {
    Random? random,
    PreflopRanges? ranges,
    DecisionPolicy? postflop,
    OpponentReads? reads,
    TriggerObserver? triggers,
    MentalReads? mental,
  }) : _random = random ?? Random(),
       _rangesByType = ByGameType(
         (t) =>
             ranges ??
             PreflopRanges.forTargets(
               vpipTarget: profile.strategicBaseline.vpipTarget,
               pfrTarget: profile.strategicBaseline.pfrTarget,
               threeBetTarget: profile.strategicBaseline.threeBetFrequency,
               gameType: t,
             ),
       ) {
    _reads = reads;
    _triggers = triggers;
    _mental = mental;
    _postflop = postflop ?? BotStrategy(random: _random);
  }

  final PlayerProfile profile;
  final Random _random;

  /// [ranges] (the calibrator override), when given, is only ever Hold'em-
  /// calibrated — there's no Omaha equivalent of `ProfileCalibrator` yet — so
  /// it's reused verbatim for every [GameType] here rather than only
  /// `GameType.holdem`. That's an acceptable gap (an injected override is a
  /// calibration-tooling path, not live play) rather than silently falling
  /// back to the uncalibrated analytic default for Omaha.
  final ByGameType<PreflopRanges> _rangesByType;
  late final OpponentReads? _reads;
  late final DecisionPolicy _postflop;

  /// Records signature moves when they fire (see [TriggerObserver]).
  late final TriggerObserver? _triggers;

  /// How rattled each seat is (see [MentalReads]). Null = nobody tilts.
  late final MentalReads? _mental;

  /// Strength cutoffs for escalated preflop pots. Facing a 3-bet you continue
  /// only with a strong range, and only premiums 4-bet/stack off — otherwise two
  /// "3-bet range" hands raise-war to all-in with junk.
  static final ByGameType<double> _vs3betCall = ByGameType(
    (t) => PreflopRanges.thresholdForFraction(0.055, gameType: t),
  );
  static final ByGameType<double> _stackOff = ByGameType(
    (t) => PreflopRanges.thresholdForFraction(0.025, gameType: t),
  );

  @override
  GameAction decide(PokerGame game, Player p) =>
      game.board.isEmpty ? _preflop(game, p) : _postflop.decide(game, p);

  GameAction _preflop(PokerGame game, Player p) {
    final gameType = game.gameType;
    final ranges = _rangesByType[gameType];
    final s = HandStrength.playability(p);
    final toCall = game.callAmount(p);
    final bb = game.bigBlind;
    final raises = game.raiseCountThisRound;
    final canRaise = p.stack > toCall;

    // The same risk-premium clamp `ProfilePostflopPolicy._sizeFraction` already
    // applies postflop, extended to preflop opens/3-bets: an aggressive
    // personality genuinely raises bigger here too, not just after the flop.
    final sizeScale = profile.behavioralModifiers.riskPremiumCoefficient.clamp(
      0.6,
      1.6,
    );

    // Position and dead money, for an unopened pot. See [OpenRanges]: opening
    // frequency is driven by how many players are still to act, and by how much
    // is already in the middle. The previous model ranked seats by *postflop*
    // order, which made the small blind the tightest seat at the table when
    // preflop it is second to last, and it only applied at all to profiles
    // carrying the Positional_Warfare characteristic. The multiplier averages
    // 1.0 across the table, so this redistributes aggression by seat rather
    // than inventing more of it and the profile's calibrated VPIP/PFR holds.
    var vpipCut = ranges.vpip;
    var pfrCut = ranges.pfr;
    var threeBetCut = ranges.threeBet;
    final posProf = profile.proficiencyOf('Positional_Warfare');
    // Tilt and boredom, applied to the same opening cut the positional model
    // shifts. A rattled player's *shape* of deviation is the characteristic —
    // some come out swinging, some get sticky, some clam up — so a profile with
    // no tilt style accumulates pressure and expresses none of it, and the 154
    // pros who were never given one play exactly as before.
    final mind = _mental?.stateFor(p.id);
    var tiltVpip = 0.0; // extra fraction of hands entered
    var tiltPfr = 0.0; // extra fraction raised (negative = passive)
    if (mind != null) {
      // Boredom is universal and small: everyone gets restless card-dead.
      final bored = MentalModel.boredom(mind) * 0.05;
      tiltVpip += bored;
      tiltPfr += bored * 0.5;

      if (mind.isTilted) {
        final t = mind.tiltPressure;
        final blowup = profile.proficiencyOf('Tilt_Blowup');
        final chase = profile.proficiencyOf('Tilt_Chase');
        final shutdown = profile.proficiencyOf('Tilt_Shutdown');
        if (blowup > 0) {
          // PFR widens *faster* than VPIP: the extra hands arrive raising.
          // Widening entries faster than raises would make a blow-up look like
          // a chaser, which is the one thing it must not.
          tiltVpip += 0.16 * t * blowup;
          tiltPfr += 0.24 * t * blowup;
        }
        if (chase > 0) {
          // Wider, but *passive* — the hands come in calling, not raising.
          tiltVpip += 0.20 * t * chase;
          tiltPfr -= 0.06 * t * chase;
        }
        if (shutdown > 0) {
          tiltVpip -= 0.14 * t * shutdown;
          tiltPfr -= 0.10 * t * shutdown;
        }
      }
    }

    if (raises == 0 && toCall <= bb) {
      // Anchored on the *calibrated* opening cut, not the raw target: the
      // calibrator tunes `_ranges.pfr` to hit a player's stated PFR, and an
      // opening frequency derived straight from `pfrTarget` would ignore it,
      // leaving the calibration loop unable to move opening frequency at all.
      final baseFrac = PreflopRanges.fractionForThreshold(
        ranges.pfr,
        gameType: gameType,
      );
      final open = OpenRanges.forSeat(
        game,
        p,
        base: baseFrac,
        positionAwareness: profile.generalTraits.positionAwareness,
        positionalProficiency: posProf,
      );
      final shift = open - baseFrac;
      if (shift != 0 || tiltVpip != 0 || tiltPfr != 0) {
        // Shift VPIP by the same number of points, so the gap between "hands
        // entered" and "hands raised" stays the player's own — then tilt moves
        // the two independently, which is what makes a chaser look different
        // from a blow-up rather than just looser.
        final vpipFrac = PreflopRanges.fractionForThreshold(
          ranges.vpip,
          gameType: gameType,
        );
        pfrCut = PreflopRanges.thresholdForFraction(
          (open + tiltPfr).clamp(0.02, 0.95),
          gameType: gameType,
        );
        vpipCut = PreflopRanges.thresholdForFraction(
          (vpipFrac + shift + tiltVpip).clamp(0.02, 0.95),
          gameType: gameType,
        );
      }
    }

    // Data-driven exploit (scaled by exploit dial × read confidence): 3-bet
    // lighter against an opener who folds to 3-bets too much, and open wider
    // when the blinds behind fold to steals too much. No read ⇒ no change, so a
    // read-less exploiter plays its calibrated baseline rather than a bad prior.
    if (_reads != null) {
      final exploit =
          ((1 - profile.strategicBaseline.gtoAdherenceWeight) *
                  profile.behavioralModifiers.exploitativeWeight)
              .clamp(0.0, 1.0);
      if (exploit > 0) {
        if (raises == 1) {
          final st = _readOfBiggestBettor(game, p);
          if (st != null && st.established) {
            final w = (exploit * st.confidence).clamp(0.0, 1.0);
            final foldy = st.foldTo3betRate - 0.55; // + folds too much
            threeBetCut = (threeBetCut - foldy * 0.12 * w).clamp(0.0, 1.0);
          }
        } else if (raises == 0) {
          final blind = _blindStealRead(game, p);
          if (blind != null && blind.established) {
            final w = (exploit * blind.confidence).clamp(0.0, 1.0);
            final foldy = blind.foldBlindStealRate - 0.55;
            pfrCut = (pfrCut - foldy * 0.10 * w).clamp(0.0, 1.0);
          }
        }
      }
    }

    // Escalated pots (3-bet/4-bet) stay on a pot fraction: the pot already
    // encodes the opener's size, so a fraction of it *is* a relative raise.
    // `sizeScale` layers personality on top of that relative size.
    GameAction raiseBy(double potFraction) =>
        GameAction.raise(potRaiseTo(game, p, potFraction * sizeScale));

    // A 3-bet's size is not just "the pot" — real players size it off whether
    // they'll have position for the rest of the hand. In position you can
    // control the pot postflop, so a smaller 3-bet (~3x the open) is enough; out
    // of position you can't, so it goes up (~4x) to end the hand more often or
    // charge the caller who does come along. `0.6` (~2.6x) was flat across both
    // and landed under even the in-position number.
    GameAction threeBetVsOpener(Player opener) =>
        raiseBy(OpenRanges.actsAfterPostflop(game, p, opener) ? 0.9 : 1.6);

    // A first-in open has no such anchor — the pot is just the blinds — which is
    // why a pot fraction degenerated into the constant 2.75 BB. Size it from
    // stack depth and dead money instead. See [OpenSizing].
    GameAction openRaise() {
      // Positional_Warfare's narration ("button-and-cutoff-only raise",
      // "fewer players left to get through") is specifically about a late
      // position widening the range — firing on every open regardless of
      // seat (as this used to) claimed that read on early-position opens
      // too, where the positional shift is mean-zero-negative (it *tightens*
      // the range, if anything). Gate on the same lateness the flavor text
      // describes: at most two players left to act behind this seat.
      if (posProf > 0 && OpenRanges.playersBehind(game, p) <= 2) {
        _triggers?.onFired('Positional_Warfare', p.id, game.round);
      }
      return GameAction.raise(
        OpenSizing.raiseToFor(game, p, sizeScale: sizeScale, random: _random),
      );
    }

    // Deep-stack discipline: the deeper the effective stack, the tighter the
    // range willing to put it in preflop. At ~100 BB it's the baseline; by a few
    // hundred BB (early in a tournament) only the very top continues a raise war
    // to stacks — nobody ships 600 BB in the first orbit with AK/QQ. 0 at
    // ≤100 BB (normal play, and every existing test, is unchanged).
    final deepFactor = StackContext.of(game, p).depthPressure;
    final stackOffBase = _stackOff[gameType];
    final stackOff = (stackOffBase + 0.12 * deepFactor).clamp(0.0, 1.0);
    final vs3betCall = (_vs3betCall[gameType] + 0.08 * deepFactor).clamp(
      0.0,
      1.0,
    );

    // Facing a 3-bet or more: only premiums keep raising; a strong-but-not-
    // premium hand flats once; everything else folds. This is what stops the
    // all-in raise wars (and, deep, the first-orbit stack-offs).
    if (raises >= 2) {
      if (s >= stackOff && canRaise) return raiseBy(0.6);
      if (s >= vs3betCall) return const GameAction.call();
      return const GameAction.fold();
    }

    // Facing a single open: 3-bet the top range, flat a *tightened* slice of the
    // VPIP range, otherwise fold.
    //
    // Cold-calling an open is much tighter than opening yourself: you are up
    // against a range that has already shown strength, you are often dominated,
    // and every player still to act can squeeze. Flatting the full opening range
    // here was what pushed half of all flops multiway.
    if (raises == 1) {
      if (s >= threeBetCut && canRaise) {
        final opener = _biggestBettor(game, p);
        return opener == null ? raiseBy(0.9) : threeBetVsOpener(opener);
      }
      // Tilt reaches the cold-call too — and this is the spot where a chaser's
      // character actually lives. First-in on the button it is raise or fold,
      // so a widened *entry* range has nowhere to express itself; facing a
      // raise is where "I am coming along anyway" becomes a real action.
      var callCut = _coldCallCut(game, p, vpipCut);
      if (tiltVpip != 0) {
        final frac = PreflopRanges.fractionForThreshold(
          callCut,
          gameType: gameType,
        );
        callCut = PreflopRanges.thresholdForFraction(
          (frac + tiltVpip).clamp(0.02, 0.95),
          gameType: gameType,
        );
      }
      if (s >= callCut) return const GameAction.call();
      return const GameAction.fold();
    }

    // Unraised.
    if (toCall == 0) {
      // Big blind option: raise the PFR range, else take the free flop.
      if (s >= pfrCut && p.stack > bb) return openRaise();
      return const GameAction.check();
    }
    // Unraised, hero must call the big blind (so hero isn't the BB). Is anyone
    // already limping? A limper is a live opponent who has *acted* and is sitting
    // at exactly the big blind (`hasActedThisRound` excludes the BB, whose blind
    // is forced and whose option is still live).
    final hasLimper = game.players.any(
      (x) =>
          !identical(x, p) &&
          !x.hasFolded &&
          x.hasActedThisRound &&
          x.currentBet == bb,
    );

    // Limp re-raise: the old-school trap. First in from early position with a
    // genuine premium, limp and hope somebody raises so the pot can be
    // re-opened over the top. Only from early position (there has to be someone
    // left to do the raising) and only with a hand happy to play a big pot,
    // which is what stops it being an ordinary open-limp leak. The re-raise half
    // needs no code: the `raises >= 2` branch above already ships premiums.
    final limpTrap = profile.proficiencyOf('Limp_Reraise');
    if (limpTrap > 0 &&
        !hasLimper &&
        s >= stackOffBase &&
        OpenRanges.playersBehind(game, p) >= 4 &&
        _random.nextDouble() < 0.5 * limpTrap) {
      _triggers?.onFired('Limp_Reraise', p.id, game.round);
      return const GameAction.call();
    }

    // A disciplined pro never *open*-limps: first-in it's raise (PFR range) or
    // fold. *Over*-limping — flatting behind an existing limper — is fine, and is
    // where the VPIP≫PFR gap gets realised, so over-limp the rest of the VPIP
    // range only when a limper is already in.
    if (s >= pfrCut && canRaise) return openRaise();
    // Over-limping is cheap, but piling into a family pot with a marginal hand
    // is still how stacks get lost — tighten as the limpers stack up.
    if (hasLimper && s >= _coldCallCut(game, p, vpipCut)) {
      return const GameAction.call();
    }
    return const GameAction.fold();
  }

  /// The strength needed to cold-call, tightened from the opening cut by how
  /// many players are already in and by whether hero will be out of position.
  ///
  /// Keeps pots heads-up far more often, which is both more realistic and what
  /// stops marginal hands building multiway pots they can't win.
  double _coldCallCut(PokerGame game, Player p, double vpipCut) {
    final alreadyIn = game.players
        .where((x) => !identical(x, p) && !x.hasFolded && x.currentBet > 0)
        .length;
    // Each player already committed narrows what is worth calling with.
    var cut = vpipCut + 0.05 + 0.05 * (alreadyIn - 1).clamp(0, 4);

    // Out of position for the whole hand is worth roughly another half-step.
    final n = game.players.length;
    if (n > 1) {
      final heroIdx = game.players.indexOf(p);
      final sbIndex = (game.buttonIndex + 1) % n;
      final rank = ((heroIdx - sbIndex + n) % n) / (n - 1);
      if (rank < 0.5) cut += 0.03;
    }
    return cut.clamp(0.0, 1.0);
  }

  /// The opponent who has put the most chips in this round — the preflop
  /// opener/raiser hero would be 3-betting — or null in an unopened pot.
  Player? _biggestBettor(PokerGame game, Player p) {
    final opps = game.players
        .where((x) => x.inHand && !identical(x, p))
        .toList();
    if (opps.isEmpty) return null;
    opps.sort((a, b) => b.currentBet.compareTo(a.currentBet));
    return opps.first;
  }

  /// The read on [_biggestBettor], or null.
  PlayerStats? _readOfBiggestBettor(PokerGame game, Player p) {
    if (_reads == null) return null;
    final opener = _biggestBettor(game, p);
    return opener == null ? null : _reads.forSeat(opener.id);
  }

  /// The read on the blind seat behind us most likely to fold to a steal — the
  /// big blind (or small blind if we're the button), used to size opens wider.
  PlayerStats? _blindStealRead(PokerGame game, Player p) {
    if (_reads == null) return null;
    final n = game.players.length;
    if (n < 2) return null;
    final bbIndex = (game.buttonIndex + 2) % n;
    final bb = game.players[bbIndex];
    if (identical(bb, p) || bb.hasFolded) return null;
    return _reads.forSeat(bb.id);
  }
}
