import 'dart:math' as math;
import 'package:google_maps_flutter/google_maps_flutter.dart';

LatLngBounds dispatchRouteBounds(List<LatLng> points) {
  assert(points.isNotEmpty);
  var south = points.first.latitude, north = south;
  var west = points.first.longitude, east = west;
  for (final p in points.skip(1)) {
    south = math.min(south, p.latitude);
    north = math.max(north, p.latitude);
    west = math.min(west, p.longitude);
    east = math.max(east, p.longitude);
  }
  if (north - south < .004) {
    south = ((north + south) / 2 - .002).clamp(-90, 90);
    north = (south + .004).clamp(-90, 90);
  }
  if (east - west < .004) {
    west = ((east + west) / 2 - .002).clamp(-180, 180);
    east = (west + .004).clamp(-180, 180);
  }
  return LatLngBounds(
    southwest: LatLng(south, west),
    northeast: LatLng(north, east),
  );
}
