import 'package:flutter/material.dart';
import '../../../journey/ui/journey_search_screen.dart';
import '../../state/taxi_booking_controller.dart';

class TaxiSearchingView extends StatelessWidget {
  const TaxiSearchingView({
    super.key,
    required this.controller,
    required this.state,
  });
  final TaxiBookingController controller;
  final TaxiBookingState state;
  @override
  Widget build(BuildContext context) => JourneySearchScreen(
    pickup: state.pickupAddress,
    dropoff: state.dropoffAddress,
    pickupLat: state.pickupLat,
    pickupLng: state.pickupLng,
    dropoffLat: state.dropoffLat,
    dropoffLng: state.dropoffLng,
    onCancel: controller.cancelBooking,
    busy: state.isLoading,
    error: state.error,
    truck: false,
    delivery: false,
  );
}
