import 'dart:convert';

import 'package:http/http.dart' as http;

class CommerceDeliveryCode {
  const CommerceDeliveryCode({
    required this.code,
    this.expiresAt,
    this.attemptsRemaining,
    this.qrToken = '',
  });

  factory CommerceDeliveryCode.fromJson(Map<String, dynamic> json) =>
      CommerceDeliveryCode(
        code: (json['code'] ?? json['otp'] ?? '').toString(),
        expiresAt: DateTime.tryParse((json['expires_at'] ?? '').toString()),
        attemptsRemaining: int.tryParse(
          (json['attempts_remaining'] ?? '').toString(),
        ),
        qrToken: (json['qr_token'] ?? '').toString(),
      );

  final String code;
  final DateTime? expiresAt;
  final int? attemptsRemaining;

  /// What the rider scans instead of typing the code; empty when the delivery
  /// service doesn't issue one.
  final String qrToken;
}

class CommerceDeliveryCodeException implements Exception {
  const CommerceDeliveryCodeException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => message;
}

/// Customer-facing delivery-code access for both platform and vendor-owned riders.
class CommerceDeliveryHandoverApi {
  CommerceDeliveryHandoverApi({
    required this.dispatchApiBaseUrl,
    http.Client? client,
  }) : _client = client;

  final String dispatchApiBaseUrl;
  final http.Client? _client;

  static final Map<String, String> _bookings = {};

  /// The Dispatch booking behind a restaurant or shop delivery. Its booking
  /// routes carry the delivery code, the rider's location and live tracking.
  Future<String> bookingFor({
    required String missionRef,
    required String accessToken,
  }) async {
    final known = _bookings[missionRef];
    if (known != null) return known;
    final data = await _request(
      'GET',
      '/commerce-missions/${Uri.encodeComponent(missionRef)}/booking',
      accessToken: accessToken,
      requireCode: false,
    );
    final id = (data['booking_id'] ?? '').toString();
    if (id.isEmpty) {
      throw const CommerceDeliveryCodeException(
        404,
        'Delivery details are not available yet.',
      );
    }
    return _bookings[missionRef] = id;
  }

  Future<CommerceDeliveryCode> getPlatformCode({
    required String missionRef,
    required String accessToken,
  }) async {
    final booking = await bookingFor(
      missionRef: missionRef,
      accessToken: accessToken,
    );
    final data = await _request(
      'GET',
      '/bookings/${Uri.encodeComponent(booking)}/verification-code',
      accessToken: accessToken,
      query: const {'step': 'delivery'},
    );
    return CommerceDeliveryCode.fromJson(data);
  }

  Future<CommerceDeliveryCode> resendPlatformCode({
    required String missionRef,
    required String accessToken,
  }) async {
    final booking = await bookingFor(
      missionRef: missionRef,
      accessToken: accessToken,
    );
    final data = await _request(
      'POST',
      '/bookings/${Uri.encodeComponent(booking)}/verification-code/resend',
      accessToken: accessToken,
      query: const {'step': 'delivery'},
    );
    return CommerceDeliveryCode.fromJson(data);
  }

  Future<CommerceDeliveryCode> getVendorOwnedCode({
    required String missionRef,
    required String accessToken,
  }) async {
    final data = await _request(
      'GET',
      '/api/v1/customer/vendor-owned/missions/'
          '${Uri.encodeComponent(missionRef)}/handover/delivery/credential',
      accessToken: accessToken,
      fromOrigin: true,
    );
    return CommerceDeliveryCode.fromJson(data);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    required String accessToken,
    Map<String, String> query = const {},
    bool fromOrigin = false,
    bool requireCode = true,
  }) async {
    final base = Uri.parse(dispatchApiBaseUrl);
    final basePath = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    final uri = Uri.parse(
      '${base.origin}${fromOrigin ? '' : basePath}$path',
    ).replace(queryParameters: query.isEmpty ? null : query);
    final requestHeaders = {
      'Accept': 'application/json',
      'Authorization': 'Bearer $accessToken',
    };
    final response = method == 'GET'
        ? await (_client?.get(uri, headers: requestHeaders) ??
                  http.get(uri, headers: requestHeaders))
              .timeout(const Duration(seconds: 15))
        : await (_client?.post(uri, headers: requestHeaders) ??
                  http.post(uri, headers: requestHeaders))
              .timeout(const Duration(seconds: 15));

    Map<String, dynamic> envelope;
    try {
      final decoded = jsonDecode(response.body);
      envelope = decoded is Map<String, dynamic>
          ? decoded
          : const <String, dynamic>{};
    } on FormatException {
      throw CommerceDeliveryCodeException(
        response.statusCode,
        'The delivery service returned an unreadable response.',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = envelope['error'];
      final message = error is Map ? (error['message'] ?? '').toString() : '';
      throw CommerceDeliveryCodeException(
        response.statusCode,
        message.isEmpty ? 'The delivery code could not be loaded.' : message,
      );
    }
    final data = envelope['data'];
    if (data is! Map) {
      throw CommerceDeliveryCodeException(
        response.statusCode,
        'The delivery service returned an invalid code response.',
      );
    }
    final result = Map<String, dynamic>.from(data);
    if (requireCode &&
        (result['code'] ?? result['otp'] ?? '').toString().isEmpty) {
      throw CommerceDeliveryCodeException(
        response.statusCode,
        'The delivery service did not return a code.',
      );
    }
    return result;
  }
}
