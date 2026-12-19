import 'package:karryam_chat/karryam_chat.dart';

import '../../app/data/vendor_preferences.dart';
import 'data/chat_api.dart';
import 'models/chat_models.dart';

/// The vendor app's side of the shared chat: a branch, through Vendor
/// Service, which checks the staff member may manage that branch's orders.
class VendorChatBackend implements ChatBackend {
  VendorChatBackend(this._api, this.branchId);
  final VendorChatApi _api;
  final String branchId;

  @override
  String get accountKey => 'branch.$branchId';

  @override
  Future<ChatGrant> issue() async {
    final data = (await _api.postChatSession(
      body: PostChatSessionRequest(branchId: branchId),
    )).object;
    return ChatGrant(
      token: data['user_token'] as String,
      userId: data['user_id'] as String,
      expiresAt: DateTime.parse(data['expires_at'] as String),
    );
  }

  @override
  Future<List<ChatThread>> threads() async {
    final data = (await _api.getChatThreads(
      query: {'branch_id': branchId},
    )).object;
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
    final data = (await _api.postChatThreadsThreadIdCalls(
      threadId: threadId,
      body: PostChatThreadsThreadIdCallsRequest(
        branchId: branchId,
        endpointId: endpointId,
        requestKey: requestKey,
      ),
    )).object;
    return PlacedCall(
      callId: data['call_id'] as String,
      sessionId: data['session_id'] as String?,
    );
  }

  @override
  Future<void> endCall(String callId) async {
    await _api.postChatCallsCallIdEnd(
      callId: callId,
      body: PostChatCallsCallIdEndRequest(branchId: branchId),
    );
  }

  /// One row of GET /chat/threads. Older servers send only vendor_order_id
  /// and customer_name.
  static ChatThread threadFromJson(Map<String, dynamic> j) => ChatThread(
    threadId: j['thread_id'] as String,
    reference: '${j['reference'] ?? j['vendor_order_id'] ?? ''}',
    kind: '${j['kind'] ?? 'CUSTOMER_VENDOR'}',
    title: '${j['title'] ?? 'Order'}',
    state: '${j['state']}',
    conversationId: '${j['conversation_id'] ?? ''}',
    canMessage: j['can_message'] == true,
    canCall: j['can_call'] == true,
    counterpartName:
        '${j['counterpart_name'] ?? j['customer_name'] ?? 'Customer'}',
    counterpartRole: '${j['counterpart_role'] ?? 'customer'}',
    closedAt: DateTime.tryParse('${j['closed_at']}')?.toLocal(),
    closeReason: j['close_reason'] as String?,
    counterpartUserId: ChatThread.supportFromJson(j).counterpartUserId,
    supportNames: ChatThread.supportFromJson(j).supportNames,
    counterpartPhotoUrl: j['counterpart_photo_url'] as String?,
  );
}

/// The device id lives in the app's preferences.
class VendorChatStorage implements ChatStorage {
  VendorChatStorage(this._preferences);
  final VendorPreferences _preferences;

  @override
  Future<String?> read(String key) => _preferences.read(key);

  @override
  Future<void> write(String key, String value) =>
      _preferences.write(key, value);
}

/// A rider's own chats, through Vendor Service's rider routes: the rider acts
/// as themselves (never as the branch) and reaches only the deliveries they
/// are the current rider on.
class VendorRiderChatBackend implements ChatBackend {
  VendorRiderChatBackend(this._api, this.staffId);
  final VendorChatApi _api;
  final String staffId;

  @override
  String get accountKey => 'rider.$staffId';

  @override
  Future<ChatGrant> issue() async {
    final data = (await _api.postChatRiderSession(
      body: PostChatRiderSessionRequest(),
    )).object;
    return ChatGrant(
      token: data['user_token'] as String,
      userId: data['user_id'] as String,
      expiresAt: DateTime.parse(data['expires_at'] as String),
    );
  }

  @override
  Future<List<ChatThread>> threads() async {
    final data = (await _api.getChatRiderThreads()).object;
    return [
      for (final row in (data['threads'] as List? ?? const []))
        if (row is Map) riderThreadFromJson(Map<String, dynamic>.from(row)),
    ];
  }

  @override
  Future<PlacedCall> placeCall(
    String threadId, {
    required String endpointId,
    required String requestKey,
  }) async {
    final data = (await _api.postChatRiderThreadsThreadIdCalls(
      threadId: threadId,
      body: PostChatRiderThreadsThreadIdCallsRequest(
        endpointId: endpointId,
        requestKey: requestKey,
      ),
    )).object;
    return PlacedCall(
      callId: data['call_id'] as String,
      sessionId: data['session_id'] as String?,
    );
  }

  @override
  Future<void> endCall(String callId) async {
    await _api.postChatRiderCallsCallIdEnd(
      callId: callId,
      body: PostChatRiderCallsCallIdEndRequest(),
    );
  }

  /// A rider's chat is with the customer or with the branch; never assume.
  static ChatThread riderThreadFromJson(Map<String, dynamic> j) {
    final kind = '${j['kind'] ?? ''}';
    final customer = kind == 'CUSTOMER_RIDER';
    return ChatThread(
      threadId: j['thread_id'] as String,
      reference: '${j['reference'] ?? ''}',
      kind: kind,
      title: '${j['title'] ?? 'Delivery'}',
      state: '${j['state']}',
      conversationId: '${j['conversation_id'] ?? ''}',
      canMessage: j['can_message'] == true,
      canCall: j['can_call'] == true,
      counterpartName:
          '${j['counterpart_name'] ?? (customer ? 'Customer' : 'Branch')}',
      counterpartRole:
          '${j['counterpart_role'] ?? (customer ? 'customer' : 'vendor')}',
      closedAt: DateTime.tryParse('${j['closed_at']}')?.toLocal(),
      closeReason: j['close_reason'] as String?,
      counterpartUserId: ChatThread.supportFromJson(j).counterpartUserId,
      supportNames: ChatThread.supportFromJson(j).supportNames,
      counterpartPhotoUrl: j['counterpart_photo_url'] as String?,
    );
  }
}
