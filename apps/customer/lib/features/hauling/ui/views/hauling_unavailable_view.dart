import 'package:flutter/material.dart';
import '../../../journey/ui/journey_outcome_screen.dart';
import '../../state/hauling_booking_controller.dart';

class HaulingUnavailableView extends StatelessWidget {
  const HaulingUnavailableView({
    super.key,
    required this.controller,
    required this.count,
  });
  final HaulingBookingController controller;
  final int count;
  @override
  Widget build(BuildContext context) => JourneyOutcomeScreen(
    title: 'No truck drivers nearby.',
    message:
        'We could not find an available truck driver near your pickup. Try again or choose another pickup.',
    action: 'Try again',
    onAction: controller.startHaulingFlow,
    busy: controller.state.isLoading,
    secondary: 'Change pickup',
    onSecondary: controller.backToLocationEntry,
  );
}
