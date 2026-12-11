import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../wallet/models/wallet_models.dart';

class JourneyOutcomeScreen extends StatelessWidget {
  const JourneyOutcomeScreen({
    super.key,
    required this.title,
    required this.message,
    required this.action,
    required this.onAction,
    this.success = false,
    this.secondary,
    this.onSecondary,
    this.pickup,
    this.dropoff,
    this.fare,
    this.busy = false,
  });
  final String title, message, action;
  final VoidCallback onAction;
  final bool success, busy;
  final String? secondary, pickup, dropoff;
  final VoidCallback? onSecondary;
  final int? fare;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: customerColor(context, journeyPaper),
    appBar: customerAppBar(context, '', onBack: onSecondary ?? onAction),
    body: LayoutBuilder(
      builder: (context, viewport) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (viewport.maxHeight - 40).clamp(0, double.infinity),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: CustomerOutcomeArt(error: !success)),
              const SizedBox(height: 24),
              Text(
                title,
                textAlign: TextAlign.center,
                style: customerTextStyle(context, journeyTitle),
              ),
              const SizedBox(height: 12),
              Text(
                message,
                textAlign: TextAlign.center,
                style: customerTextStyle(context, journeyBody),
              ),
              if (fare != null && fare! > 0) ...[
                const SizedBox(height: 24),
                Text(
                  'Total paid',
                  textAlign: TextAlign.center,
                  style: customerTextStyle(context, journeyBody),
                ),
                const SizedBox(height: 4),
                Text(
                  formatKobo(fare!),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              if (pickup != null && dropoff != null) ...[
                const SizedBox(height: 24),
                JourneyRoute(pickup: pickup!, dropoff: dropoff!),
              ],
            ],
          ),
        ),
      ),
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            JourneyButton(
              label: action,
              onPressed: busy ? null : onAction,
              busy: busy,
            ),
            if (secondary != null)
              TextButton(
                onPressed: busy ? null : onSecondary,
                child: Text(secondary!),
              ),
          ],
        ),
      ),
    ),
  );
}
