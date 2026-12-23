import 'package:material_ui/material_ui.dart';
import 'package:monte/core/util/format.dart';

/// Shown once when the human busts with a re-entry still available (see
/// `TournamentSnapshot.canReenter`) — the player's only chance to buy back
/// in before the field is resolved headless around them.
class ReentryDialog extends StatelessWidget {
  const ReentryDialog({
    super.key,
    required this.buyIn,
    required this.onReenter,
    required this.onDecline,
  });

  final int buyIn;
  final VoidCallback onReenter;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text("You're out"),
      content: Text(
        'Buy back in for ${formatChips(buyIn)} and take a fresh stack, or '
        'call it here and watch the rest of the field play out.',
      ),
      actions: [
        TextButton(onPressed: onDecline, child: const Text("I'm done")),
        FilledButton(onPressed: onReenter, child: const Text('Re-enter')),
      ],
    );
  }
}
