import '../../auth/data/customer_auth_api.dart';
import '../../hauling/data/places_api.dart';
import '../state/commerce_controller.dart';

/// What every commerce screen needs, passed down as one value.
class CommerceScope {
  const CommerceScope({
    required this.controller,
    required this.authApi,
    required this.placesApi,
  });

  final CommerceController controller;
  final CustomerAuthApi authApi;
  final PlacesApi placesApi;
}
