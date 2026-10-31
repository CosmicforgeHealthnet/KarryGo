import 'package:flutter/material.dart';
import '../../../journey/ui/journey_outcome_screen.dart';
import '../../state/dispatch_booking_controller.dart';

class DispatchErrorView extends StatelessWidget {
  const DispatchErrorView({
    super.key,
    required this.controller,
    required this.message,
  });
  final DispatchBookingController controller;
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
        controller.startDispatchFlow();
      }
    },
    secondary: 'Back to home',
    onSecondary: () {
      controller.reset();
      Navigator.maybePop(context);
    },
  );
}
