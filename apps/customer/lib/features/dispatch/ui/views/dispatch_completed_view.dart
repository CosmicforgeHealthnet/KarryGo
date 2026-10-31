import 'package:flutter/material.dart';
import '../../../journey/ui/journey_outcome_screen.dart';
import '../../state/dispatch_booking_controller.dart';

class DispatchCompletedView extends StatelessWidget {
  const DispatchCompletedView({
    super.key,
    required this.controller,
    required this.state,
  });
  final DispatchBookingController controller;
  final DispatchBookingState state;
  @override
  Widget build(BuildContext context) => JourneyOutcomeScreen(
    title: 'Delivery complete.',
    message: 'Everything is at its next stop. Thanks for choosing Karryam.',
    success: true,
    action: 'Back to home',
    onAction: () {
      controller.reset();
      Navigator.maybePop(context);
    },
    fare: state.activeBooking?.displayFareKobo,
    pickup: state.pickupAddress,
    dropoff: state.dropoffAddress,
  );
}
