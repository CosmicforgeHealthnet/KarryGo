import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:http/http.dart' as http;
import 'package:karryam_driver_host/karryam_driver_host.dart';

import '../models/driver_models.dart';

/// The driver account (driver-service, base /api/v1/driver), plus the
/// combined wallet balance from payment-wallet-service.
class DriverApi {
  DriverApi({
    required ApiCoreConfig config,
    required ApiCoreConfig walletConfig,
    http.Client? client,
    DateTime Function()? clock,
  }) : _config = config,
       _walletConfig = walletConfig,
       _client = client ?? http.Client(),
       _now = clock ?? DateTime.now;

  final ApiCoreConfig _config;
  final ApiCoreConfig _walletConfig;
  final http.Client _client;
  final DateTime Function() _now;

  /// Sends a sign-in code to exactly one of [phone] or [email].
  Future<SignInChallenge> start({String? phone, String? email}) async {
    final data = await _send(
      _config,
      'POST',
      '/auth/start',
      body: {if (email != null) 'email': email else 'phone': phone},
    );
    return SignInChallenge.fromJson(data);
  }

  Future<SignInResult> verify({
    String? phone,
    String? email,
    required String challengeId,
    required String code,
  }) async {
    final data = await _send(
      _config,
      'POST',
      '/auth/verify',
      body: {
        if (email != null) 'email': email else 'phone': phone,
        'challenge_id': challengeId,
        'otp': code,
      },
    );
    return SignInResult(
      tokens: DriverTokens.fromJson(data, _now()),
      home: DriverHome.fromJson(data),
    );
  }

  /// Rotates the session: the old refresh token stops working.
  Future<DriverTokens> refresh(String refreshToken) async {
    final data = await _send(
      _config,
      'POST',
      '/auth/refresh',
      body: {'refresh_token': refreshToken},
    );
    return DriverTokens.fromJson(data, _now());
  }

  Future<void> logout(String refreshToken) async {
    await _send(
      _config,
      'POST',
      '/auth/logout',
      body: {'refresh_token': refreshToken},
    );
  }

  Future<DriverHome> me(String accessToken) async =>
      DriverHome.fromJson(await _send(_config, 'GET', '/me', token: accessToken));

  /// Joins [line]: creates the driver's account in that mode, prefilled from
  /// the driver account. The mode's own onboarding does the rest.
  Future<void> enroll(String accessToken, DriverLine line) async {
    await _send(
      _config,
      'POST',
      '/enrollments',
      token: accessToken,
      body: {'service_line': line.wire},
    );
  }

  /// A token of [line]'s own kind for the driver's account in that mode.
  Future<ModeGrant> modeSession(String accessToken, DriverLine line) async {
    final data = await _send(
      _config,
      'POST',
      '/modes/${line.wire}/session',
      token: accessToken,
    );
    final token = (data['access_token'] as String?) ?? '';
    final expiresIn = (data['expires_in'] as num?)?.toInt() ?? 0;
    final rawMode = data['mode'];
    return ModeGrant(
      serviceLine: line.wire,
      providerId: (data['provider_id'] as String?) ?? '',
      accessToken: token,
      expiresAt: _now().add(Duration(seconds: expiresIn)),
      // The mode's sign-in result without its tokens; put this token back in
      // under the names the mode's own parser reads.
      signIn: {
        if (rawMode is Map) ...Map<String, dynamic>.from(rawMode),
        'access_token': token,
        'refresh_token': '',
        'token_type': (data['token_type'] as String?) ?? 'Bearer',
        'expires_in': expiresIn,
        'expires_in_seconds': expiresIn,
      },
    );
  }

  /// The driver's one wallet, shared by every mode.
  Future<WalletBalance> walletBalance(String accessToken) async =>
      WalletBalance.fromJson(
        await _send(_walletConfig, 'GET', '/provider/earnings', token: accessToken),
      );

  void close() => _client.close();

  Future<Map<String, dynamic>> _send(
    ApiCoreConfig config,
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? token,
  }) async {
    final http.Response response;
    try {
      final uri = config.uri(path);
      final headers = {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };
      response = method == 'GET'
          ? await _client.get(uri, headers: headers)
          : await _client.post(
              uri,
              headers: headers,
              body: jsonEncode(body ?? const <String, dynamic>{}),
            );
    } catch (error) {
      throw ApiException.network(error);
    }
    Map<String, dynamic> decoded;
    try {
      final raw = jsonDecode(response.body);
      decoded = raw is Map ? Map<String, dynamic>.from(raw) : const {};
    } catch (_) {
      decoded = const {};
    }
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        decoded['success'] != true) {
      throw ApiException.fromErrorEnvelope(
        decoded,
        statusCode: response.statusCode,
      );
    }
    final data = decoded['data'];
    return data is Map ? Map<String, dynamic>.from(data) : const {};
  }
}
