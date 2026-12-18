import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../hauling/ui/widgets/hauling_map_widget.dart';

class JourneySearchScreen extends StatelessWidget {
  const JourneySearchScreen({
    super.key,
    required this.pickup,
    required this.dropoff,
    required this.pickupLat,
    required this.pickupLng,
    required this.dropoffLat,
    required this.dropoffLng,
    required this.onCancel,
    this.onEdit,
    this.busy = false,
    this.error,
    this.truck = false,
    this.delivery = false,
  });
  final String pickup, dropoff;
  final double pickupLat, pickupLng, dropoffLat, dropoffLng;
  final Future<void> Function() onCancel;
  final Future<void> Function()? onEdit;
  final bool busy, truck, delivery;
  final String? error;
  Future<void> _cancel(BuildContext context) async {
    final confirmed = await showJourneyConfirm(
      context,
      title: delivery ? 'Cancel this delivery?' : 'Cancel this ride?',
      message:
          'We will stop looking for a ${truck
              ? 'truck driver'
              : delivery
              ? 'rider'
              : 'driver'}.',
      action: 'Cancel request',
      destructive: true,
    );
    if (confirmed) await onCancel();
  }

  Future<void> _edit(BuildContext context) async {
    final confirmed = await showJourneyConfirm(
      context,
      title: 'Change your stops?',
      message:
          'This will cancel the current search so you can update your addresses.',
      action: 'Change stops',
    );
    if (confirmed) await onEdit?.call();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final who = truck
        ? 'truck driver'
        : delivery
        ? 'rider'
        : 'driver';
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: Stack(
          children: [
            Positioned.fill(
              bottom: MediaQuery.sizeOf(context).height * .34,
              child: HaulingMapWidget(
                pickupLatLng: LatLng(pickupLat, pickupLng),
                dropoffLatLng: LatLng(dropoffLat, dropoffLng),
                showControls: false,
              ),
            ),
            // A calm pulse over the map while the request is offered.
            Positioned.fill(
              bottom: MediaQuery.sizeOf(context).height * .34,
              child: IgnorePointer(
                child: Center(child: _SearchPulse(color: colors.primary)),
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    decoration: BoxDecoration(
                      color: colors.surface,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .10),
                          blurRadius: 16,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: IconButton(
                      tooltip: 'Cancel request',
                      onPressed: busy ? null : () => _cancel(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(28),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: .10),
                      blurRadius: 24,
                      offset: const Offset(0, -4),
                    ),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  minimum: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Finding your $who',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.4,
                          color: colors.onSurface,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'We have offered your request to nearby ${who}s. '
                        'This usually takes under a minute.',
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.45,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 16),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: const LinearProgressIndicator(minHeight: 4),
                      ),
                      const SizedBox(height: 18),
                      JourneyRoute(
                        pickup: pickup,
                        dropoff: dropoff,
                        onEdit: onEdit == null || busy
                            ? null
                            : () => _edit(context),
                      ),
                      if (error != null) ...[
                        const SizedBox(height: 14),
                        JourneyNotice(error!, tone: JourneyTone.error),
                      ],
                      const SizedBox(height: 6),
                      Center(
                        child: TextButton(
                          onPressed: busy ? null : () => _cancel(context),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.error,
                          ),
                          child: const Text('Cancel request'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchPulse extends StatefulWidget {
  const _SearchPulse({required this.color});
  final Color color;
  @override
  State<_SearchPulse> createState() => _SearchPulseState();
}

class _SearchPulseState extends State<_SearchPulse>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, _) {
      final t = _controller.value;
      return SizedBox(
        width: 180,
        height: 180,
        child: Stack(
          alignment: Alignment.center,
          children: [
            for (final offset in const [0.0, .5])
              Builder(
                builder: (context) {
                  final v = (t + offset) % 1;
                  return Container(
                    width: 40 + 140 * v,
                    height: 40 + 140 * v,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: widget.color.withValues(alpha: .22 * (1 - v)),
                    ),
                  );
                },
              ),
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                color: widget.color,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 3),
              ),
            ),
          ],
        ),
      );
    },
  );
}
