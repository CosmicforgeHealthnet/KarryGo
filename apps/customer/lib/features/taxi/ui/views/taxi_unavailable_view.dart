import 'package:flutter/material.dart';
import '../../../journey/ui/journey_outcome_screen.dart';
import '../../state/taxi_booking_controller.dart';

class TaxiUnavailableView extends StatelessWidget {
  const TaxiUnavailableView({
    super.key,
    required this.controller,
    this.message,
  });
  final TaxiBookingController controller;
  final String? message;
  @override
  Widget build(BuildContext context) => JourneyOutcomeScreen(
    title: 'No drivers nearby.',
    message:
        message ??
        'We could not find an available driver near your pickup. Try again or choose another pickup.',
    action: 'Try again',
    onAction: controller.checkAvailabilityAndQuote,
    busy: controller.state.isLoading,
    secondary: 'Change pickup',
    onSecondary: controller.backToLocationEntry,
  );
}
