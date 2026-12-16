import 'package:geolocator/geolocator.dart';

/// What, if anything, stops the app from knowing where the driver is.
enum LocationIssue {
  none,

  /// The phone's Location switch is off.
  serviceOff,

  /// The app has not been allowed location yet; the system dialog can ask.
  permissionDenied,

  /// Location was refused for good; only the app's settings page can fix it.
  permissionBlocked,
}

/// Checks location readiness and takes the driver to whatever fixes it.
class LocationGate {
  const LocationGate();

  /// Never throws: without the location plugin (tests, desktop) it reports
  /// [LocationIssue.none] so nothing nags.
  Future<LocationIssue> check() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return LocationIssue.serviceOff;
      }
      return switch (await Geolocator.checkPermission()) {
        LocationPermission.always ||
        LocationPermission.whileInUse => LocationIssue.none,
        LocationPermission.deniedForever => LocationIssue.permissionBlocked,
        _ => LocationIssue.permissionDenied,
      };
    } catch (_) {
      return LocationIssue.none;
    }
  }

  /// Opens the right place for [issue]: the Location settings screen, the
  /// permission dialog, or the app's settings page.
  Future<void> fix(LocationIssue issue) async {
    try {
      switch (issue) {
        case LocationIssue.serviceOff:
          await Geolocator.openLocationSettings();
        case LocationIssue.permissionDenied:
          await Geolocator.requestPermission();
        case LocationIssue.permissionBlocked:
          await Geolocator.openAppSettings();
        case LocationIssue.none:
          break;
      }
    } catch (_) {
      // No settings screen to open; the home banner stays up instead.
    }
  }
}
