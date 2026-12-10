import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart';

import '../cfmeet/cfmeet_api.dart';
import '../chat_backend.dart';
import 'chat_inbox_controller.dart';
import 'chat_session.dart';

enum CallPhase { idle, outgoing, incoming, connecting, connected, ended }

/// The account's voice calls. Voice only, never recorded: the app's Karryam
/// service and communication-service place the call, CF Meet rings it, and the audio
/// flows through the call's own media room.
class CallController extends ChangeNotifier {
  CallController({required this.session, required this.inbox});

  final ChatSession session;
  final ChatInboxController inbox;

  CallPhase phase = CallPhase.idle;
  String? callId;
  String peerName = '';
  String? endedReason;
  bool muted = false;
  bool speaker = false;
  DateTime? connectedAt;

  CallInvitation? _invitation;
  Room? _room;
  WebSocket? _signal;
  bool _closed = false;
  bool _disposed = false;
  Timer? _reconnect;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  int _failures = 0;
  Timer? _ringTimeout, _clearEnded, _invitationWatch;

  /// The callee's phone is ringing (CF Meet's call.ringing), so the caller
  /// sees "Ringing…" rather than "Calling…".
  bool remoteRinging = false;

  bool get busy => phase != CallPhase.idle && phase != CallPhase.ended;

  // ---- signaling ----

  Future<void> start() async {
    if (_disposed) return;
    _closed = false;
    await _connect();
  }

  Future<void> _connect() async {
    if (_closed) return;
    try {
      final endpoint = await session.callingEndpoint();
      final socket = await WebSocket.connect(
        session.api.signalingUri().toString(),
        protocols: const ['cfmeet.signaling.v1'],
        headers: {'Authorization': 'Bearer ${endpoint.signaling}'},
      ).timeout(const Duration(seconds: 15));
      if (_closed) {
        await socket.close();
        return;
      }
      _signal = socket;
      _failures = 0;
      socket.listen(
        _onSignal,
        onDone: _onDown,
        onError: (_) => _onDown(),
        cancelOnError: true,
      );
      Timer.periodic(const Duration(seconds: 25), (t) {
        if (_signal != socket) return t.cancel();
        try {
          socket.add(jsonEncode({'type': 'ping'}));
        } catch (_) {}
      });
    } catch (_) {
      _onDown();
    }
  }

  void _onDown() {
    _signal = null;
    if (_closed) return;
    _failures++;
    final seconds = min(30, pow(2, min(_failures - 1, 5)).toInt());
    _reconnect?.cancel();
    _reconnect = Timer(Duration(seconds: seconds), _connect);
  }

  void _onSignal(dynamic data) {
    if (data is! String) return;
    final Object? frame;
    try {
      frame = jsonDecode(data);
    } catch (_) {
      return;
    }
    if (frame is! Map) return;
    if (frame['type'] == 'signaling.ready') {
      // A call that rang while this phone was offline is recovered here.
      unawaited(_recover());
      return;
    }
    final type = '${frame['type']}';
    final id = frame['callId'] as String?;
    if (type == 'call.incoming' && frame['invitation'] is Map && !busy) {
      final inv = Map<String, dynamic>.from(frame['invitation'] as Map);
      _ring(
        CallInvitation(
          id: inv['invitationId'] as String,
          callId: id!,
          callVersion: (frame['callVersion'] as num?)?.toInt() ?? 0,
          status: '${inv['status']}',
          actionable: true,
          expiresAt:
              DateTime.tryParse('${inv['expiresAt']}') ??
              DateTime.now().add(const Duration(seconds: 45)),
        ),
        '${inv['callerDisplayName'] ?? ''}',
      );
      return;
    }
    if (id == null || id != callId) return;
    switch (type) {
      case 'call.ringing':
        if (phase == CallPhase.outgoing && !remoteRinging) {
          remoteRinging = true;
          notifyListeners();
        }
      case 'call.answered':
      case 'call.connected':
        if (phase == CallPhase.outgoing || phase == CallPhase.connecting) {
          _connected();
        }
      case 'call.declined':
      case 'call.busy':
        _finish('No answer');
      case 'call.no_answer':
      case 'call.invitation_expired':
        _finish(phase == CallPhase.incoming ? 'Missed call' : 'No answer');
      case 'call.cancelled':
      case 'call.ring_cancelled':
        _finish(phase == CallPhase.incoming ? 'Missed call' : 'Call cancelled');
      case 'call.answered_elsewhere':
        _finish('Answered on another device');
      case 'call.ended':
      case 'call.failed':
        _finish(type == 'call.failed' ? 'Call failed' : 'Call ended');
    }
  }

  /// While a call rings here, re-check the invitation every few seconds, so a
  /// caller who hangs up is reflected even if the live event was missed.
  void _watchInvitation(CallInvitation invitation) {
    _invitationWatch?.cancel();
    _invitationWatch = Timer.periodic(const Duration(seconds: 3), (t) async {
      if (phase != CallPhase.incoming || callId != invitation.callId) {
        t.cancel();
        return;
      }
      try {
        final endpoint = await session.callingEndpoint();
        final offers = await session.api.invitations(endpoint.signaling);
        final live = offers.any(
          (o) =>
              o.callId == invitation.callId &&
              o.actionable &&
              o.expiresAt.isAfter(DateTime.now()),
        );
        if (!live && phase == CallPhase.incoming) _finish('Missed call');
      } catch (_) {
        // A failed check leaves the ring alone; the next check retries.
      }
    });
  }

  Future<void> _recover() async {
    if (busy) return;
    try {
      final endpoint = await session.callingEndpoint();
      final offers = await session.api.invitations(endpoint.signaling);
      for (final offer in offers) {
        if (offer.actionable && offer.expiresAt.isAfter(DateTime.now())) {
          _ring(offer, '');
          break;
        }
      }
    } catch (_) {}
  }

  void _ring(CallInvitation invitation, String name) {
    _invitation = invitation;
    callId = invitation.callId;
    peerName = name;
    phase = CallPhase.incoming;
    endedReason = null;
    _watchInvitation(invitation);
    _ringTimeout?.cancel();
    _ringTimeout = Timer(
      invitation.expiresAt.difference(DateTime.now()) +
          const Duration(seconds: 2),
      () {
        if (phase == CallPhase.incoming) _finish('Missed call');
      },
    );
    notifyListeners();
  }

  // ---- actions ----

  /// Rings the customer of [thread].
  Future<void> call(ChatThread thread) async {
    if (busy) return;
    phase = CallPhase.outgoing;
    remoteRinging = false;
    peerName = thread.counterpartName;
    endedReason = null;
    muted = false;
    notifyListeners();
    try {
      final endpoint = await session.callingEndpoint();
      final placed = await session.backend.placeCall(
        thread.threadId,
        endpointId: endpoint.endpointId,
        requestKey: _requestKey(),
      );
      callId = placed.callId;
      final sessionId = placed.sessionId;
      if (sessionId != null && sessionId.isNotEmpty) {
        // Join the audio now, so it is live the moment the customer answers.
        await _join(endpoint.signaling, sessionId);
      }
      _ringTimeout?.cancel();
      _ringTimeout = Timer(const Duration(seconds: 50), () {
        if (phase == CallPhase.outgoing) unawaited(hangUp(reason: 'No answer'));
      });
    } catch (e) {
      _finish('Call could not start');
    }
  }

  Future<void> accept() async {
    final invitation = _invitation;
    if (phase != CallPhase.incoming || invitation == null) return;
    phase = CallPhase.connecting;
    notifyListeners();
    try {
      final endpoint = await session.callingEndpoint();
      final sessionId = await session.api.acceptInvitation(
        endpoint.signaling,
        invitation,
      );
      await _join(endpoint.signaling, sessionId);
      _connected();
    } catch (_) {
      _finish('Call could not connect');
    }
  }

  Future<void> decline() async {
    final invitation = _invitation;
    if (phase != CallPhase.incoming || invitation == null) return;
    _finish('Declined');
    try {
      final endpoint = await session.callingEndpoint();
      await session.api.declineInvitation(endpoint.signaling, invitation);
    } catch (_) {}
  }

  Future<void> hangUp({String reason = 'Call ended'}) async {
    final id = callId;
    _finish(reason);
    if (id == null) return;
    try {
      await session.backend.endCall(id);
    } catch (_) {
      // The server also ends calls when the order closes; nothing else to do.
    }
  }

  Future<void> toggleMute() async {
    muted = !muted;
    await _room?.localParticipant?.setMicrophoneEnabled(!muted);
    notifyListeners();
  }

  Future<void> toggleSpeaker() async {
    speaker = !speaker;
    try {
      await AudioManager.instance.setSpeakerOutputPreferred(
        speaker,
        force: true,
      );
    } catch (_) {}
    notifyListeners();
  }

  // ---- media ----

  Future<void> _join(String signaling, String sessionId) async {
    final credential = await session.api.mediaCredential(signaling, sessionId);
    final room = Room(
      roomOptions: const RoomOptions(adaptiveStream: false, dynacast: false),
    );
    _room = room;
    room.createListener()
      ..on<RoomDisconnectedEvent>((_) {
        if (phase == CallPhase.connected) _finish('Call ended');
      })
      ..on<ParticipantDisconnectedEvent>((_) {
        if (phase == CallPhase.connected && room.remoteParticipants.isEmpty) {
          unawaited(hangUp());
        }
      });
    await room.connect(credential.url, credential.token);
    // Voice only: the camera is never published.
    await room.localParticipant?.setMicrophoneEnabled(!muted);
    try {
      await AudioManager.instance.setSpeakerOutputPreferred(
        speaker,
        force: true,
      );
    } catch (_) {}
  }

  void _connected() {
    _ringTimeout?.cancel();
    phase = CallPhase.connected;
    connectedAt = DateTime.now();
    notifyListeners();
  }

  void _finish(String reason) {
    if (phase == CallPhase.idle || phase == CallPhase.ended) return;
    _ringTimeout?.cancel();
    _invitationWatch?.cancel();
    remoteRinging = false;
    phase = CallPhase.ended;
    endedReason = reason;
    final room = _room;
    _room = null;
    unawaited(room?.disconnect());
    unawaited(room?.dispose());
    notifyListeners();
    _clearEnded?.cancel();
    _clearEnded = Timer(const Duration(milliseconds: 1600), () {
      phase = CallPhase.idle;
      callId = null;
      _invitation = null;
      connectedAt = null;
      muted = false;
      speaker = false;
      notifyListeners();
    });
  }

  static String _requestKey() {
    final r = Random.secure();
    return List.generate(
      16,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<void> close() async {
    _closed = true;
    _reconnect?.cancel();
    if (busy) await hangUp();
    await _signal?.close();
  }

  @override
  void dispose() {
    _disposed = true;
    _closed = true;
    _reconnect?.cancel();
    _ringTimeout?.cancel();
    _clearEnded?.cancel();
    _invitationWatch?.cancel();
    super.dispose();
  }
}
