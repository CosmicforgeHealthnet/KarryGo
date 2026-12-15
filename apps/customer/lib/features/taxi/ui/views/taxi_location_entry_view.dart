import 'package:flutter/material.dart';
import '../../../hauling/data/places_api.dart';
import '../../../journey/ui/journey_location_screen.dart';
import '../../state/taxi_booking_controller.dart';

class TaxiLocationEntryView extends StatelessWidget {
  const TaxiLocationEntryView({
    super.key,
    required this.controller,
    required this.placesApi,
  });
  final TaxiBookingController controller;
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
      onPickup: (a, lat, lng) =>
          controller.setPickup(address: a, lat: lat, lng: lng),
      onDropoff: (a, lat, lng) =>
          controller.setDropoff(address: a, lat: lat, lng: lng),
      onContinue: controller.checkAvailabilityAndQuote,
      onBack: () => Navigator.of(context).maybePop(),
      savedLoader: controller.savedLocationsLoader,
      busy: s.isLoading,
      error: s.error,
      delivery: false,
    );
  }
}
