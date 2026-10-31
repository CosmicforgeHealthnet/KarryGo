import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../state/hauling_booking_controller.dart';

class HaulingPaymentProcessingView extends StatelessWidget {
  const HaulingPaymentProcessingView({super.key, required this.controller});
  final HaulingBookingController controller;
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: Scaffold(
      backgroundColor: customerColor(
        context,
        journeyPaper,
        role: CustomerColorRole.surface,
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(30),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CustomerIcon(CustomerSymbol.truck, size: 64),
                const SizedBox(height: 24),
                Text(
                  'Sending your truck request',
                  style: customerTextStyle(context, journeyTitle),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 18),
                Text(
                  'Your fare is reserved when a driver accepts. We are getting your request ready.',
                  style: customerTextStyle(context, journeyBody),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                LinearProgressIndicator(
                  color: customerColor(
                    context,
                    journeyTeal,
                    role: CustomerColorRole.surface,
                  ),
                  backgroundColor: customerColor(
                    context,
                    Color(0xFFE0EAE5),
                    role: CustomerColorRole.surface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
