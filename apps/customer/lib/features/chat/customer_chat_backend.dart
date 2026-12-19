import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:karryam_chat/karryam_chat.dart';

import '../auth/state/customer_auth_controller.dart';

/// The customer app's side of the shared chat, through Customer Service,
/// which checks the session is live and the account allowed to chat.
class CustomerChatBackend implements ChatBackend {
  CustomerChatBackend({
    required this.customerId,
    required String apiBaseUrl,
    required CustomerAuthController auth,
    http.Client? client,
  }) : _base = apiBaseUrl.replaceAll(RegExp(r'/+$'), ''),
       _auth = auth,
       _http = client ?? http.Client() {
    chatMediaOrigin = Uri.parse(_base).origin;
  }

  final String customerId;
  final String _base;
  final CustomerAuthController _auth;
  final http.Client _http;

  @override
  String get accountKey => 'customer.$customerId';

  /// Sends one request with the current access token. An expired token is
  /// refreshed once through the auth controller (which signs the customer out
  /// only if the refresh itself is refused), then the request is retried.
  Future<Map<String, dynamic>> _send(
    String method,
    String path, [
    Object? body,
  ]) async {
    Future<http.Response> attempt() {
      final token = _auth.state.session?.accessToken;
      if (token == null || token.isEmpty) {
        throw const ChatUnavailable('You are signed out.');
      }
      final request = http.Request(method, Uri.parse('$_base$path'))
        ..headers['Authorization'] = 'Bearer $token'
        ..headers['Accept'] = 'application/json';
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      return _http
          .send(request)
          .timeout(const Duration(seconds: 20))
          .then(http.Response.fromStream);
    }

    var response = await attempt();
    if (response.statusCode == 401) {
      await _auth.handleAuthFailure();
      response = await attempt();
    }
    final decoded = response.body.isEmpty ? null : jsonDecode(response.body);
    if (response.statusCode >= 300) {
      final error = decoded is Map ? decoded['error'] : null;
      final message = error is Map ? '${error['message'] ?? ''}' : '';
      throw ChatUnavailable(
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
    final data = await _send('POST', '/chat/session', const {});
    return ChatGrant(
      token: data['user_token'] as String,
      userId: data['user_id'] as String,
      expiresAt: DateTime.parse(data['expires_at'] as String),
    );
  }

  @override
  Future<List<ChatThread>> threads() async {
    final data = await _send('GET', '/chat/threads');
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
      '/chat/threads/${Uri.encodeComponent(threadId)}/calls',
      {'endpoint_id': endpointId, 'request_key': requestKey},
    );
    return PlacedCall(
      callId: data['call_id'] as String,
      sessionId: data['session_id'] as String?,
    );
  }

  @override
  Future<void> endCall(String callId) =>
      _send('POST', '/chat/calls/${Uri.encodeComponent(callId)}/end', const {});

  static ChatThread threadFromJson(Map<String, dynamic> j) => ChatThread(
    threadId: j['thread_id'] as String,
    reference: '${j['reference'] ?? ''}',
    kind: '${j['kind'] ?? ''}',
    title: '${j['title'] ?? 'Your order'}',
    state: '${j['state']}',
    conversationId: '${j['conversation_id'] ?? ''}',
    canMessage: j['can_message'] == true,
    canCall: j['can_call'] == true,
    counterpartName: '${j['counterpart_name'] ?? 'Karryam'}',
    counterpartRole: '${j['counterpart_role'] ?? ''}',
    closedAt: DateTime.tryParse('${j['closed_at']}')?.toLocal(),
    closeReason: j['close_reason'] as String?,
    counterpartUserId: ChatThread.supportFromJson(j).counterpartUserId,
    supportNames: ChatThread.supportFromJson(j).supportNames,
    counterpartPhotoUrl: j['counterpart_photo_url'] as String?,
  );
}

/// A chat request the customer's service refused, with a message safe to show.
class ChatUnavailable implements Exception {
  const ChatUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The chat device id lives in the phone's secure storage.
class CustomerChatStorage implements ChatStorage {
  CustomerChatStorage([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      // Secure storage can be unavailable (some emulators, a locked
      // keystore); chat then uses a fresh device id this run.
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {}
  }
}
