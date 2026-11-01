import 'package:flutter/material.dart';
import '../../../journey/ui/journey_outcome_screen.dart';
import '../../state/dispatch_booking_controller.dart';

class DispatchUnavailableView extends StatelessWidget {
  const DispatchUnavailableView({
    super.key,
    required this.controller,
    required this.count,
  });
  final DispatchBookingController controller;
  final int count;
  @override
  Widget build(BuildContext context) => JourneyOutcomeScreen(
    title: 'No riders nearby.',
    message:
        'We could not find an available rider near your pickup. Try again or choose another pickup.',
    action: 'Try again',
    onAction: controller.checkAvailabilityAndProceed,
    busy: controller.state.isLoading,
    secondary: 'Change pickup',
    onSecondary: controller.backToLocationEntry,
  );
}
