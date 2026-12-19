import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:karryam_chat/karryam_chat.dart';

/// The rider app's side of the shared chat, through Dispatch, which checks
/// the session is live and the account active. [client] is the app's
/// authenticated client: it adds the access token and refreshes it once on
/// expiry.
class DispatchChatBackend implements ChatBackend {
  DispatchChatBackend({
    required this.riderId,
    required String apiBaseUrl,
    required http.Client client,
  }) : _base = apiBaseUrl.replaceAll(RegExp(r'/+$'), ''),
       _http = client {
    // Store logos in chat load from this server.
    chatMediaOrigin = Uri.parse(_base).origin;
  }

  final String riderId;
  final String _base;
  final http.Client _http;

  @override
  String get accountKey => 'dispatch.$riderId';

  Future<Map<String, dynamic>> _send(
    String method,
    String path, [
    Object? body,
  ]) async {
    final request = http.Request(method, Uri.parse('$_base$path'))
      ..headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final response = await http.Response.fromStream(
      await _http.send(request).timeout(const Duration(seconds: 20)),
    );
    Object? decoded;
    try {
      decoded = response.body.isEmpty ? null : jsonDecode(response.body);
    } on FormatException {
      decoded = null;
    }
    if (response.statusCode >= 300) {
      final error = decoded is Map ? decoded['error'] : null;
      final message = error is Map ? '${error['message'] ?? ''}' : '';
      throw ChatRequestFailed(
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
    final data = await _send('POST', '/api/v1/provider/chat/session', const {});
    return ChatGrant(
      token: data['user_token'] as String,
      userId: data['user_id'] as String,
      expiresAt: DateTime.parse(data['expires_at'] as String),
    );
  }

  @override
  Future<List<ChatThread>> threads() async {
    final data = await _send('GET', '/api/v1/provider/chat/threads');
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
      '/api/v1/provider/chat/threads/${Uri.encodeComponent(threadId)}/calls',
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
    '/api/v1/provider/chat/calls/${Uri.encodeComponent(callId)}/end',
    const {},
  );

  /// One row of GET /provider/chat/threads: a chat with the customer or the
  /// vendor of a delivery, or with the rider's fleet about a job.
  static ChatThread threadFromJson(Map<String, dynamic> j) {
    final customer = j['kind'] == 'CUSTOMER_RIDER';
    final fleet = j['kind'] == 'FLEET_DRIVER';
    return ChatThread(
      threadId: j['thread_id'] as String,
      reference: '${j['reference'] ?? ''}',
      kind: '${j['kind'] ?? ''}',
      title: '${j['title'] ?? 'Delivery'}',
      state: '${j['state']}',
      conversationId: '${j['conversation_id'] ?? ''}',
      canMessage: j['can_message'] == true,
      canCall: j['can_call'] == true,
      counterpartName:
          '${j['counterpart_name'] ?? (customer
                  ? 'Customer'
                  : fleet
                  ? 'Fleet'
                  : 'Vendor')}',
      counterpartRole:
          '${j['counterpart_role'] ?? (customer
                  ? 'customer'
                  : fleet
                  ? 'manager'
                  : 'vendor')}',
      closedAt: DateTime.tryParse('${j['closed_at']}')?.toLocal(),
      closeReason: j['close_reason'] as String?,
      counterpartUserId: ChatThread.supportFromJson(j).counterpartUserId,
      supportNames: ChatThread.supportFromJson(j).supportNames,
      counterpartPhotoUrl: j['counterpart_photo_url'] as String?,
    );
  }
}

/// A chat request Dispatch refused, with a message safe to show.
class ChatRequestFailed implements Exception {
  const ChatRequestFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The chat device id lives in the phone's secure storage.
class DispatchChatStorage implements ChatStorage {
  DispatchChatStorage([FlutterSecureStorage? storage])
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
