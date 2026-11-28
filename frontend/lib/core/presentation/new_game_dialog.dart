import 'package:flutter/material.dart';

import 'package:monte/core/domain/ai/bot_spec.dart';
import 'package:monte/core/presentation/bot_lineup_editor.dart';
import 'package:monte/core/theme/app_theme.dart';

/// Pre-game setup: lets the player set each bot seat's named personality
/// before a fresh game is dealt. Returns the chosen specs in seat order (one
/// per bot, human excluded), or null if the player cancels.
///
/// [title]/[explainer]/[confirmLabel] default to the New Game wording but are
/// overridable — Settings reuses this same dialog (and the same
/// personality-only rule) to make the player fill in newly added seats when
/// the player count goes up, which reads oddly as "New game" / "Deal".
Future<List<BotSpec>?> showNewGameDialog(
  BuildContext context, {
  required List<String> seatNames,
  required List<BotSpec> initial,
  String title = 'New game',
  String explainer = 'Set each opponent, then deal — pick a named Pro or '
      'Home Game personality for every seat.',
  String confirmLabel = 'Deal',
}) {
  return showDialog<List<BotSpec>>(
    context: context,
    builder: (_) => _NewGameDialog(
      seatNames: seatNames,
      initial: initial,
      title: title,
      explainer: explainer,
      confirmLabel: confirmLabel,
    ),
  );
}

class _NewGameDialog extends StatefulWidget {
  const _NewGameDialog({
    required this.seatNames,
    required this.initial,
    required this.title,
    required this.explainer,
    required this.confirmLabel,
  });

  final List<String> seatNames;
  final List<BotSpec> initial;
  final String title;
  final String explainer;
  final String confirmLabel;

  @override
  State<_NewGameDialog> createState() => _NewGameDialogState();
}

class _NewGameDialogState extends State<_NewGameDialog> {
  // Old persisted settings can still hold pre-personalities-only "Custom"
  // seats — `ensureProfiles` assigns those a default personality once here,
  // rather than the editor silently rewriting whatever it's handed.
  late List<BotSpec> _specs = BotLineupEditor.ensureProfiles(widget.initial);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      title: Text(widget.title),
      content: SizedBox(
        width: 660,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.explainer, style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 14),
            Flexible(
              child: SingleChildScrollView(
                child: BotLineupEditor(
                  seatNames: widget.seatNames,
                  specs: _specs,
                  onChanged: (s) => setState(() => _specs = s),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppTheme.gold,
            foregroundColor: Colors.black,
          ),
          onPressed: () => Navigator.pop(context, _specs),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
