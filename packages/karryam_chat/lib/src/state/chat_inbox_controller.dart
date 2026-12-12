import 'dart:async';

import 'package:flutter/widgets.dart';

import '../cfmeet/cfmeet_api.dart';
import '../cfmeet/cfmeet_realtime.dart';
import '../chat_backend.dart';
import 'chat_session.dart';

/// The chat list: every chat of the account with its last message and unread
/// count, kept live over the realtime channel.
class ChatInboxController extends ChangeNotifier with WidgetsBindingObserver {
  ChatInboxController({required this.session});

  /// How often the list is checked for chats that opened or closed. A new
  /// chat sends this account nothing over realtime until it is subscribed,
  /// so without this an order's chat would only appear on the next reload.
  static const checkEvery = Duration(seconds: 30);

  final ChatSession session;

  List<ChatThread> threads = const [];
  final Map<String, ChatMessage> lastMessage = {};
  final Map<String, int> unread = {};

  /// The conversation on screen right now, if any: its new messages raise no
  /// alert. Set by the chat screen.
  String? viewing;

  final _alerts = StreamController<ChatAlert>.broadcast();
  final Map<String, String> _alerted = {};

  /// A new message from someone else in a chat that is not on screen.
  Stream<ChatAlert> get alerts => _alerts.stream;
  bool loading = false;
  Object? error;
  StreamSubscription<RealtimeFrame>? _frames;
  StreamSubscription<void>? _reconnects;
  Timer? _check;
  bool _checking = false;
  bool _started = false;
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  int get totalUnread => unread.values.fold(0, (a, b) => a + b);

  /// The chat about [reference] (an order, delivery or booking), preferring
  /// one of [kind] when given.
  ChatThread? byReference(String reference, {String? kind}) {
    for (final t in threads) {
      if (t.reference == reference && (kind == null || t.kind == kind)) {
        return t;
      }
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
    if (_disposed) return;
    if (_started) return refresh();
    _started = true;
    _frames = session.realtime.frames.listen(_onFrame);
    _reconnects = session.realtime.reconnected.listen((_) => refresh());
    _check = Timer.periodic(checkEvery, (_) => unawaited(checkForChanges()));
    WidgetsBinding.instance.addObserver(this);
    try {
      await session.start();
    } catch (e) {
      error = e;
      notifyListeners();
    }
    if (!_disposed) await refresh();
  }

  Future<void> refresh() async {
    if (_disposed) return;
    loading = true;
    notifyListeners();
    try {
      final rows = (await session.backend.threads())
          .where((t) => t.conversationId.isNotEmpty)
          .toList();
      if (_disposed) return;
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

  /// A light look at the chat list: reloads only when a chat opened, closed
  /// or changed hands since the last load.
  Future<void> checkForChanges() async {
    if (_disposed || _checking || loading) return;
    _checking = true;
    try {
      final rows = (await session.backend.threads())
          .where((t) => t.conversationId.isNotEmpty)
          .toList();
      String key(Iterable<ChatThread> list) => ([
        for (final t in list) '${t.threadId}:${t.state}:${t.counterpartUserId}',
      ]..sort()).join(',');
      if (key(rows) != key(threads)) await refresh();
    } catch (_) {
      // Checked again shortly.
    } finally {
      _checking = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back in the foreground: catch up on anything missed while away.
    if (state == AppLifecycleState.resumed) unawaited(checkForChanges());
  }

  Future<bool> _loadPreview(ChatThread t) async {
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
      // A failed preview must not claim delivery to this device.
      return false;
    }
    return true;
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
    if (id == null) return;
    if (frame.type == 'subscribed') {
      final thread = byConversation(id);
      final position = (frame.raw['afterEventSequence'] as num?)?.toInt();
      if (thread != null && position != null && position > 0) {
        unawaited(
          _loadPreview(thread).then((received) {
            if (received && !_disposed) session.realtime.ack(id, position);
          }),
        );
      }
      return;
    }
    if (frame.type != 'event') return;
    // Receiving a message in the inbox counts as delivered, even when its
    // conversation is not open. Reading it remains a separate room action.
    final sequence = frame.eventSequence;
    if (sequence != null) session.realtime.ack(id, sequence);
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
          _alert(thread);
        }),
      );
    } else if (frame.eventType == 'conversation.updated' ||
        frame.eventType == 'member.removed') {
      unawaited(refresh());
    }
  }

  void _alert(ChatThread thread) {
    final m = lastMessage[thread.conversationId];
    if (m == null ||
        m.announcement ||
        m.deleted ||
        m.senderId == session.principalId ||
        thread.conversationId == viewing ||
        _alerted[thread.conversationId] == m.id ||
        _alerts.isClosed) {
      return;
    }
    _alerted[thread.conversationId] = m.id;
    _alerts.add(
      ChatAlert(
        thread: thread,
        from: thread.supportNames[m.senderId] ?? thread.counterpartName,
        text: m.text,
      ),
    );
  }

  /// The open chat screen reports that it read everything.
  void markSeen(String conversationId) {
    if ((unread[conversationId] ?? 0) == 0) return;
    unread[conversationId] = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _check?.cancel();
    if (_started) WidgetsBinding.instance.removeObserver(this);
    _frames?.cancel();
    _reconnects?.cancel();
    unawaited(_alerts.close());
    super.dispose();
  }
}

/// A new message to show while the person is elsewhere in the app.
class ChatAlert {
  ChatAlert({required this.thread, required this.from, required this.text});
  final ChatThread thread;
  final String from, text;
}
