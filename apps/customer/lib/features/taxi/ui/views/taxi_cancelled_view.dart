import 'package:flutter/material.dart';
import '../../../journey/ui/journey_outcome_screen.dart';
import '../../state/taxi_booking_controller.dart';

class TaxiCancelledView extends StatelessWidget {
  const TaxiCancelledView({
    super.key,
    required this.controller,
    required this.state,
  });
  final TaxiBookingController controller;
  final TaxiBookingState state;
  @override
  Widget build(BuildContext context) {
    final unmatched = state.activeBooking?.status.name == 'unmatched';
    return JourneyOutcomeScreen(
      title: unmatched ? 'No driver found.' : 'Ride cancelled.',
      message:
          state.error ??
          (unmatched
              ? 'No one accepted this request. You can try again with the same details.'
              : 'This request has been cancelled.'),
      action: 'Try another request',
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
}
