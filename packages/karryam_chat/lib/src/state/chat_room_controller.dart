import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../cfmeet/photo_format.dart';

import '../cfmeet/cfmeet_api.dart';
import '../cfmeet/cfmeet_realtime.dart';
import '../chat_backend.dart';
import 'chat_inbox_controller.dart';
import 'chat_session.dart';

enum OutgoingState { sending, failed }

/// A message this device is still sending. It shows at once, in place, and
/// keeps its client id so a retry can never post it twice.
class OutgoingMessage {
  OutgoingMessage({
    required this.clientMessageId,
    required this.text,
    this.replyToId,
    this.bytes,
    this.kind,
    this.mediaType,
    this.fileName,
    this.durationMs,
  }) : createdAt = DateTime.now();

  final String clientMessageId, text;
  final String? replyToId, kind, mediaType, fileName;
  final Uint8List? bytes;
  final int? durationMs;
  final DateTime createdAt;
  OutgoingState state = OutgoingState.sending;
  String? attachmentId;
}

/// Delivered and read positions of the other side.
enum Tick { sent, delivered, read }

/// One open chat: its messages, sending, replies, typing and ticks.
class ChatRoomController extends ChangeNotifier {
  ChatRoomController({
    required this.session,
    required this.thread,
    required this.inbox,
  });

  final ChatSession session;
  final ChatThread thread;
  final ChatInboxController inbox;

  final List<ChatMessage> messages = [];

  /// Calls with this customer while this chat was open, oldest first.
  List<CallLogEntry> calls = const [];
  ConversationFacts? _facts;
  final List<OutgoingMessage> outgoing = [];
  final Map<String, ChatAttachment> attachments = {};
  final Map<String, Uint8List> _bytes = {};
  final Map<String, Future<Uint8List>> _downloads = {};

  bool loading = true;
  bool loadingOlder = false;
  bool hasOlder = true;
  Object? error;
  ChatMessage? replyTo;
  bool otherTyping = false;
  bool _ended = false;
  int _otherDelivered = 0, _otherRead = 0, _myRead = 0;
  Timer? _typingTimeout, _typingSend;
  bool _iAmTyping = false;
  StreamSubscription<RealtimeFrame>? _frames;
  StreamSubscription<void>? _reconnects;
  bool _visible = true;

  String get conversationId => thread.conversationId;

  /// Closed orders keep their history, read-only.
  bool get canSend => thread.canMessage && !_ended;
  bool get canCall => thread.canCall && !_ended;

  bool mine(ChatMessage m) => m.senderId == session.principalId;

  /// The newest list entry for this chat: support may have joined since.
  ChatThread get _latest => inbox.byConversation(conversationId) ?? thread;

  /// The support agent's name when Karryam Support sent [m].
  String? supportName(ChatMessage m) => _latest.supportNames[m.senderId];

  /// Who sent [m], as shown above a quote.
  String senderName(ChatMessage m) =>
      mine(m) ? 'You' : supportName(m) ?? thread.counterpartName;

  /// Whether [principal] is the other side (not this account, not support).
  bool _isCounterpart(Object? principal) {
    if (principal == session.principalId) return false;
    final id = _latest.counterpartUserId;
    if (id.isNotEmpty) return principal == id;
    return !_latest.supportNames.containsKey(principal);
  }

  final Set<String> _askedAbout = {};

  /// A sender who is neither side is support who just joined: refresh the
  /// list once so their messages get their label.
  void _learnSenders(List<ChatMessage> fresh) {
    final latest = _latest;
    if (latest.counterpartUserId.isEmpty) return;
    for (final m in fresh) {
      final who = m.senderId;
      if (m.announcement ||
          who == session.principalId ||
          who == latest.counterpartUserId ||
          latest.supportNames.containsKey(who) ||
          !_askedAbout.add(who)) {
        continue;
      }
      unawaited(inbox.refresh().then((_) => notifyListeners()));
      return;
    }
  }

  Tick tickFor(ChatMessage m) {
    if (m.sequence <= _otherRead) return Tick.read;
    if (m.sequence <= _otherDelivered) return Tick.delivered;
    return Tick.sent;
  }

  ChatMessage? byId(String? id) {
    if (id == null) return null;
    for (final m in messages) {
      if (m.id == id) return m;
    }
    return null;
  }

  Future<void> open() async {
    _frames = session.realtime.frames.listen(_onFrame);
    _reconnects = session.realtime.reconnected.listen((_) => _catchUp());
    session.realtime.subscribe(conversationId);
    try {
      final token = await session.clientToken();
      final newest = await session.api.messages(
        token,
        conversationId,
        beforeSequence: 1 << 31,
      );
      messages
        ..clear()
        ..addAll(newest.reversed);
      hasOlder = newest.length >= 40;
      error = null;
      await _loadAttachmentInfo(messages);
    } catch (e) {
      error = e;
    }
    loading = false;
    notifyListeners();
    session.realtime.queryReceipts(conversationId);
    await _markRead();
    await loadCalls();
  }

  /// Reads this chat's calls from CF Meet's call history: calls with the
  /// customer between the chat opening and closing, so the same customer's
  /// other orders never show here.
  Future<void> loadCalls() async {
    try {
      final facts = _facts ??= await session.api.conversation(
        await session.clientToken(),
        conversationId,
      );
      final others = facts.memberIds.difference({session.principalId});
      final endpoint = await session.callingEndpoint();
      final history = await session.api.callHistory(
        endpoint.signaling,
        since: facts.createdAt,
      );
      final until =
          thread.closedAt ?? DateTime.now().add(const Duration(days: 1));
      calls =
          history
              .where(
                (e) =>
                    e.settled &&
                    e.at.isBefore(until) &&
                    e.counterpartIds.any(others.contains),
              )
              .toList()
            ..sort((a, b) => a.at.compareTo(b.at));
      notifyListeners();
    } catch (_) {
      // The chat works without its call log.
    }
  }

  Future<void> loadOlder() async {
    if (loadingOlder || !hasOlder || messages.isEmpty) return;
    loadingOlder = true;
    notifyListeners();
    try {
      final older = await session.api.messages(
        await session.clientToken(),
        conversationId,
        beforeSequence: messages.first.sequence,
      );
      messages.insertAll(0, older.reversed);
      hasOlder = older.length >= 40;
      await _loadAttachmentInfo(older);
    } catch (_) {}
    loadingOlder = false;
    notifyListeners();
  }

  /// Re-reads anything that arrived while the connection was down.
  Future<void> _catchUp() async {
    final after = messages.isEmpty ? 0 : messages.last.sequence;
    try {
      final fresh = await session.api.messages(
        await session.clientToken(),
        conversationId,
        afterSequence: after,
      );
      _merge(fresh);
      _learnSenders(fresh);
      await _loadAttachmentInfo(fresh);
      notifyListeners();
      session.realtime.queryReceipts(conversationId);
      await _markRead();
    } catch (_) {}
  }

  void _merge(List<ChatMessage> fresh) {
    for (final m in fresh) {
      if (messages.any((e) => e.id == m.id)) continue;
      outgoing.removeWhere((o) => o.clientMessageId == m.clientMessageId);
      messages.add(m);
    }
    messages.sort((a, b) => a.sequence.compareTo(b.sequence));
  }

  void _onFrame(RealtimeFrame frame) {
    if (frame.conversationId != conversationId) return;
    switch (frame.type) {
      case 'event':
        final seq = frame.eventSequence;
        if (seq != null) session.realtime.ack(conversationId, seq);
        switch (frame.eventType) {
          case 'message.created':
          case 'message.edited':
          case 'message.deleted':
            unawaited(_catchUp());
          case 'delivery.cursor.updated':
          case 'read.cursor.updated':
            session.realtime.queryReceipts(conversationId);
          case 'conversation.updated':
            // Closing is the usual update; the list says what changed.
            unawaited(
              inbox.refresh().then((_) {
                final now = inbox.byConversation(conversationId);
                if (now != null && !now.canMessage) {
                  _ended = true;
                  notifyListeners();
                }
              }),
            );
        }
      case 'typing':
        // Support reading along never shows as the other side typing.
        if (!_isCounterpart(frame.raw['principalId'])) return;
        otherTyping = frame.raw['state'] == 'started';
        _typingTimeout?.cancel();
        if (otherTyping) {
          // A lost "stopped" never leaves the indicator on.
          _typingTimeout = Timer(const Duration(seconds: 6), () {
            otherTyping = false;
            notifyListeners();
          });
        }
        notifyListeners();
      case 'receipts.snapshot':
        for (final m in (frame.raw['members'] as List? ?? const [])) {
          // Only the other side's receipts make the ticks, never support's.
          if (m is! Map || !_isCounterpart(m['principalId'])) continue;
          _otherDelivered = max(
            _otherDelivered,
            (m['deliveredSequence'] as num?)?.toInt() ?? 0,
          );
          _otherRead = max(
            _otherRead,
            (m['readSequence'] as num?)?.toInt() ?? 0,
          );
        }
        notifyListeners();
    }
  }

  /// Called by the screen when it is shown or hidden.
  void setVisible(bool visible) {
    _visible = visible;
    if (visible) unawaited(_markRead());
  }

  Future<void> _markRead() async {
    if (!_visible || messages.isEmpty) return;
    final last = messages.last.sequence;
    if (last <= _myRead) return;
    _myRead = last;
    inbox.markSeen(conversationId);
    try {
      await session.api.markRead(
        await session.clientToken(),
        conversationId,
        last,
      );
    } catch (_) {
      _myRead = 0;
    }
  }

  // ---- composing ----

  void setReply(ChatMessage? message) {
    replyTo = message;
    notifyListeners();
  }

  /// Called on every keystroke; sends "typing" at most every few seconds and
  /// "stopped" after a pause.
  void composing(String text) {
    if (!canSend) return;
    final typing = text.trim().isNotEmpty;
    if (typing && !_iAmTyping) {
      _iAmTyping = true;
      session.realtime.typing(conversationId, true);
    }
    _typingSend?.cancel();
    _typingSend = Timer(const Duration(seconds: 3), () {
      if (_iAmTyping) {
        _iAmTyping = false;
        session.realtime.typing(conversationId, false);
      }
    });
    if (!typing && _iAmTyping) {
      _iAmTyping = false;
      session.realtime.typing(conversationId, false);
    }
  }

  Future<void> sendText(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || !canSend) return;
    await _send(
      OutgoingMessage(
        clientMessageId: _uuid(),
        text: trimmed,
        replyToId: replyTo?.id,
      ),
    );
  }

  Future<void> sendPhoto(
    Uint8List bytes,
    String mediaType,
    String fileName, {
    String caption = '',
  }) => _send(
    OutgoingMessage(
      clientMessageId: _uuid(),
      // CF Meet's MANAGED messages need text; a photo without a caption
      // carries a short label the other side's app hides under the image.
      text: caption.trim().isEmpty ? 'Photo' : caption.trim(),
      replyToId: replyTo?.id,
      bytes: bytes,
      kind: 'IMAGE',
      mediaType: photoMediaType(bytes, mediaType),
      fileName: fileName,
    ),
  );

  Future<void> sendVoice(Uint8List bytes, int durationMs) => _send(
    OutgoingMessage(
      clientMessageId: _uuid(),
      text: 'Voice message',
      replyToId: replyTo?.id,
      bytes: bytes,
      kind: 'VOICE_NOTE',
      mediaType: 'audio/mp4',
      fileName: 'voice-note.m4a',
      durationMs: durationMs,
    ),
  );

  Future<void> _send(OutgoingMessage message) async {
    if (!canSend) return;
    replyTo = null;
    if (!outgoing.contains(message)) outgoing.add(message);
    message.state = OutgoingState.sending;
    if (_iAmTyping) {
      _iAmTyping = false;
      session.realtime.typing(conversationId, false);
    }
    notifyListeners();
    try {
      final token = await session.clientToken();
      if (message.bytes != null && message.attachmentId == null) {
        message.attachmentId = await session.api.upload(
          token,
          conversationId,
          bytes: message.bytes!,
          kind: message.kind!,
          mediaType: message.mediaType!,
          fileName: message.fileName!,
          durationMs: message.durationMs,
          currentToken: session.clientToken,
        );
        _bytes[message.attachmentId!] = message.bytes!;
      }
      final sent = await session.api.send(
        await session.clientToken(),
        conversationId,
        clientMessageId: message.clientMessageId,
        text: message.text,
        replyToMessageId: message.replyToId,
        attachmentIds: [?message.attachmentId],
      );
      if (message.attachmentId != null) {
        attachments[message.attachmentId!] = ChatAttachment(
          id: message.attachmentId!,
          kind: message.kind!,
          mediaType: message.mediaType!,
          fileName: message.fileName!,
          durationMs: message.durationMs,
        );
      }
      _merge([sent]);
    } on CfMeetException catch (e) {
      if (e.gone) {
        _ended = true;
        outgoing.remove(message);
      } else {
        message.state = OutgoingState.failed;
      }
    } catch (_) {
      message.state = OutgoingState.failed;
    }
    notifyListeners();
  }

  Future<void> retry(OutgoingMessage message) => _send(message);

  void discard(OutgoingMessage message) {
    outgoing.remove(message);
    notifyListeners();
  }

  // ---- attachments ----

  Future<void> _loadAttachmentInfo(Iterable<ChatMessage> list) async {
    final token = await session.clientToken();
    await Future.wait([
      for (final m in list)
        for (final id in m.attachmentIds)
          if (!attachments.containsKey(id))
            session.api
                .attachment(token, conversationId, id)
                .then((a) => attachments[id] = a)
                .catchError(
                  (_) => ChatAttachment(
                    id: id,
                    kind: 'FILE',
                    mediaType: '',
                    fileName: '',
                  ),
                ),
    ]);
  }

  Uint8List? cachedBytes(String attachmentId) => _bytes[attachmentId];

  /// Bytes of an attachment, downloaded once per screen.
  Future<Uint8List> bytes(String attachmentId) {
    final cached = _bytes[attachmentId];
    if (cached != null) return Future.value(cached);
    return _downloads[attachmentId] ??= () async {
      final data = await session.api.download(
        await session.clientToken(),
        conversationId,
        attachmentId,
      );
      _bytes[attachmentId] = data;
      return data;
    }();
  }

  static String _uuid() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    String h(int from, int to) => b
        .sublist(from, to)
        .map((x) => x.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${h(0, 4)}-${h(4, 6)}-${h(6, 8)}-${h(8, 10)}-${h(10, 16)}';
  }

  @override
  void dispose() {
    if (_iAmTyping) session.realtime.typing(conversationId, false);
    _typingTimeout?.cancel();
    _typingSend?.cancel();
    _frames?.cancel();
    _reconnects?.cancel();
    super.dispose();
  }
}
