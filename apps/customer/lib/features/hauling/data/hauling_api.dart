import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:http/http.dart' as http;

import '../models/hauling_models.dart';

class HaulingApi {
  HaulingApi({
    required ApiCoreConfig config,
    http.Client? client,
    this.onAuthFailure,
  }) : _config = config,
       _client = client ?? http.Client();

  final ApiCoreConfig _config;
  final http.Client _client;

  /// Called whenever a request fails with an authentication error (401 /
  /// unauthorized). Used to drive a global logout when a session expires or is
  /// revoked while the user is active in the app.
  final void Function()? onAuthFailure;

  // ─── Availability ──────────────────────────────────────────────────────────

  Future<AvailabilityResult> checkAvailability({
    required String accessToken,
  }) async {
    final data = await _sendJson(
      'GET',
      '/customer/availability',
      accessToken: accessToken,
    );
    return AvailabilityResult.fromJson(data);
  }

  // ─── Fare estimate ─────────────────────────────────────────────────────────

  Future<FareEstimate> estimateFare({
    required double pickupLat,
    required double pickupLng,
    required double dropoffLat,
    required double dropoffLng,
    required int cargoWeightKg,
    int helperCount = 0,
  }) async {
    final data = await _sendJson(
      'POST',
      '/customer/bookings/estimate',
      body: {
        'pickup_lat': pickupLat,
        'pickup_lng': pickupLng,
        'dropoff_lat': dropoffLat,
        'dropoff_lng': dropoffLng,
        'cargo_weight_kg': cargoWeightKg,
        'helper_count': helperCount,
      },
    );
    return FareEstimate.fromJson(data);
  }

  // ─── Provider + truck info (for customer display) ──────────────────────────

  /// The driver assigned to [bookingId], or null while none is assigned.
  Future<ProviderSnapshot?> getBookingProvider({
    required String accessToken,
    required String bookingId,
  }) async {
    final data = await _getOrNullWhenMissing(
      '/customer/bookings/$bookingId/provider',
      accessToken,
    );
    return data == null ? null : ProviderSnapshot.fromJson(data);
  }

  /// The truck assigned to [bookingId], or null while none is assigned.
  Future<TruckSnapshot?> getBookingTruck({
    required String accessToken,
    required String bookingId,
  }) async {
    final data = await _getOrNullWhenMissing(
      '/customer/bookings/$bookingId/truck',
      accessToken,
    );
    return data == null ? null : TruckSnapshot.fromJson(data);
  }

  Future<Map<String, dynamic>?> _getOrNullWhenMissing(
    String path,
    String accessToken,
  ) async {
    try {
      return await _sendJson('GET', path, accessToken: accessToken);
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  // ─── Bookings ──────────────────────────────────────────────────────────────

  Future<HaulageBooking> createBooking({
    required String accessToken,
    required String pickupAddress,
    required double pickupLat,
    required double pickupLng,
    required String dropoffAddress,
    required double dropoffLat,
    required double dropoffLng,
    required String preferredTruckType,
    required int cargoWeightKg,
    String cargoDescription = '',
    bool requiresHelpers = false,
    int helperCount = 0,
    String weightCategory = '',
    String receiverName = '',
    String receiverPhone = '',
    String packageContent = '',
    String packageSize = '',
    bool isFragile = false,
    String paymentMethod = 'wallet',
    DateTime? scheduledAt,
    String? idempotencyKey,
  }) async {
    final body = <String, dynamic>{
      'pickup_address': pickupAddress,
      'pickup_lat': pickupLat,
      'pickup_lng': pickupLng,
      'dropoff_address': dropoffAddress,
      'dropoff_lat': dropoffLat,
      'dropoff_lng': dropoffLng,
      'preferred_truck_type': preferredTruckType,
      'cargo_weight_kg': cargoWeightKg,
      'cargo_description': cargoDescription,
      'requires_helpers': requiresHelpers,
      'helper_count': helperCount,
      'weight_category': weightCategory,
      'receiver_name': receiverName,
      'receiver_phone': receiverPhone,
      'package_content': packageContent,
      'package_size': packageSize,
      'is_fragile': isFragile,
      'payment_method': paymentMethod,
    };
    if (scheduledAt != null) {
      body['scheduled_at'] = scheduledAt.toUtc().toIso8601String();
    }
    final data = await _sendJson(
      'POST',
      '/customer/bookings',
      accessToken: accessToken,
      body: body,
      headers: {'Idempotency-Key': ?idempotencyKey},
    );
    return HaulageBooking.fromJson(data);
  }

  Future<BookingReview> submitReview({
    required String accessToken,
    required String bookingId,
    required int rating,
    String reviewText = '',
    bool? recommendsDriver,
  }) async {
    final body = <String, dynamic>{'rating': rating, 'review_text': reviewText};
    if (recommendsDriver != null) {
      body['recommends_driver'] = recommendsDriver;
    }
    final data = await _sendJson(
      'POST',
      '/customer/bookings/$bookingId/review',
      accessToken: accessToken,
      body: body,
    );
    return BookingReview.fromJson(data);
  }

  /// The customer's own review for a booking, or null when they haven't
  /// reviewed it yet (backend returns 404 in that case).
  Future<BookingReview?> getReviewForBooking({
    required String accessToken,
    required String bookingId,
  }) async {
    try {
      final data = await _sendJson(
        'GET',
        '/customer/bookings/$bookingId/review',
        accessToken: accessToken,
      );
      return BookingReview.fromJson(data);
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<HaulageBooking> getBooking({
    required String accessToken,
    required String bookingId,
  }) async {
    final data = await _sendJson(
      'GET',
      '/customer/bookings/$bookingId',
      accessToken: accessToken,
    );
    return HaulageBooking.fromJson(data);
  }

  Future<List<HaulageBooking>> listBookings({
    required String accessToken,
    int limit = 20,
    int offset = 0,
  }) async {
    final raw = await _sendJsonList(
      'GET',
      '/customer/bookings?limit=$limit&offset=$offset',
      accessToken: accessToken,
    );
    return raw
        .map(
          (e) => HaulageBooking.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList();
  }

  /// Live location of the assigned provider for a booking (driver map marker).
  /// The driver's waiting time and fee so far on this booking.
  Future<HaulingWaiting> getWaiting({
    required String accessToken,
    required String bookingId,
  }) async {
    final data = await _sendJson(
      'GET',
      '/customer/bookings/$bookingId/waiting',
      accessToken: accessToken,
    );
    return HaulingWaiting.fromJson(data);
  }

  Future<ProviderLocation> getBookingLocation({
    required String accessToken,
    required String bookingId,
  }) async {
    final data = await _sendJson(
      'GET',
      '/customer/bookings/$bookingId/location',
      accessToken: accessToken,
    );
    return ProviderLocation.fromJson(data);
  }

  /// Mints a single-use-window token for the live-track websocket. Returns
  /// null when the booking is not trackable, so the caller keeps polling.
  Future<String?> fetchTrackToken({
    required String accessToken,
    required String bookingId,
  }) async {
    try {
      final data = await _sendJson(
        'POST',
        '/customer/bookings/$bookingId/track-token',
        accessToken: accessToken,
      );
      final token = data['token'];
      return token is String && token.isNotEmpty ? token : null;
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  /// The websocket URL that streams the assigned driver's live position.
  ///
  /// [trackToken] comes from [fetchTrackToken]; the service no longer accepts
  /// the access token here. Returns null when the base URL is not http(s).
  Uri? bookingTrackUri({
    required String trackToken,
    required String bookingId,
  }) {
    final base = Uri.tryParse(_config.baseUrl);
    if (base == null || !base.hasScheme) return null;

    final scheme = base.scheme == 'https' ? 'wss' : 'ws';
    final path = '${base.path}/customer/bookings/$bookingId/track'.replaceAll(
      '//',
      '/',
    );
    return base.replace(
      scheme: scheme,
      path: path,
      queryParameters: {'token': trackToken},
    );
  }

  /// Mints a short-lived websocket token for the customer realtime channel.
  ///
  /// Returns null when the proxy endpoint returns 404 (hauling-service not
  /// configured with a notification-service URL). The caller should treat null
  /// as "realtime unavailable" and fall back to polling.
  Future<RealtimeToken?> fetchRealtimeToken({
    required String accessToken,
  }) async {
    try {
      final data = await _sendJson(
        'POST',
        '/customer/notifications/realtime-token',
        accessToken: accessToken,
      );
      return RealtimeToken(
        token: (data['token'] as String?) ?? '',
        expiresAt: (data['expires_at'] as String?) ?? '',
      );
    } on ApiException catch (e) {
      // 404 means the proxy route is not registered on hauling-service (e.g.
      // HAULING_NOTIFICATION_URL not set). Signal "unavailable" with null.
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Submits the driver's pickup credential (entered manually or scanned as
  /// a QR) for the customer to verify before the driver can proceed.
  Future<HaulageBooking> verifyDriver({
    required String accessToken,
    required String bookingId,
    required String code,
  }) async {
    final data = await _sendJson(
      'POST',
      '/customer/bookings/$bookingId/verify-driver',
      accessToken: accessToken,
      body: {'code': code},
    );
    return HaulageBooking.fromJson(data);
  }

  /// Fetches the customer's own delivery verification code for redisplay.
  Future<VerificationCodeResult> getVerificationCode({
    required String accessToken,
    required String bookingId,
    String step = 'delivery',
  }) async {
    final data = await _sendJson(
      'GET',
      '/customer/bookings/$bookingId/verification-code?step=$step',
      accessToken: accessToken,
    );
    return VerificationCodeResult.fromJson(data);
  }

  /// Regenerates the customer's own delivery verification code.
  Future<VerificationCodeResult> resendVerificationCode({
    required String accessToken,
    required String bookingId,
    String step = 'delivery',
  }) async {
    final data = await _sendJson(
      'POST',
      '/customer/bookings/$bookingId/verification-code/resend?step=$step',
      accessToken: accessToken,
    );
    return VerificationCodeResult.fromJson(data);
  }

  Future<HaulageBooking> cancelBooking({
    required String accessToken,
    required String bookingId,
    String reason = '',
  }) async {
    final data = await _sendJson(
      'PUT',
      '/customer/bookings/$bookingId/cancel',
      accessToken: accessToken,
      body: {'reason': reason},
    );
    return HaulageBooking.fromJson(data);
  }

  void close() => _client.close();

  // ─── HTTP helpers ──────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> _sendJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? accessToken,
    Map<String, String> headers = const {},
  }) async {
    try {
      final uri = _config.uri(path);
      final requestHeaders = {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (accessToken != null) 'Authorization': 'Bearer $accessToken',
        ...headers,
      };

      final response = switch (method) {
        'GET' => await _client.get(uri, headers: requestHeaders),
        'POST' => await _client.post(
          uri,
          headers: requestHeaders,
          body: jsonEncode(body ?? const {}),
        ),
        'PUT' => await _client.put(
          uri,
          headers: requestHeaders,
          body: jsonEncode(body ?? const {}),
        ),
        'DELETE' => await _client.delete(uri, headers: requestHeaders),
        _ => throw UnsupportedError('Unsupported HTTP method: $method'),
      };

      final decoded = _decodeResponse(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiException.fromErrorEnvelope(
          decoded,
          statusCode: response.statusCode,
        );
      }
      if (decoded['success'] != true) {
        throw ApiException.fromErrorEnvelope(
          decoded,
          statusCode: response.statusCode,
        );
      }

      final rawData = decoded['data'];
      if (rawData is Map) return Map<String, dynamic>.from(rawData);
      return const {};
    } on ApiException catch (error) {
      if (error.isAuthFailure) onAuthFailure?.call();
      rethrow;
    } catch (error) {
      throw ApiException.network(error);
    }
  }

  Future<List<dynamic>> _sendJsonList(
    String method,
    String path, {
    String? accessToken,
  }) async {
    try {
      final uri = _config.uri(path);
      final headers = {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (accessToken != null) 'Authorization': 'Bearer $accessToken',
      };

      final response = await _client.get(uri, headers: headers);
      final decoded = _decodeResponse(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiException.fromErrorEnvelope(
          decoded,
          statusCode: response.statusCode,
        );
      }
      final rawData = decoded['data'];
      if (rawData is List) return rawData;
      return const [];
    } on ApiException catch (error) {
      if (error.isAuthFailure) onAuthFailure?.call();
      rethrow;
    } catch (error) {
      throw ApiException.network(error);
    }
  }

  Map<String, dynamic> _decodeResponse(http.Response response) {
    if (response.body.isEmpty) return const {'success': true, 'data': {}};
    final decoded = jsonDecode(response.body);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    return const {
      'success': false,
      'error': {'code': 'unknown', 'message': 'Unexpected response.'},
    };
  }
}
