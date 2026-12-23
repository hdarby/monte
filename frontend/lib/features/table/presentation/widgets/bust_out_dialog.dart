import 'package:material_ui/material_ui.dart';

import 'package:monte/core/domain/ai/player_profile.dart';
import 'package:monte/core/theme/app_theme.dart';
import 'package:monte/features/table/domain/table_snapshot.dart';
import 'package:monte/features/table/presentation/widgets/change_player_dialog.dart';

/// Prompts the player about a busted [seat]: reload its bankroll, or (for a bot)
/// seat a fresh opponent with a real catalog personality and a full stack.
Future<void> showBustOutDialog(
  BuildContext context, {
  required SeatView seat,
  required Set<String?> seatedProfileIds,
  required VoidCallback onReload,
  required void Function(PlayerProfile profile) onReplace,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _BustOutDialog(
      seat: seat,
      seatedProfileIds: seatedProfileIds,
      onReload: onReload,
      onReplace: onReplace,
    ),
  );
}

class _BustOutDialog extends StatelessWidget {
  const _BustOutDialog({
    required this.seat,
    required this.seatedProfileIds,
    required this.onReload,
    required this.onReplace,
  });

  final SeatView seat;
  final Set<String?> seatedProfileIds;
  final VoidCallback onReload;
  final void Function(PlayerProfile profile) onReplace;

  @override
  Widget build(BuildContext context) {
    final isBot = !seat.isHuman;

    return AlertDialog(
      backgroundColor: AppTheme.surface,
      title: Text(seat.isHuman ? 'You busted' : '${seat.name} busted'),
      content: Text(
        seat.isHuman
            ? "You're out of chips. Reload your bankroll to keep playing."
            : '${seat.name} is out of chips. Reload their bankroll, or '
                  'seat a new opponent with a fresh stack.',
        style: const TextStyle(color: Colors.white70),
      ),
      actions: [
        TextButton(
          onPressed: () {
            onReload();
            Navigator.of(context).pop();
          },
          child: Text(seat.isHuman ? 'Reload bankroll' : 'Reload ${seat.name}'),
        ),
        if (isBot)
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.gold,
              foregroundColor: Colors.black,
            ),
            onPressed: () async {
              final profile = await showChangePlayerDialog(
                context,
                seatedProfileIds: seatedProfileIds,
              );
              if (profile == null) return;
              onReplace(profile);
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('Seat new player'),
          ),
      ],
    );
  }
}
