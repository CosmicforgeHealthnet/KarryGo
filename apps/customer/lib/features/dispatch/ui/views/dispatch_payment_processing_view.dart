import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../state/dispatch_booking_controller.dart';

class DispatchPaymentProcessingView extends StatelessWidget {
  const DispatchPaymentProcessingView({super.key, required this.controller});
  final DispatchBookingController controller;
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
                const CustomerIcon(CustomerSymbol.parcel, size: 64),
                const SizedBox(height: 24),
                Text(
                  'Sending your delivery request',
                  style: customerTextStyle(context, journeyTitle),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 18),
                Text(
                  'We are checking your wallet and reserving the fare before looking for a rider.',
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
