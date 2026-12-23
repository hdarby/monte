import 'package:material_ui/material_ui.dart';

/// Centralised colours and theme for the poker table.
class AppTheme {
  static const felt = Color(0xFF35654D);
  static const feltDark = Color(0xFF234A38);
  static const feltEdge = Color(0xFF6B4423);

  /// Final-table dressing — same seats, cards and chip colours, just a
  /// distinctive red-felt/black-rail table so the moment reads as different
  /// the instant the screen appears, not just via the HUD text above it.
  static const finalTableFelt = Color(0xFF8A1620);
  static const finalTableEdge = Color(0xFF000000);
  static const gold = Color(0xFFE6B655);
  static const chip = Color(0xFFE63946);
  static const surface = Color(0xFF1B2A22);

  /// Darker than [surface] — the backdrop immediately around the table
  /// itself, so the felt reads as a distinct lit object sitting in a dim
  /// room rather than blending into the same panel colour as the header
  /// and side log.
  static const tableBackdrop = Color(0xFF0E1611);

  /// Escalating bet-indicator colours by raise level: blinds/limps keep the
  /// neutral [feltEdge]; the initial raise is [betYellow]; a 3-bet warns in
  /// [warnOrange]; a 4-bet+ alarms in [alarmRed]. Calls take their level's colour.
  static const betYellow = Color(0xFFEBC233);
  static const warnOrange = Color(0xFFE8811E);
  static const alarmRed = Color(0xFFD32F2F);

  /// The one top-lit bevel every rail-derived surface shares — the table
  /// rail, the action bar and its buttons/chips, the standings frame. Each
  /// used to tune its own lighten/darken amount and gradient stops by eye,
  /// which left every "lit from above" surface on screen agreeing on the
  /// *direction* but not the *intensity* — a seam the moment two sat next to
  /// each other. One shared recipe fixes that without flattening each
  /// surface's own base colour.
  static List<Color> railBevel(Color base) => [
    Color.lerp(base, Colors.white, 0.18)!,
    base,
    Color.lerp(base, Colors.black, 0.30)!,
  ];

  /// The stop positions [railBevel]'s three colours sit at — asymmetric on
  /// purpose: the highlight band is narrower than the shadow band, which is
  /// what a real top-lit bevel looks like (light falls off faster than it
  /// fades to shadow).
  static const railBevelStops = [0.0, 0.55, 1.0];

  /// The axis [railBevel] runs along — due north, straight overhead, the
  /// way a real light hung above a table actually is. A horizontal skew
  /// here previously read as the light coming from the northwest instead;
  /// true vertical is what "overhead" actually looks like. Every surface
  /// drawing [railBevel] (and the felt's own sheen, the dealer button, and
  /// the slider thumb — see their own files) should share this exact axis
  /// so the whole table agrees on one light.
  static const railBevelBegin = Alignment(0.0, -1.0);
  static const railBevelEnd = Alignment(0.0, 1.0);

  static ThemeData dark() {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: surface,
      colorScheme: base.colorScheme.copyWith(
        primary: gold,
        secondary: chip,
        surface: surface,
      ),
      textTheme: base.textTheme.apply(
        fontFamily: 'Roboto',
        bodyColor: Colors.white,
        displayColor: Colors.white,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
