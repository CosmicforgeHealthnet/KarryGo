import 'package:flutter/material.dart';
import '../../../journey/ui/journey_outcome_screen.dart';
import '../../state/hauling_booking_controller.dart';

class HaulingErrorView extends StatelessWidget {
  const HaulingErrorView({
    super.key,
    required this.controller,
    required this.message,
  });
  final HaulingBookingController controller;
  final String message;
  @override
  Widget build(BuildContext context) => JourneyOutcomeScreen(
    title: 'We could not complete that.',
    message: message,
    action: 'Review request',
    onAction: () {
      final prior = controller.state.activeBooking;
      if (prior != null) {
        controller.rebookFrom(prior);
      } else {
        controller.reset();
        controller.startHaulingFlow();
      }
    },
    secondary: 'Back to home',
    onSecondary: () {
      controller.reset();
      Navigator.maybePop(context);
    },
  );
}
