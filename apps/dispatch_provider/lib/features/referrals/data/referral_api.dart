import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:http/http.dart' as http;

import 'referral_models.dart';

/// Client for referral-service. It accepts the rider's own login token:
/// referral-service trusts the dispatch rider secret directly
/// (REFERRAL_PROVIDER_TOKEN_SECRETS carries a `dispatch=` entry), so no
/// service-to-service hop is involved.
class ReferralApi {
  ReferralApi(this.config, {http.Client? client})
    : _client = client ?? http.Client();

  final ApiCoreConfig config;
  final http.Client _client;

  /// GET /me/dashboard — the rider's code, totals, referrals and milestones.
  Future<ApiResult<ReferralDashboard>> getDashboard(String accessToken) async {
    try {
      final response = await _client
          .get(
            config.uri('/me/dashboard'),
            headers: {
              'Accept': 'application/json',
              'Authorization': 'Bearer $accessToken',
            },
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        final body = _tryDecode(response.body);
        if (body?['success'] == true && body?['data'] is Map) {
          return ApiSuccess(
            ReferralDashboard.fromJson(
              Map<String, dynamic>.from(body!['data'] as Map),
            ),
          );
        }
      }
      return _failureFromResponse(response);
    } catch (error) {
      return _networkFailure(error);
    }
  }

  static Map<String, dynamic>? _tryDecode(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return null;
  }

  static ApiFailure<T> _networkFailure<T>(Object error) => ApiFailure(
    ApiException(
      code: ApiErrorCode.network,
      message:
          'Cannot reach the referral service. Check your connection and try again.',
      cause: error,
    ),
  );

  static ApiFailure<T> _failureFromResponse<T>(http.Response response) {
    final parsed = _tryDecode(response.body);
    if (parsed != null) {
      return ApiFailure(
        ApiException.fromErrorEnvelope(parsed, statusCode: response.statusCode),
      );
    }
    return ApiFailure(
      ApiException(
        code: _statusToCode(response.statusCode),
        message: 'Request failed (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
      ),
    );
  }

  static String _statusToCode(int statusCode) => switch (statusCode) {
    400 => ApiErrorCode.validationFailed,
    401 => ApiErrorCode.unauthorized,
    403 => ApiErrorCode.forbidden,
    404 => ApiErrorCode.notFound,
    409 => ApiErrorCode.conflict,
    _ => ApiErrorCode.unknown,
  };
}
