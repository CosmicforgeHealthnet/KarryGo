import 'dart:async';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../auth/data/provider_auth_api.dart';
import '../../auth/state/provider_auth_controller.dart';
import '../../../core/alerts/request_alert.dart';
import '../../../core/location/online_location_tracker.dart';
import '../data/provider_api.dart';
import '../models/provider_booking.dart';

@immutable
class ProviderHomeState {
  const ProviderHomeState({
    this.online = false,
    this.isTogglingOnline = false,
    this.offers = const [],
    this.activeBooking,
    this.isActionLoading = false,
    this.error,
    this.notice,
  });

  final bool online;
  final bool isTogglingOnline;

  /// Offers awaiting an answer. The service offers one at a time today, but
  /// this is a list so a future multi-offer server needs no client change.
  final List<ProviderBooking> offers;

  /// The committed ride. Takes over the screen while set.
  final ProviderBooking? activeBooking;

  final bool isActionLoading;
  final String? error;

  /// A transient, non-error message (e.g. "that offer expired").
  final String? notice;

  ProviderHomeState copyWith({
    bool? online,
    bool? isTogglingOnline,
    List<ProviderBooking>? offers,
    ProviderBooking? activeBooking,
    bool clearActiveBooking = false,
    bool? isActionLoading,
    String? error,
    bool clearError = false,
    String? notice,
    bool clearNotice = false,
  }) {
    return ProviderHomeState(
      online: online ?? this.online,
      isTogglingOnline: isTogglingOnline ?? this.isTogglingOnline,
      offers: offers ?? this.offers,
      activeBooking: clearActiveBooking
          ? null
          : (activeBooking ?? this.activeBooking),
      isActionLoading: isActionLoading ?? this.isActionLoading,
      error: clearError ? null : (error ?? this.error),
      notice: clearNotice ? null : (notice ?? this.notice),
    );
  }
}

/// Drives the driver's whole working session: going online, receiving offers,
/// and walking one ride from accept to complete.
class ProviderHomeController extends ChangeNotifier {
  ProviderHomeController({
    required ProviderApi api,
    required ProviderAuthApi authApi,
    required ProviderAuthController authController,
  }) : _api = api,
       _authApi = authApi,
       _auth = authController;

  final ProviderApi _api;
  final ProviderAuthApi _authApi;
  final ProviderAuthController _auth;

  Timer? _pollTimer;
  Timer? _heartbeatTimer;
  final _requestAlert = RequestAlert();
  final _alertedRequestIds = <String>{};
  final _location = OnlineLocationTracker(appName: 'Karryam Driver');
  DateTime? _lastHeartbeatAt;

  ProviderHomeState _state = const ProviderHomeState();
  ProviderHomeState get state => _state;

  /// Guards the poll: one request in flight at a time, and any response
  /// fetched before a local mutation (accept/reject/complete) is dropped —
  /// otherwise a poll started just before an accept lands after it and
  /// re-shows the offer the driver already answered.
  bool _pollInFlight = false;
  int _generation = 0;

  void _bump() => _generation++;

  void _emit(ProviderHomeState next) {
    _syncRequestAlert(next);
    _state = next;
    notifyListeners();
  }

  /// Rings for a request the driver hasn't been alerted about yet, and stops
  /// once nothing is waiting (accepted, declined, expired) or they go offline.
  void _syncRequestAlert(ProviderHomeState next) {
    final waiting = {for (final b in next.offers) b.id};
    if (waiting.isEmpty || !next.online) {
      _requestAlert.stop();
      return;
    }
    final fresh = waiting.difference(_alertedRequestIds);
    if (fresh.isNotEmpty) {
      _alertedRequestIds.addAll(fresh);
      _requestAlert.start();
    }
  }

  String? _token() => _auth.state.accessToken;

  // ─── Location ──────────────────────────────────────────────────────────────

  /// A recent real GPS fix. Never invent a position for matching or tracking.
  Future<
    ({double lat, double lng, double heading, double speed, double accuracy})
  >
  _position() async {
    final streamed = _location.recentPosition;
    if (streamed != null) {
      return (
        lat: streamed.latitude,
        lng: streamed.longitude,
        heading: streamed.heading,
        speed: streamed.speed,
        accuracy: streamed.accuracy,
      );
    }
    try {
      var permission = await Permission.locationWhenInUse.status;
      if (!permission.isGranted && !permission.isLimited) {
        permission = await Permission.locationWhenInUse.request();
      }
      if (!permission.isGranted && !permission.isLimited) {
        throw const ApiException(
          code: 'LOCATION_REQUIRED',
          message: 'Turn on Location and allow location access to go online.',
        );
      }
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const ApiException(
          code: 'LOCATION_REQUIRED',
          message: 'Turn on Location and allow location access to go online.',
        );
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      return (
        lat: pos.latitude,
        lng: pos.longitude,
        heading: pos.heading,
        speed: pos.speed,
        accuracy: pos.accuracy,
      );
    } on ApiException {
      rethrow;
    } catch (_) {
      throw const ApiException(
        code: 'LOCATION_UNAVAILABLE',
        message: 'Could not get your location. Turn on Location and try again.',
      );
    }
  }

  // ─── Session start ─────────────────────────────────────────────────────────

  /// Called when the home screen opens. Restores whether the driver was left
  /// online and re-adopts any ride still in progress, so force-quitting the
  /// app mid-trip does not strand a passenger.
  Future<void> initialize() async {
    final token = _token();
    if (token == null) return;
    try {
      final availability = await _api.getAvailability(accessToken: token);
      _emit(_state.copyWith(online: availability.online));
      if (availability.online) _startHeartbeat();
    } on ApiException {
      // Non-fatal: the toggle simply shows offline until the driver taps it.
    }
    await refreshBookings();
    _startPolling();
  }

  // ─── Online / offline ──────────────────────────────────────────────────────

  /// Called after the driver goes online from the app; the home screen uses it
  /// for the once-a-day fuel price prompt.
  VoidCallback? onWentOnline;

  /// Sends the driver's fuel price with their current location. Returns an
  /// error message, or null when it was sent (or already sent today).
  Future<String?> reportFuelPrice(FuelPriceEntry entry) async {
    final token = _token();
    if (token == null) return 'Please sign in again.';
    try {
      final pos = await _position();
      await _api.reportFuelPrice(
        accessToken: token,
        fuelType: entry.fuelType.wire,
        pricePerLitreKobo: entry.pricePerLitreKobo,
        lat: pos.lat,
        lng: pos.lng,
      );
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'We could not send your fuel price. Please try again.';
    }
  }

  Future<void> setOnline(bool online) async {
    final token = _token();
    if (token == null) return;

    _emit(
      _state.copyWith(
        isTogglingOnline: true,
        clearError: true,
        clearNotice: true,
      ),
    );
    try {
      final pos = online ? await _position() : null;
      final next = await _api.setAvailability(
        accessToken: token,
        online: online,
        lat: pos?.lat,
        lng: pos?.lng,
        heading: pos?.heading ?? 0,
        speed: pos?.speed ?? 0,
        accuracy: pos?.accuracy ?? 0,
      );
      _emit(_state.copyWith(online: next.online, isTogglingOnline: false));
      if (next.online) {
        _startHeartbeat();
        _startPolling();
        onWentOnline?.call();
      } else {
        _stopHeartbeat();
      }
    } on ApiException catch (e) {
      // Going online is gated on compliance and an active vehicle; the
      // service's own message names the specific reason, so surface it
      // verbatim rather than a generic failure.
      _emit(_state.copyWith(isTogglingOnline: false, error: e.message));
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(
      const Duration(seconds: 25),
      (_) => _sendHeartbeat(),
    );
    _sendHeartbeat();
    // Keeps the app running with the screen off; a fix also covers a beat
    // the timer missed while the OS held it back.
    _location.start(
      onFix: () {
        final last = _lastHeartbeatAt;
        if (last == null ||
            DateTime.now().difference(last) > const Duration(seconds: 20)) {
          _sendHeartbeat();
        }
      },
    );
  }

  void _stopHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _lastHeartbeatAt = null;
    _location.stop();
  }

  bool _heartbeatInFlight = false;
  Future<void> _sendHeartbeat() async {
    final token = _token();
    if (token == null) return;
    if (_heartbeatInFlight) return;
    _heartbeatInFlight = true;
    _lastHeartbeatAt = DateTime.now();
    try {
      final pos = await _position();
      await _api.heartbeat(
        accessToken: token,
        lat: pos.lat,
        lng: pos.lng,
        heading: pos.heading,
        speed: pos.speed,
        accuracy: pos.accuracy,
        onTrip: _state.activeBooking != null,
      );
    } on ApiException catch (e) {
      if (_isNotOnline(e) && _state.online) {
        // The server dropped us (the app was backgrounded past the online
        // TTL). Showing "online" while refusing every beat would leave the
        // driver silently receiving nothing, so go back online properly.
        await _recoverOnline();
      }
      if (e.code == 'LOCATION_REQUIRED' || e.code == 'LOCATION_UNAVAILABLE') {
        _emit(_state.copyWith(error: e.message));
      }
      // Any other missed beat is recoverable: the online TTL outlives one
      // interval.
    } finally {
      _heartbeatInFlight = false;
    }
  }

  static bool _isNotOnline(ApiException e) =>
      e.code == 'NOT_ONLINE' ||
      (e.statusCode == 400 &&
          e.message.toLowerCase().contains('not currently online'));

  bool _recovering = false;

  /// Re-runs the go-online gate after the server expired our online status.
  /// If the gate now refuses (licence lapsed, vehicle deactivated, outside a
  /// service area), the app shows offline with the server's reason instead
  /// of pretending to be online.
  Future<void> _recoverOnline() async {
    if (_recovering) return;
    final token = _token();
    if (token == null) return;
    _recovering = true;
    try {
      final pos = await _position();
      final next = await _api.setAvailability(
        accessToken: token,
        online: true,
        lat: pos.lat,
        lng: pos.lng,
        heading: pos.heading,
        speed: pos.speed,
        accuracy: pos.accuracy,
      );
      if (!next.online) _goneOffline('You were set offline.');
    } on ApiException catch (e) {
      _goneOffline('You are offline: ${e.message}');
    } finally {
      _recovering = false;
    }
  }

  void _goneOffline(String message) {
    _stopHeartbeat();
    _emit(_state.copyWith(online: false, error: message));
  }

  /// Reconciles the online toggle with the server, e.g. when the app returns
  /// to the foreground. Restores availability the server expired while the
  /// app was in the background, and refreshes offers and the active ride.
  Future<void> resync() async {
    final token = _token();
    if (token == null) return;
    if (_state.online) {
      try {
        final availability = await _api.getAvailability(accessToken: token);
        if (!availability.online) {
          await _recoverOnline();
        } else if (_heartbeatTimer == null) {
          _startHeartbeat();
        }
      } on ApiException {
        // Offline network: the next heartbeat will reconcile.
      }
    }
    await refreshBookings();
  }

  // ─── Offers + active ride ──────────────────────────────────────────────────

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 4),
      (_) => refreshBookings(),
    );
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> refreshBookings() async {
    if (_pollInFlight) return;
    final token = _token();
    if (token == null) return;

    _pollInFlight = true;
    final generation = _generation;
    try {
      final bookings = await _api.listActiveBookings(accessToken: token);
      if (generation != _generation) return;

      final offers = bookings.where((b) => b.status.isOffer).toList();
      ProviderBooking? active;
      for (final b in bookings) {
        if (b.status.isActive) {
          active = b;
          break;
        }
      }

      // A ride that vanished from the list while we held it locally was
      // ended by someone else (customer cancel, or an operator). Say so
      // rather than silently dropping the driver back to the dashboard.
      final hadActive = _state.activeBooking;
      final endedElsewhere = hadActive != null && active == null;

      _emit(
        _state.copyWith(
          offers: offers,
          activeBooking: active,
          clearActiveBooking: active == null,
          notice: endedElsewhere
              ? 'That trip was ended by the customer.'
              : null,
          clearNotice: !endedElsewhere,
        ),
      );
    } on ApiException {
      // Transient: the next tick retries rather than tearing down the screen.
    } finally {
      _pollInFlight = false;
    }
  }

  Future<bool> acceptOffer(String bookingId) =>
      _act(() => _api.accept(accessToken: _token()!, bookingId: bookingId));

  Future<bool> rejectOffer(String bookingId) =>
      _act(() => _api.reject(accessToken: _token()!, bookingId: bookingId));

  Future<bool> markEnRoutePickup() => _actOnActive(
    (token, id) => _api.markEnRoutePickup(accessToken: token, bookingId: id),
  );

  Future<bool> markArrived() => _actOnActive(
    (token, id) => _api.markArrived(accessToken: token, bookingId: id),
  );

  Future<bool> verifyPickup(String code) => _actOnActive(
    (token, id) =>
        _api.verifyPickup(accessToken: token, bookingId: id, code: code),
  );

  Future<bool> verifyDelivery(String code) => _actOnActive(
    (token, id) =>
        _api.verifyDelivery(accessToken: token, bookingId: id, code: code),
  );

  Future<bool> startTrip() => _actOnActive(
    (token, id) => _api.startTrip(accessToken: token, bookingId: id),
  );

  Future<bool> cancelTrip({String reason = 'driver_cancelled'}) => _actOnActive(
    (token, id) =>
        _api.cancel(accessToken: token, bookingId: id, reason: reason),
  );

  Future<bool> completeTrip() {
    final booking = _state.activeBooking;
    if (booking == null) return Future.value(false);
    return _actOnActive(
      (token, id) => _api.completeTrip(
        accessToken: token,
        bookingId: id,
        // The service recomputes the final fare from these; sending the
        // quoted values keeps a dev run honest without inventing telemetry
        // this build does not yet collect per trip.
        actualDistanceKm: booking.distanceKm ?? 0,
        actualDurationMin: booking.durationMinutes ?? 0,
      ),
    );
  }

  Future<bool> _actOnActive(
    Future<ProviderBooking> Function(String token, String bookingId) action,
  ) {
    final booking = _state.activeBooking;
    if (booking == null) return Future.value(false);
    return _act(() => action(_token()!, booking.id));
  }

  /// Runs one lifecycle call, folding the result back into state. Returns
  /// whether it succeeded so a screen can decide whether to navigate.
  Future<bool> _act(Future<ProviderBooking> Function() action) async {
    if (_token() == null) {
      await _auth.handleAuthFailure();
      return false;
    }
    _emit(
      _state.copyWith(
        isActionLoading: true,
        clearError: true,
        clearNotice: true,
      ),
    );
    try {
      final booking = await action();
      _bump();
      _applyBooking(booking);
      return true;
    } on ApiException catch (e) {
      _bump();
      _emit(_state.copyWith(isActionLoading: false, error: e.message));
      // An offer that expired or was reassigned is gone: drop it locally so
      // the driver is not left tapping a dead card. A genuinely live one
      // reappears on the next poll.
      unawaited(refreshBookings());
      return false;
    }
  }

  void _applyBooking(ProviderBooking booking) {
    if (booking.stops.isEmpty) {
      final known = [
        if (_state.activeBooking != null) _state.activeBooking!,
        ..._state.offers,
      ].where((b) => b.id == booking.id && b.stops.isNotEmpty);
      if (known.isNotEmpty) booking = booking.withStops(known.first.stops);
    }
    if (booking.status.isTerminal) {
      _emit(
        _state.copyWith(
          isActionLoading: false,
          clearActiveBooking: true,
          offers: _state.offers.where((o) => o.id != booking.id).toList(),
        ),
      );
      return;
    }
    _emit(
      _state.copyWith(
        isActionLoading: false,
        activeBooking: booking.status.isActive ? booking : null,
        clearActiveBooking: !booking.status.isActive,
        offers: _state.offers.where((o) => o.id != booking.id).toList(),
      ),
    );
  }

  // ─── Parcel opt-in ─────────────────────────────────────────────────────────

  /// Toggles whether this driver may be matched to package deliveries.
  Future<void> setAcceptsParcels(bool accepts) async {
    final token = _token();
    if (token == null) return;
    try {
      final provider = await _authApi.setParcelPreference(
        accessToken: token,
        acceptsParcels: accepts,
      );
      _auth.applyProviderUpdate(provider);
    } on ApiException catch (e) {
      _emit(_state.copyWith(error: e.message));
    }
  }

  void clearError() => _emit(_state.copyWith(clearError: true));
  void clearNotice() => _emit(_state.copyWith(clearNotice: true));

  /// Stops all timers — called on sign-out so a stale session cannot keep
  /// heartbeating the driver online.
  void stop() {
    _bump();
    _stopPolling();
    _stopHeartbeat();
    _emit(const ProviderHomeState());
  }

  @override
  void dispose() {
    _requestAlert.stop();
    _stopPolling();
    _stopHeartbeat();
    super.dispose();
  }
}
