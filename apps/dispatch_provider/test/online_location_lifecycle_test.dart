import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:dispatch_provider/features/availability/data/availability_api.dart';
import 'package:dispatch_provider/features/availability/state/availability_controller.dart';

class _Location extends GeolocatorPlatform {
  LocationSettings? settings;
  bool cancelled = false;
  late final stream = StreamController<Position>.broadcast(
    onCancel: () {
      cancelled = true;
    },
  );
  Position get fix => Position(
    latitude: 7,
    longitude: 4,
    timestamp: DateTime.now(),
    accuracy: 8,
    altitude: 0,
    altitudeAccuracy: 1,
    heading: 0,
    headingAccuracy: 1,
    speed: 0,
    speedAccuracy: 1,
  );
  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;
  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async => fix;
  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    settings = locationSettings;
    return stream.stream;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'online Android tracking has a visible service and stops when server reports offline',
    () async {
      final previous = GeolocatorPlatform.instance;
      final location = _Location();
      GeolocatorPlatform.instance = location;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      var serverStatus = 'offline';
      final api = AvailabilityApi(
        const ApiCoreConfig(baseUrl: 'https://example.test'),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/location')) {
            return http.Response(
              '{"success":true,"data":{"updated":true}}',
              200,
            );
          }
          if (request.method == 'PATCH')
            serverStatus = jsonDecode(request.body)['status'];
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {'status': serverStatus, 'verified_to_go_online': true},
            }),
            200,
          );
        }),
      );
      final controller = AvailabilityController(
        api: api,
        getAccessToken: () => 'test-token',
      );
      try {
        await controller.goOnline();
        await Future<void>.delayed(Duration.zero);
        expect(controller.isOnline, isTrue);
        final settings = location.settings as AndroidSettings;
        expect(settings.foregroundNotificationConfig, isNotNull);
        expect(settings.foregroundNotificationConfig!.enableWakeLock, isTrue);
        expect(settings.intervalDuration, const Duration(seconds: 10));
        serverStatus = 'offline';
        await controller.loadAvailability();
        await Future<void>.delayed(Duration.zero);
        expect(controller.isOnline, isFalse);
        expect(location.cancelled, isTrue);
      } finally {
        controller.dispose();
        await location.stream.close();
        GeolocatorPlatform.instance = previous;
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
