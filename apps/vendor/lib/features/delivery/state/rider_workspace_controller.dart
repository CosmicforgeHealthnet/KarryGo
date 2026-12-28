import 'package:flutter/foundation.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import 'delivery_attempt.dart';

const riderActions = <String, List<String>>{
  'ASSIGNED': ['acknowledge'],
  'ACKNOWLEDGED': ['start-pickup'],
  'EN_ROUTE_PICKUP': ['arrive-pickup'],
  'ARRIVED_PICKUP': ['complete-pickup'],
  'IN_CUSTODY': ['start-receiver'],
  'EN_ROUTE_RECEIVER': ['arrive-receiver'],
  'ARRIVED_RECEIVER': ['complete-delivery', 'receiver-unavailable'],
  'RECEIVER_UNAVAILABLE': ['start-receiver', 'start-return'],
  'COMPLETED': [],
  'RETURNED': [],
  'PLANNED': [],
  'RETURNING': ['return'],
  'FAILED': [],
  'FALLBACK_STARTED': [],
  'FALLBACK_COMPLETED': [],
};

class RiderWorkspaceController extends ChangeNotifier {
  RiderWorkspaceController(this.runtime, {this.id})
    : attempt = DeliveryAttempt(runtime, 'rider:${id ?? 'availability'}');
  final VendorRuntime runtime;
  final String? id;
  final DeliveryAttempt attempt;
  List<JsonObject> missions = [], branches = [];
  JsonObject? record, availability;

  /// The rider's live pickup code, shown to branch staff before they hand
  /// over the order. Read fresh each time, never stored.
  JsonObject? pickupCode;
  String? pickupCodeError;
  JsonObject? returnCode;
  String? returnCodeError;
  static const pickupStages = {
    'ACKNOWLEDGED',
    'EN_ROUTE_PICKUP',
    'ARRIVED_PICKUP',
  };
  bool loading = false,
      busy = false,
      stale = true,
      disposed = false,
      initialized = false;
  String? error, branchError;

  /// False while Karryam is still reviewing the shop: no branch takes
  /// deliveries until it is approved.
  bool shopOpen = true;
  List<String> get actions =>
      loading || busy || stale || attempt.blocked || attempt.pending != null
      ? []
      : riderActions[record?['stage']] ?? [];
  void emit() {
    if (!disposed) notifyListeners();
  }

  void validateRuntime(JsonObject value) {
    final mission = jsonObject(value['mission']);
    if (!riderActions.containsKey(value['stage']) ||
        value['runtime_version'] is! int ||
        mission['version'] is! int ||
        mission['business_id'] != attempt.app.scope.vendorId ||
        mission['assigned_staff_id'] != attempt.app.auth.session?.staffId ||
        id != null && mission['vendor_mission_id'] != id) {
      throw const FormatException('Incomplete rider mission response');
    }
  }

  void validateAvailability(JsonObject value) {
    if (value['business_id'] != attempt.app.scope.vendorId ||
        value['staff_id'] != attempt.app.auth.session?.staffId ||
        value['version'] is! int ||
        value['version'] < 1 ||
        ![
          'AVAILABLE',
          'OFFLINE',
          'BUSY',
          'SUSPENDED',
        ].contains(value['state'])) {
      throw const FormatException('Incomplete availability response');
    }
  }

  Future<void> _loadPickupCode() async {
    pickupCode = null;
    pickupCodeError = null;
    if (id == null || !pickupStages.contains(record?['stage'])) return;
    try {
      final r = await attempt.app.deliveryApi.request(
        'GET',
        '/api/v1/vendor/delivery/rider/missions/{missionId}/pickup-code',
        pathParameters: {'missionId': id!},
      );
      final otp = r.object['otp'];
      if (otp is String && otp.isNotEmpty) pickupCode = r.object;
    } catch (_) {
      pickupCodeError =
          'Your pickup code could not be loaded. Pull to refresh at the branch.';
    }
  }

  Future<void> _loadReturnCode() async {
    returnCode = null;
    returnCodeError = null;
    if (id == null || record?['stage'] != 'RETURNING') {
      return;
    }
    try {
      final response = await attempt.app.deliveryApi.request(
        'GET',
        '/api/v1/vendor/delivery/rider/missions/{missionId}/return-code',
        pathParameters: {'missionId': id!},
      );
      final otp = response.object['otp'];
      if (otp is! String || otp.isEmpty) {
        throw const FormatException('Missing return code');
      }
      returnCode = response.object;
    } catch (_) {
      returnCodeError =
          'Your return code could not be loaded. Pull to refresh at the branch.';
    }
  }

  /// Tells the server the rider's app is open, so a switched-on rider keeps
  /// counting as free at checkout. Quiet: a failure changes nothing on screen.
  Future<void> checkIn() async {
    if (loading || busy || disposed || id != null) return;
    try {
      final value = (await attempt.app.deliveryApi.request(
        'GET',
        '/api/v1/vendor/delivery/rider/availability',
      )).object;
      validateAvailability(value);
      if (disposed) return;
      availability = value;
      emit();
    } catch (_) {}
  }

  bool _refreshing = false;

  /// True once the first load has finished, whatever its answer.
  bool loadedOnce = false;

  /// [quiet] is the background check for new jobs: nothing on screen
  /// changes until the answer is in, and a failed check is ignored.
  Future<void> load({bool quiet = false}) async {
    if (loading || busy || disposed || _refreshing) return;
    if (quiet) {
      _refreshing = true;
    } else {
      loading = true;
      stale = true;
      error = null;
      emit();
    }
    try {
      if (!initialized) {
        await attempt.restore();
        initialized = true;
      }
      if (id != null) {
        final r = await attempt.app.deliveryApi.request(
          'GET',
          '/api/v1/vendor/delivery/rider/missions/{missionId}',
          pathParameters: {'missionId': id!},
        );
        validateRuntime(r.object);
        record = r.object;
        await _loadPickupCode();
        await _loadReturnCode();
      } else {
        final r = await attempt.app.deliveryApi.request(
          'GET',
          '/api/v1/vendor/delivery/rider/missions',
          query: {'limit': '200'},
        );
        final rows = r.object['vendor_missions'];
        if (rows is! List) {
          throw const FormatException('Incomplete rider mission list');
        }
        missions = rows.map(jsonObject).toList();
        for (final value in missions) {
          validateRuntime(value);
        }
        try {
          availability = (await attempt.app.deliveryApi.request(
            'GET',
            '/api/v1/vendor/delivery/rider/availability',
          )).object;
          validateAvailability(availability!);
        } on ApiException catch (e) {
          if (e.statusCode == 404 && e.code == 'FULFILMENT_NOT_FOUND') {
            availability = null;
          } else {
            rethrow;
          }
        }
        branchError = null;
        try {
          branches = [];
          var offset = 0;
          while (true) {
            final result = await attempt.app.deliveryApi.request(
              'GET',
              '/api/v1/vendor/delivery/rider/branches',
              query: {'limit': '200', 'offset': '$offset'},
            );
            final data = result.object;
            if (data['items'] is! List) {
              throw const FormatException('Incomplete rider branches');
            }
            branches.addAll((data['items'] as List).map(jsonObject));
            shopOpen = data['shop_open'] != false;
            if (data['has_more'] != true) break;
            final next = data['next_offset'];
            if (next is! int || next <= offset) {
              throw const FormatException('Incomplete rider page');
            }
            offset = next;
          }
          if (branches.isEmpty) {
            branchError = shopOpen
                ? 'You haven’t been given a branch yet. Ask your manager to add you to one.'
                : 'Your shop is still being reviewed by Karryam. You can go online once it’s approved.';
          }
        } catch (_) {
          branchError =
              'Could not load your rider branches. Refresh to try again.';
          branches = [];
        }
      }
      stale = false;
    } catch (e) {
      if (!quiet) {
        error = e is ApiException
            ? e.message
            : e is FormatException
            ? 'We could not read the latest details. Pull to refresh and try again.'
            : 'Could not connect. Refresh to continue.';
      }
    } finally {
      loading = false;
      _refreshing = false;
      loadedOnce = true;
      emit();
    }
  }

  Future<bool> execute(
    String action, {
    String? evidence,
    String? method,
    String? credential,
    String? reason,
  }) async {
    if (busy || loading || attempt.blocked || id == null) return false;
    if (attempt.pending == null && !actions.contains(action)) return false;
    if (attempt.pending == null &&
        ['complete-delivery', 'return'].contains(action) &&
        (!['OTP', 'QR'].contains(method) || credential?.isNotEmpty != true)) {
      return false;
    }
    if (attempt.pending == null &&
        action == 'receiver-unavailable' &&
        reason?.trim().isNotEmpty != true) {
      return false;
    }
    busy = true;
    error = null;
    emit();
    final value = await attempt.send(
      method: 'POST',
      path:
          '/api/v1/vendor/delivery/rider/missions/{missionId}/actions/{action}',
      params: {'missionId': id!, 'action': action},
      version: jsonObject(record?['mission'] ?? {})['version'] as int?,
      credential: credential,
      validateResponse: validateRuntime,
      body: {
        if (evidence?.trim().isNotEmpty == true)
          'evidence_ref': evidence!.trim(),
        'method': ?method,
        if (reason?.trim().isNotEmpty == true) 'reason_code': reason!.trim(),
      },
    );
    var success = false;
    if (value != null) {
      try {
        validateRuntime(value);
        record = value;
        await _loadReturnCode();
        success = true;
      } catch (_) {
        error = 'The action was accepted. Refresh to load its latest status.';
      }
    }
    error ??= attempt.error;
    busy = false;
    stale = !success;
    emit();
    return success;
  }

  Future<bool> setAvailability(String branch, String state) async {
    if (busy ||
        loading ||
        stale && attempt.pending == null ||
        attempt.blocked ||
        !['AVAILABLE', 'OFFLINE'].contains(state)) {
      return false;
    }
    if (attempt.pending == null && !branches.any((b) => b['id'] == branch)) {
      return false;
    }
    busy = true;
    error = null;
    emit();
    final value = await attempt.send(
      method: 'PUT',
      path: '/api/v1/vendor/delivery/rider/availability',
      params: {},
      version: availability?['version'] as int? ?? 0,
      body: {'branch_id': branch, 'state': state},
      validateResponse: validateAvailability,
    );
    final success = value != null;
    if (success) availability = value;
    error = attempt.error;
    busy = false;
    stale = !success;
    emit();
    return success;
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}
