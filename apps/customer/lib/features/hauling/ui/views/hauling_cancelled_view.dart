import 'package:flutter/material.dart';
import '../../../journey/ui/journey_outcome_screen.dart';
import '../../state/hauling_booking_controller.dart';
import '../../models/hauling_models.dart';

class HaulingCancelledView extends StatelessWidget {
  const HaulingCancelledView({
    super.key,
    required this.controller,
    required this.state,
  });
  final HaulingBookingController controller;
  final HaulingBookingState state;
  @override
  Widget build(BuildContext context) {
    final unmatched =
        state.activeBooking?.status == HaulingBookingStatus.unmatched;
    return JourneyOutcomeScreen(
      title: unmatched ? 'No truck found.' : 'Booking cancelled.',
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
}
