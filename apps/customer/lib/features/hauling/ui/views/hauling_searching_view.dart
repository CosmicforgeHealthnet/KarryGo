import 'package:flutter/material.dart';
import '../../../journey/ui/journey_search_screen.dart';
import '../../state/hauling_booking_controller.dart';

class HaulingSearchingView extends StatelessWidget {
  const HaulingSearchingView({
    super.key,
    required this.controller,
    required this.state,
  });
  final HaulingBookingController controller;
  final HaulingBookingState state;
  @override
  Widget build(BuildContext context) => JourneySearchScreen(
    pickup: state.pickupAddress,
    dropoff: state.dropoffAddress,
    pickupLat: state.pickupLat,
    pickupLng: state.pickupLng,
    dropoffLat: state.dropoffLat,
    dropoffLng: state.dropoffLng,
    onCancel: () =>
        controller.cancelBooking(reason: 'Customer cancelled during search'),
    onEdit: controller.editDestinationDuringSearch,
    busy: state.isLoading,
    error: state.error,
    truck: true,
    delivery: true,
  );
}
