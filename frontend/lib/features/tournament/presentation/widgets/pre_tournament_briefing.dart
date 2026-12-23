import 'package:material_ui/material_ui.dart';
import 'package:monte/core/theme/app_theme.dart';
import 'package:monte/core/util/format.dart';

/// The first thing shown for a fresh tournament: what it costs, what is up for
/// grabs, and which of the player's favorites are in it.
class PreTournamentBriefing extends StatelessWidget {
  const PreTournamentBriefing({
    super.key,
    required this.structureName,
    required this.buyIn,
    required this.entrants,
    required this.favoritesInField,
    required this.onContinue,
  });

  final String structureName;
  final int buyIn;
  final int entrants;

  /// Names of the favorites entered in this field (already filtered to real
  /// entrants, not field-filler).
  final List<String> favoritesInField;
  final VoidCallback onContinue;

  /// Every entrant pays the same buy-in into one pool. The lobby's summary line
  /// uses the same figure.
  int get prizePool => buyIn * entrants;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.black.withValues(alpha: 0.88),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Container(
          margin: const EdgeInsets.all(16),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: const Color(0xFF0a0a0a),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.gold, width: 1.5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                structureName.toUpperCase(),
                style: const TextStyle(
                  color: AppTheme.gold,
                  fontSize: 12,
                  letterSpacing: 2,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 16),
              _line('Buy-in', '\$${formatChips(buyIn)}'),
              _line('Prize pool', '\$${formatChips(prizePool)}', big: true),
              _line('Runners', formatChips(entrants)),
              const SizedBox(height: 16),
              const Divider(color: Colors.white24),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.star, size: 16, color: AppTheme.gold),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      favoritesInField.isEmpty
                          ? 'Your favorites'
                          : 'Your favorites in this field · '
                                '${favoritesInField.length}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (favoritesInField.isEmpty)
                const Text(
                  'None of your favorites are entered.',
                  style: TextStyle(color: Colors.white54, fontSize: 13),
                )
              else
                ConstrainedBox(
                  // Same cap as the favorites box: past 8 it scrolls rather
                  // than pushing the button off the card.
                  constraints: const BoxConstraints(maxHeight: 8 * 24.0),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final n in favoritesInField)
                        SizedBox(
                          height: 24,
                          child: Text(
                            n,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 24),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: onContinue,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Text('Take your seat'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _line(String label, String value, {bool big = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Text(
          label,
          style: const TextStyle(color: Colors.white60, fontSize: 14),
        ),
        const SizedBox(width: 12),
        // Scales down rather than overflowing: a nine-figure pool in a big
        // font must still fit beside its label on a narrow card.
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              value,
              style: TextStyle(
                color: big ? AppTheme.gold : Colors.white,
                fontSize: big ? 22 : 16,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
