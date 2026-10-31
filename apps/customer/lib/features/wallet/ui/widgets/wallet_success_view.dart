import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';

import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../../../../shared/design/customer_journey.dart';

/// Generic full-screen success view (mockup #11) reused by the funding and
/// withdrawal flows. Shows a check badge, message, and one or two actions.
class WalletSuccessView extends StatelessWidget {
  const WalletSuccessView({
    super.key,
    required this.title,
    required this.message,
    required this.primaryLabel,
    required this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
    this.icon = Icons.check_rounded,
    this.iconColor = CustomerFigmaColors.primary,
  });

  final String title;
  final String message;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final IconData icon;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: customerColor(
        context,
        journeyPaper,
        role: CustomerColorRole.surface,
      ),
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 36, 24, 24),
                child: Column(
                  children: [
                    const Spacer(),
                    const CustomerOutcomeArt(),
                    const SizedBox(height: 28),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: customerTextStyle(context, journeyTitle),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: customerTextStyle(context, journeyBody),
                    ),
                    const SizedBox(height: 40),
                    const Spacer(),
                    JourneyButton(label: primaryLabel, onPressed: onPrimary),
                    if (secondaryLabel != null && onSecondary != null) ...[
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: onSecondary,
                        child: Text(
                          secondaryLabel!,
                          style: TextStyle(
                            color: customerColor(
                              context,
                              journeyInk,
                              role: CustomerColorRole.foreground,
                            ),
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
