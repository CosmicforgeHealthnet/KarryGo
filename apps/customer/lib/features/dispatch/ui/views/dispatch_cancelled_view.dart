import 'package:flutter/material.dart';
import '../../../journey/ui/journey_outcome_screen.dart';
import '../../state/dispatch_booking_controller.dart';
import '../../models/dispatch_models.dart';

class DispatchCancelledView extends StatelessWidget {
  const DispatchCancelledView({
    super.key,
    required this.controller,
    required this.state,
  });
  final DispatchBookingController controller;
  final DispatchBookingState state;
  @override
  Widget build(BuildContext context) {
    final unmatched =
        state.activeBooking?.status == DispatchBookingStatus.unmatched;
    return JourneyOutcomeScreen(
      title: unmatched ? 'No rider found.' : 'Delivery cancelled.',
      message:
          state.error ??
          (unmatched
              ? 'No one accepted this request. You can try again with the same details.'
              : 'This request has been cancelled.'),
      action: 'Try another request',
      onAction: () {
        final prior = state.activeBooking;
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
}
