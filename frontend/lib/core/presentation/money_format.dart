import 'package:flutter/widgets.dart';

/// Formats chip amounts as dollars ("$1000"), big blinds ("100 BB"), or bare
/// chip counts ("1000") — a tournament's stack is tournament chips, not real
/// money, so it has no business wearing a "$"; only a cash table's stack is
/// ever actually dollars.
class MoneyFormat {
  const MoneyFormat({
    this.showBigBlinds = false,
    this.bigBlind = 10,
    this.currencySymbol = '\$',
  });

  final bool showBigBlinds;
  final int bigBlind;

  /// Prefixed to a chip amount when not showing big blinds. `''` for a
  /// tournament table, `'\$'` for cash.
  final String currencySymbol;

  String format(int chips) {
    if (!showBigBlinds) return '$currencySymbol$chips';
    final bb = chips / bigBlind;
    final text = bb % 1 == 0 ? bb.toStringAsFixed(0) : bb.toStringAsFixed(1);
    return '$text BB';
  }
}

/// Provides the active [MoneyFormat] to the widget subtree. Widgets read it via
/// [MoneyScope.of]; if no scope is present, a default dollar formatter is used,
/// which keeps widgets renderable in isolation (e.g. in tests).
class MoneyScope extends InheritedWidget {
  const MoneyScope({super.key, required this.format, required super.child});

  final MoneyFormat format;

  static MoneyFormat of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MoneyScope>()?.format ??
      const MoneyFormat();

  @override
  bool updateShouldNotify(MoneyScope oldWidget) =>
      oldWidget.format.showBigBlinds != format.showBigBlinds ||
      oldWidget.format.bigBlind != format.bigBlind ||
      oldWidget.format.currencySymbol != format.currencySymbol;
}
