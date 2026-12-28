import 'dart:async';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:geolocator/geolocator.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';

/// While the rider is out on a delivery, sends their position every few
/// seconds so the customer can follow it on a map. Quiet: with no location
/// permission, no job, or no signal it simply skips a turn.
class RiderLocationSharer {
  RiderLocationSharer(this.runtime);

  final VendorRuntime runtime;
  Timer? _timer;
  bool _busy = false;
  String? _missionId;
  DateTime? _checkedAt;

  /// The stages in which the rider is on the road.
  static const moving = {
    'ACKNOWLEDGED',
    'EN_ROUTE_PICKUP',
    'ARRIVED_PICKUP',
    'IN_CUSTODY',
    'EN_ROUTE_RECEIVER',
    'ARRIVED_RECEIVER',
    'RETURNING',
  };

  void start() {
    if (runtime.mode == VendorDataMode.mock) return;
    _timer ??= Timer.periodic(const Duration(seconds: 10), (_) => _tick());
    _tick();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _tick() async {
    if (_busy) return;
    _busy = true;
    try {
      // Which job, if any, checked every 30 seconds.
      final now = DateTime.now();
      if (_checkedAt == null ||
          now.difference(_checkedAt!) > const Duration(seconds: 30)) {
        _checkedAt = now;
        _missionId = await _currentMission();
      }
      final id = _missionId;
      if (id == null) return;
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever ||
          !await Geolocator.isLocationServiceEnabled()) {
        return;
      }
      final here = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      );
      await runtime.backend.deliveryApi.request(
        'PUT',
        '/api/v1/vendor/delivery/rider/missions/{missionId}/location',
        pathParameters: {'missionId': id},
        body: VendorPayload({
          'latitude': here.latitude,
          'longitude': here.longitude,
          if (here.accuracy > 0) 'accuracy_m': here.accuracy,
          if (here.heading >= 0 && here.heading <= 360) 'heading': here.heading,
        }),
      );
    } on ApiException catch (e) {
      // The job moved on (finished, handed over): look again next time.
      if (e.statusCode == 404 || e.statusCode == 409) {
        _missionId = null;
        _checkedAt = null;
      }
    } catch (_) {
      // No fix this time; try again on the next tick.
    } finally {
      _busy = false;
    }
  }

  Future<String?> _currentMission() async {
    try {
      final r = await runtime.backend.deliveryApi.request(
        'GET',
        '/api/v1/vendor/delivery/rider/missions/current',
      );
      final id = jsonObject(r.object['mission'])['vendor_mission_id'];
      return moving.contains(r.object['stage']) && id is String ? id : null;
    } catch (_) {
      return null;
    }
  }
}
