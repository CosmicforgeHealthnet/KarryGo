import 'package:karryam_chat/karryam_chat.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/data/driver_client.dart';

/// The taxi driver app's side of the shared chat, through the taxi service,
/// which checks the session is live and the account active. [client] adds the
/// access token and refreshes it once on expiry.
class TaxiChatBackend implements ChatBackend {
  TaxiChatBackend({required this.driverId, required DriverClient client})
    : _client = client;

  final String driverId;
  final DriverClient _client;

  @override
  String get accountKey => 'taxi.$driverId';

  @override
  Future<ChatGrant> issue() async {
    final data = asMap(await _client.post('/provider/chat/session'));
    return ChatGrant(
      token: data['user_token'] as String,
      userId: data['user_id'] as String,
      expiresAt: DateTime.parse(data['expires_at'] as String),
    );
  }

  @override
  Future<List<ChatThread>> threads() async {
    final data = asMap(await _client.get('/provider/chat/threads'));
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
    final data = asMap(
      await _client.post(
        '/provider/chat/threads/${Uri.encodeComponent(threadId)}/calls',
        {'endpoint_id': endpointId, 'request_key': requestKey},
      ),
    );
    return PlacedCall(
      callId: data['call_id'] as String,
      sessionId: data['session_id'] as String?,
    );
  }

  @override
  Future<void> endCall(String callId) async {
    await _client.post(
      '/provider/chat/calls/${Uri.encodeComponent(callId)}/end',
    );
  }

  /// One row of GET /provider/chat/threads: a ride's customer, or the
  /// driver's fleet about a job.
  static ChatThread threadFromJson(Map<String, dynamic> j) {
    final fleet = j['kind'] == 'FLEET_DRIVER';
    final extras = ChatThread.supportFromJson(j);
    return ChatThread(
      threadId: j['thread_id'] as String,
      reference: '${j['reference'] ?? ''}',
      kind: '${j['kind'] ?? ''}',
      title: '${j['title'] ?? (fleet ? 'Job' : 'Ride')}',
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

/// The chat device id, in the app's preferences (a random label, not a
/// secret).
class TaxiChatStorage implements ChatStorage {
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
