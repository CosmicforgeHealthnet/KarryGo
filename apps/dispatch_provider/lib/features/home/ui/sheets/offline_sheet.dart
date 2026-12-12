import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import 'package:flutter/material.dart';
import '../../../../core/theme/theme_extensions.dart';
import '../../../../shared/widgets/journey_icon.dart';

class OfflineSheet extends StatelessWidget {
  const OfflineSheet({
    super.key,
    required this.onGoOnline,
    this.busy = false,
    this.tourTheme,
    this.tourScope,
    this.onlineTourKey,
  });
  final VoidCallback onGoOnline;
  final bool busy;

  /// First-login tour: spotlight the Go online button. Null disables it.
  final TourTheme? tourTheme;
  final String? tourScope;
  final GlobalKey? onlineTourKey;

  @override
  Widget build(BuildContext context) {
    final c = context.palette;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: c.divider),
        boxShadow: c.cardShadow,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: c.surfaceElevated,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Center(
                  child: JourneyIcon(JourneySymbol.route, size: 28),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'You are offline',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Go online to receive delivery requests',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _maybeTourTarget(
            FilledButton(
              onPressed: busy ? null : onGoOnline,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (busy)
                    const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    const Icon(Icons.power_settings_new_rounded, size: 20),
                  const SizedBox(width: 10),
                  Text(busy ? 'Connecting...' : 'Go online'),
                  const SizedBox(width: 16),
                  const Icon(Icons.arrow_forward_rounded, size: 19),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _maybeTourTarget(Widget child) {
    final theme = tourTheme;
    final key = onlineTourKey;
    if (theme == null || key == null) {
      return child;
    }
    return TourTarget(
      tourKey: key,
      scope: tourScope,
      theme: theme,
      title: 'Go online',
      description:
          'Go online to start receiving delivery requests near you. Go offline anytime to stop.',
      targetBorderRadius: BorderRadius.circular(16),
      child: child,
    );
  }
}
