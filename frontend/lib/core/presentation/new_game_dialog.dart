import 'package:material_ui/material_ui.dart';

import 'package:monte/core/domain/ai/bot_spec.dart';
import 'package:monte/core/domain/engine/game_type.dart';
import 'package:monte/core/presentation/bot_lineup_editor.dart';
import 'package:monte/core/theme/app_theme.dart';

/// What the player chose in [showNewGameDialog]: the lineup, and (when asked)
/// which variant(s) to play.
class NewGameChoice {
  const NewGameChoice({required this.specs, required this.gameFormat});

  /// Bot seat specs in seat order (human excluded).
  final List<BotSpec> specs;

  /// Unchanged from whatever was passed in as [showNewGameDialog]'s
  /// `initialGameFormat` when `askGameFormat` is false — there was nothing to
  /// choose, so nothing could have changed.
  final GameFormat gameFormat;
}

/// Pre-game setup: lets the player set each bot seat's named personality
/// (and, when [askGameFormat] is true, which variant to play) before a fresh
/// game is dealt. Returns the choice, or null if the player cancels.
///
/// [title]/[explainer]/[confirmLabel] default to the New Game wording but are
/// overridable — Settings reuses this same dialog (and the same
/// personality-only rule) to make the player fill in newly added seats when
/// the player count goes up, which reads oddly as "New game" / "Deal", and
/// has no reason to ask about the variant again (`askGameFormat: false`).
Future<NewGameChoice?> showNewGameDialog(
  BuildContext context, {
  required List<String> seatNames,
  required List<BotSpec> initial,
  String title = 'New game',
  String explainer =
      'Set each opponent, then deal — pick a named Pro or '
      'Home Game personality for every seat.',
  String confirmLabel = 'Deal',
  bool askGameFormat = true,
  GameFormat initialGameFormat = GameFormat.holdem,
}) {
  return showDialog<NewGameChoice>(
    context: context,
    builder: (_) => _NewGameDialog(
      seatNames: seatNames,
      initial: initial,
      title: title,
      explainer: explainer,
      confirmLabel: confirmLabel,
      askGameFormat: askGameFormat,
      initialGameFormat: initialGameFormat,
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
    required this.askGameFormat,
    required this.initialGameFormat,
  });

  final List<String> seatNames;
  final List<BotSpec> initial;
  final String title;
  final String explainer;
  final String confirmLabel;
  final bool askGameFormat;
  final GameFormat initialGameFormat;

  @override
  State<_NewGameDialog> createState() => _NewGameDialogState();
}

class _NewGameDialogState extends State<_NewGameDialog> {
  // Old persisted settings can still hold pre-personalities-only "Custom"
  // seats — `ensureProfiles` assigns those a default personality once here,
  // rather than the editor silently rewriting whatever it's handed.
  late List<BotSpec> _specs = BotLineupEditor.ensureProfiles(widget.initial);
  late GameFormat _gameFormat = widget.initialGameFormat;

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
            Text(
              widget.explainer,
              style: const TextStyle(color: Colors.white70),
            ),
            if (widget.askGameFormat) ...[
              const SizedBox(height: 14),
              const Text(
                'Game',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              SegmentedButton<GameFormat>(
                segments: [
                  for (final f in GameFormat.values)
                    ButtonSegment(value: f, label: Text(f.label)),
                ],
                selected: {_gameFormat},
                onSelectionChanged: (s) =>
                    setState(() => _gameFormat = s.first),
              ),
            ],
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
          onPressed: () => Navigator.pop(
            context,
            NewGameChoice(specs: _specs, gameFormat: _gameFormat),
          ),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
