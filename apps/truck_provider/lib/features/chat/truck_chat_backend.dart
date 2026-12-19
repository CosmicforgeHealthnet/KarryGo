import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:http/http.dart' as http;
import 'package:karryam_chat/karryam_chat.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/state/provider_auth_controller.dart';

/// The truck driver app's side of the shared chat, through the hauling
/// service, which checks the session is live and the account active. An
/// expired access token is refreshed once and the request retried.
class TruckChatBackend implements ChatBackend {
  TruckChatBackend({
    required this.driverId,
    required ApiCoreConfig config,
    required ProviderAuthController auth,
    http.Client? client,
  }) : _config = config,
       _auth = auth,
       _http = client ?? http.Client();

  final String driverId;
  final ApiCoreConfig _config;
  final ProviderAuthController _auth;
  final http.Client _http;

  @override
  String get accountKey => 'truck.$driverId';

  Future<Map<String, dynamic>> _send(
    String method,
    String path, [
    Object? body,
  ]) async {
    Future<http.Response> attempt() async {
      final token = _auth.state.session?.accessToken;
      if (token == null || token.isEmpty) {
        throw const TruckChatUnavailable('You are signed out.');
      }
      final request = http.Request(method, _config.uri(path))
        ..headers['Authorization'] = 'Bearer $token'
        ..headers['Accept'] = 'application/json';
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      return http.Response.fromStream(
        await _http.send(request).timeout(const Duration(seconds: 20)),
      );
    }

    var response = await attempt();
    if (response.statusCode == 401 && await _auth.tryRefreshSession()) {
      response = await attempt();
    }
    Object? decoded;
    try {
      decoded = response.body.isEmpty ? null : jsonDecode(response.body);
    } on FormatException {
      decoded = null;
    }
    if (response.statusCode >= 300) {
      final error = decoded is Map ? decoded['error'] : null;
      final message = error is Map ? '${error['message'] ?? ''}' : '';
      throw TruckChatUnavailable(
        message.isEmpty
            ? 'Chat is unavailable right now. Please try again.'
            : message,
      );
    }
    final data = decoded is Map ? decoded['data'] : null;
    return data is Map ? Map<String, dynamic>.from(data) : const {};
  }

  @override
  Future<ChatGrant> issue() async {
    final data = await _send('POST', '/provider/chat/session', const {});
    return ChatGrant(
      token: data['user_token'] as String,
      userId: data['user_id'] as String,
      expiresAt: DateTime.parse(data['expires_at'] as String),
    );
  }

  @override
  Future<List<ChatThread>> threads() async {
    final data = await _send('GET', '/provider/chat/threads');
    return [
      for (final row in (data['threads'] as List? ?? const []))
        if (row is Map) threadFromJson(Map<String, dynamic>.from(row)),
    ];
  }

  @override
  Future<PlacedCall> placeCall(
    String threadId, {
    required String endpointId,
    required String requestKey,
  }) async {
    final data = await _send(
      'POST',
      '/provider/chat/threads/${Uri.encodeComponent(threadId)}/calls',
      {'endpoint_id': endpointId, 'request_key': requestKey},
    );
    return PlacedCall(
      callId: data['call_id'] as String,
      sessionId: data['session_id'] as String?,
    );
  }

  @override
  Future<void> endCall(String callId) => _send(
    'POST',
    '/provider/chat/calls/${Uri.encodeComponent(callId)}/end',
    const {},
  );

  /// One row of GET /provider/chat/threads: a booking's customer, or the
  /// driver's fleet about a job.
  static ChatThread threadFromJson(Map<String, dynamic> j) {
    final fleet = j['kind'] == 'FLEET_DRIVER';
    final extras = ChatThread.supportFromJson(j);
    return ChatThread(
      threadId: j['thread_id'] as String,
      reference: '${j['reference'] ?? ''}',
      kind: '${j['kind'] ?? ''}',
      title: '${j['title'] ?? (fleet ? 'Job' : 'Haul')}',
      state: '${j['state']}',
      conversationId: '${j['conversation_id'] ?? ''}',
      canMessage: j['can_message'] == true,
      canCall: j['can_call'] == true,
      counterpartName:
          '${j['counterpart_name'] ?? (fleet ? 'Fleet' : 'Customer')}',
      counterpartRole:
          '${j['counterpart_role'] ?? (fleet ? 'manager' : 'customer')}',
      closedAt: DateTime.tryParse('${j['closed_at']}')?.toLocal(),
      closeReason: j['close_reason'] as String?,
      counterpartUserId: extras.counterpartUserId,
      supportNames: extras.supportNames,
      counterpartPhotoUrl: j['counterpart_photo_url'] as String?,
    );
  }
}

/// A chat request the hauling service refused, with a message safe to show.
class TruckChatUnavailable implements Exception {
  const TruckChatUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The chat device id, in the app's preferences (a random label, not a
/// secret).
class TruckChatStorage implements ChatStorage {
  @override
  Future<String?> read(String key) async {
    try {
      return (await SharedPreferences.getInstance()).getString(key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await (await SharedPreferences.getInstance()).setString(key, value);
    } catch (_) {}
  }
}
