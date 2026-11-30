import 'dart:async';

import 'package:flutter/foundation.dart';

import '../cfmeet/cfmeet_api.dart';
import '../cfmeet/cfmeet_realtime.dart';
import '../data/chat_api.dart';
import 'chat_session.dart';

/// One of the branch's customer chats, as Vendor Service lists it.
class ChatThread {
  ChatThread({
    required this.threadId,
    required this.vendorOrderId,
    required this.title,
    required this.state,
    required this.conversationId,
    required this.canMessage,
    required this.canCall,
    required this.customerName,
    this.closedAt,
    this.closeReason,
  });

  factory ChatThread.fromJson(Map<String, dynamic> j) => ChatThread(
    threadId: j['thread_id'] as String,
    vendorOrderId: '${j['vendor_order_id'] ?? ''}',
    title: '${j['title'] ?? 'Order'}',
    state: '${j['state']}',
    conversationId: '${j['conversation_id'] ?? ''}',
    canMessage: j['can_message'] == true,
    canCall: j['can_call'] == true,
    customerName: '${j['customer_name'] ?? 'Customer'}',
    closedAt: DateTime.tryParse('${j['closed_at']}')?.toLocal(),
    closeReason: j['close_reason'] as String?,
  );

  final String threadId, vendorOrderId, title, state, conversationId;
  final String customerName;
  final bool canMessage, canCall;
  final DateTime? closedAt;
  final String? closeReason;

  bool get open => state == 'OPEN';
}

/// The chat list: every chat of the branch with its last message and unread
/// count, kept live over the realtime channel.
class ChatInboxController extends ChangeNotifier {
  ChatInboxController({required this.session, required VendorChatApi api})
    : _api = api;

  final ChatSession session;
  final VendorChatApi _api;

  List<ChatThread> threads = const [];
  final Map<String, ChatMessage> lastMessage = {};
  final Map<String, int> unread = {};
  bool loading = false;
  Object? error;
  StreamSubscription<RealtimeFrame>? _frames;
  StreamSubscription<void>? _reconnects;
  bool _started = false;

  int get totalUnread => unread.values.fold(0, (a, b) => a + b);

  ChatThread? byOrder(String vendorOrderId) {
    for (final t in threads) {
      if (t.vendorOrderId == vendorOrderId) return t;
    }
    return null;
  }

  ChatThread? byConversation(String conversationId) {
    for (final t in threads) {
      if (t.conversationId == conversationId) return t;
    }
    return null;
  }

  Future<void> start() async {
    if (_started) return refresh();
    _started = true;
    _frames = session.realtime.frames.listen(_onFrame);
    _reconnects = session.realtime.reconnected.listen((_) => refresh());
    try {
      await session.start();
    } catch (e) {
      error = e;
      notifyListeners();
    }
    await refresh();
  }

  Future<void> refresh() async {
    loading = true;
    notifyListeners();
    try {
      final response = await _api.getChatThreads(
        query: {'branch_id': session.branchId},
      );
      final rows = (response.object['threads'] as List? ?? const [])
          .map((r) => ChatThread.fromJson(Map<String, dynamic>.from(r as Map)))
          .where((t) => t.conversationId.isNotEmpty)
          .toList();
      threads = rows;
      error = null;
      for (final t in rows) {
        if (t.open) session.realtime.subscribe(t.conversationId);
      }
      await Future.wait(rows.map(_loadPreview));
      _sort();
    } catch (e) {
      error = e;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> _loadPreview(ChatThread t) async {
    try {
      final token = await session.clientToken();
      final latest = await session.api.messages(
        token,
        t.conversationId,
        limit: 1,
        beforeSequence: 1 << 31,
      );
      if (latest.isNotEmpty) lastMessage[t.conversationId] = latest.first;
      unread[t.conversationId] = await session.api.unread(
        token,
        t.conversationId,
      );
    } catch (_) {
      // A chat whose preview cannot be read still lists; it shows no preview.
    }
  }

  void _sort() {
    DateTime when(ChatThread t) =>
        lastMessage[t.conversationId]?.createdAt ??
        t.closedAt ??
        DateTime.fromMillisecondsSinceEpoch(0);
    threads = [...threads]
      ..sort((a, b) {
        if (a.open != b.open) return a.open ? -1 : 1;
        return when(b).compareTo(when(a));
      });
  }

  void _onFrame(RealtimeFrame frame) {
    final id = frame.conversationId;
    if (id == null || frame.type != 'event') return;
    if (frame.eventType == 'message.created') {
      final thread = byConversation(id);
      if (thread == null) {
        // A chat that opened after the list loaded.
        unawaited(refresh());
        return;
      }
      unawaited(
        _loadPreview(thread).then((_) {
          _sort();
          notifyListeners();
        }),
      );
    } else if (frame.eventType == 'conversation.updated' ||
        frame.eventType == 'member.removed') {
      unawaited(refresh());
    }
  }

  /// The open chat screen reports that it read everything.
  void markSeen(String conversationId) {
    if ((unread[conversationId] ?? 0) == 0) return;
    unread[conversationId] = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    _frames?.cancel();
    _reconnects?.cancel();
    super.dispose();
  }
}
