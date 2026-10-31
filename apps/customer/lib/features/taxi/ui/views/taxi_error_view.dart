import 'package:flutter/material.dart';
import '../../../journey/ui/journey_outcome_screen.dart';
import '../../state/taxi_booking_controller.dart';

class TaxiErrorView extends StatelessWidget {
  const TaxiErrorView({
    super.key,
    required this.controller,
    required this.message,
  });
  final TaxiBookingController controller;
  final String message;
  @override
  Widget build(BuildContext context) => JourneyOutcomeScreen(
    title: 'We could not complete that.',
    message: message,
    action: 'Review request',
    onAction: () {
      controller.startTaxiFlow();
    },
    secondary: 'Back to home',
    onSecondary: () {
      controller.reset();
      Navigator.maybePop(context);
    },
  );
}
