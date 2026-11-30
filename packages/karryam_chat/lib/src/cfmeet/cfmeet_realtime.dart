import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'cfmeet_api.dart';

/// One frame from CF Meet's realtime channel, reduced to what chat needs.
class RealtimeFrame {
  RealtimeFrame(this.type, this.conversationId, this.raw);
  final String type;
  final String? conversationId;
  final Map<String, dynamic> raw;

  /// For `event` frames: the event type, such as `message.created`.
  String? get eventType {
    final event = raw['event'];
    if (event is Map) return event['type'] as String?;
    return raw['eventType'] as String?;
  }

  int? get eventSequence =>
      (raw['eventSequence'] as num?)?.toInt() ??
      ((raw['event'] is Map)
          ? ((raw['event'] as Map)['eventSequence'] as num?)?.toInt()
          : null);
}

/// Keeps one realtime connection for the branch's chats: subscribes to the
/// open conversations, reconnects with backoff, and re-subscribes after every
/// reconnect, so a dropped network never loses the live view (missed messages
/// are re-read over HTTP by whoever listens to [reconnected]).
class CfMeetRealtime {
  CfMeetRealtime(this._api, this._clientToken);

  final CfMeetApi _api;

  /// Returns a currently valid client token, renewing the device if needed.
  final Future<String> Function() _clientToken;

  final _frames = StreamController<RealtimeFrame>.broadcast();
  final _reconnected = StreamController<void>.broadcast();
  final _subscribed = <String>{};
  WebSocket? _socket;
  bool _closed = false;
  int _failures = 0;
  Timer? _ping;

  Stream<RealtimeFrame> get frames => _frames.stream;

  /// Fires after a reconnect: listeners re-read what they may have missed.
  Stream<void> get reconnected => _reconnected.stream;

  bool get connected => _socket != null;

  Future<void> start() async {
    _closed = false;
    await _connect();
  }

  Future<void> _connect() async {
    if (_closed) return;
    try {
      final ticket = await _api.realtimeTicket(await _clientToken());
      final socket = await WebSocket.connect(
        ticket.uri.toString(),
        protocols: ticket.protocols,
      ).timeout(const Duration(seconds: 15));
      if (_closed) {
        await socket.close();
        return;
      }
      _socket = socket;
      final wasReconnect = _failures > 0;
      _failures = 0;
      for (final id in _subscribed) {
        _send({'type': 'subscribe', 'conversationId': id});
      }
      _ping?.cancel();
      _ping = Timer.periodic(
        const Duration(seconds: 25),
        (_) => _send({'type': 'ping'}),
      );
      socket.listen(
        _onData,
        onDone: _onDown,
        onError: (_) => _onDown(),
        cancelOnError: true,
      );
      if (wasReconnect) _reconnected.add(null);
    } catch (_) {
      _onDown();
    }
  }

  void _onData(dynamic data) {
    if (data is! String) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(data);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final frame = Map<String, dynamic>.from(decoded);
    _frames.add(
      RealtimeFrame(
        '${frame['type']}',
        frame['conversationId'] as String? ??
            ((frame['event'] is Map)
                ? (frame['event'] as Map)['conversationId'] as String?
                : null),
        frame,
      ),
    );
  }

  void _onDown() {
    _ping?.cancel();
    _socket = null;
    if (_closed) return;
    _failures++;
    // 1s, 2s, 4s ... capped at 30s, with jitter so many phones do not
    // reconnect in lockstep after an outage.
    final base = min(30, pow(2, min(_failures - 1, 5)).toInt());
    final wait = Duration(milliseconds: base * 1000 + Random().nextInt(700));
    Timer(wait, _connect);
  }

  void _send(Map<String, Object?> frame) {
    final socket = _socket;
    if (socket == null) return;
    try {
      socket.add(jsonEncode(frame));
    } catch (_) {}
  }

  void subscribe(String conversationId) {
    if (_subscribed.add(conversationId)) {
      _send({'type': 'subscribe', 'conversationId': conversationId});
    }
  }

  void unsubscribe(String conversationId) {
    if (_subscribed.remove(conversationId)) {
      _send({'type': 'unsubscribe', 'conversationId': conversationId});
    }
  }

  /// Typing indicator: `started` while composing, `stopped` when done.
  void typing(String conversationId, bool started) => _send({
    'type': 'typing',
    'conversationId': conversationId,
    'state': started ? 'started' : 'stopped',
  });

  /// Tells CF Meet this device received events up to [sequence] (the
  /// "delivered" tick other members see).
  void ack(String conversationId, int sequence) => _send({
    'type': 'ack',
    'conversationId': conversationId,
    'eventSequence': sequence,
  });

  /// Asks for everyone's delivered/read positions; answered by a
  /// `receipts.snapshot` frame.
  void queryReceipts(String conversationId) =>
      _send({'type': 'receipts.query', 'conversationId': conversationId});

  Future<void> close() async {
    _closed = true;
    _ping?.cancel();
    await _socket?.close();
    _socket = null;
    await _frames.close();
    await _reconnected.close();
  }
}
