import 'package:geocoding/geocoding.dart' as geo;

import '../../../shared/location_address.dart';

typedef DeviceAddressLookup =
    Future<String?> Function(double latitude, double longitude);

/// Resolves the chosen pin through the platform geocoder, without reading GPS.
Future<String?> lookupDeviceAddress(double latitude, double longitude) async {
  try {
    final geocoder = geo.Geocoding();
    if (!await geocoder.isPresent()) return null;
    final places = await geocoder.placemarkFromCoordinates(latitude, longitude);
    for (final place in places) {
      final address = formatDeviceAddress(place);
      if (address != null) return address;
    }
  } catch (_) {
    // The web lookup or explicit full-address entry remains available.
  }
  return null;
}

String? formatDeviceAddress(geo.Placemark place) {
  final road = place.thoroughfare?.trim() ?? '';
  String? street;
  if (isReadableAddress(road)) {
    final number = place.subThoroughfare?.trim() ?? '';
    street = number.isEmpty || road.startsWith('$number ')
        ? road
        : '$number $road';
  } else if (isReadableAddress(place.street ?? '')) {
    street = place.street!.trim();
  } else if (isReadableAddress(place.name ?? '')) {
    street = place.name!.trim();
  }
  if (street == null) return null;
  final parts = <String>[street];
  for (final raw in [
    place.subLocality,
    place.locality,
    place.administrativeArea,
    place.country,
  ]) {
    final part = raw?.trim() ?? '';
    if (part.isEmpty ||
        parts.any((existing) => existing.toLowerCase() == part.toLowerCase())) {
      continue;
    }
    if (road.isEmpty && street.toLowerCase().contains(part.toLowerCase())) {
      continue;
    }
    parts.add(part);
  }
  return parts.join(', ');
}
