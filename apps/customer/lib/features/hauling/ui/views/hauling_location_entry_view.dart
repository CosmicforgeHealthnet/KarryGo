import 'package:flutter/material.dart';
import '../../data/places_api.dart';
import '../../../journey/ui/journey_location_screen.dart';
import '../../state/hauling_booking_controller.dart';

class HaulingLocationEntryView extends StatelessWidget {
  const HaulingLocationEntryView({
    super.key,
    required this.controller,
    required this.placesApi,
  });
  final HaulingBookingController controller;
  final PlacesApi placesApi;
  @override
  Widget build(BuildContext context) {
    final s = controller.state;
    return JourneyLocationScreen(
      pickup: s.pickupAddress,
      dropoff: s.dropoffAddress,
      pickupLat: s.pickupLat,
      pickupLng: s.pickupLng,
      dropoffLat: s.dropoffLat,
      dropoffLng: s.dropoffLng,
      placesApi: placesApi,
      onPickup: controller.setPickupLocation,
      onDropoff: controller.setDropoffLocation,
      onContinue: controller.checkAvailabilityAndProceed,
      onBack: () => Navigator.pop(context),
      savedLoader: controller.savedLocationsLoader,
      busy: s.isLoading,
      error: s.error,
      delivery: true,
      truck: true,
    );
  }
}
