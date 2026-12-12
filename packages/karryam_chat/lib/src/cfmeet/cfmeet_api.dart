import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'photo_format.dart';

/// CF Meet's device API, used with the branch's own short-lived tokens only.
/// The app's Karryam service issues the user token; nothing here ever holds a Karryam
/// platform key, and no phone number or email is ever sent.
class CfMeetApi {
  CfMeetApi({http.Client? client, String? origin})
    : _http = client ?? http.Client(),
      origin = origin ?? defaultOrigin;

  static const defaultOrigin = String.fromEnvironment(
    'CFMEET_API_ORIGIN',
    defaultValue: 'https://api.cfmeet.com',
  );

  final http.Client _http;
  final String origin;

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse(origin + path).replace(queryParameters: query);

  Future<Map<String, dynamic>> _json(
    String method,
    String path, {
    required String auth,
    Object? body,
    Map<String, String>? query,
    bool idempotent = true,
  }) async {
    final request = http.Request(method, _uri(path, query))
      ..headers['Authorization'] = auth
      ..headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    if (method != 'GET' && idempotent) {
      request.headers['Idempotency-Key'] = _key();
    }
    final response = await http.Response.fromStream(
      await _http.send(request).timeout(const Duration(seconds: 20)),
    );
    final decoded = response.body.isEmpty ? null : jsonDecode(response.body);
    if (response.statusCode >= 300) {
      final error = decoded is Map ? decoded['error'] : null;
      throw CfMeetException(
        response.statusCode,
        error is Map ? '${error['code'] ?? ''}' : '',
      );
    }
    return decoded is Map ? Map<String, dynamic>.from(decoded) : {};
  }

  // ---- sessions ----

  /// Exchanges the user token for a chat device and its client token.
  Future<ChatDevice> openChatDevice(
    String userToken,
    String installationId, {
    String? renewDeviceId,
  }) async {
    final json = await _json(
      'POST',
      '/v1/messaging/user-sessions',
      auth: 'Bearer $userToken',
      body: {
        'installationId': installationId,
        'sessionDeviceId': ?renewDeviceId,
      },
    );
    return ChatDevice.fromJson(json);
  }

  /// Exchanges the user token for a calling endpoint and signaling credential.
  Future<CallingEndpoint> openCallingEndpoint(
    String userToken,
    String installationId,
  ) async {
    final json = await _json(
      'POST',
      '/v1/calling/user-sessions',
      auth: 'Bearer $userToken',
      body: {'installationId': installationId, 'kind': 'MOBILE'},
    );
    return CallingEndpoint.fromJson(json);
  }

  // ---- messages ----

  Future<List<ChatMessage>> messages(
    String clientToken,
    String conversationId, {
    int? beforeSequence,
    int? afterSequence,
    int limit = 40,
  }) async {
    final json = await _json(
      'GET',
      '/v1/conversations/$conversationId/messages',
      auth: 'CF-Client-Token $clientToken',
      query: {
        'limit': '$limit',
        'beforeSequence': ?beforeSequence?.toString(),
        'afterSequence': ?afterSequence?.toString(),
      },
    );
    return [
      for (final m in (json['messages'] as List? ?? const []))
        ChatMessage.fromJson(Map<String, dynamic>.from(m as Map)),
    ];
  }

  Future<ChatMessage> send(
    String clientToken,
    String conversationId, {
    required String clientMessageId,
    required String text,
    String? replyToMessageId,
    List<String> attachmentIds = const [],
  }) async {
    final json = await _json(
      'POST',
      '/v1/conversations/$conversationId/messages',
      auth: 'CF-Client-Token $clientToken',
      body: {
        'clientMessageId': clientMessageId,
        'text': text,
        'replyToMessageId': ?replyToMessageId,
        if (attachmentIds.isNotEmpty) 'attachmentIds': attachmentIds,
      },
    );
    return ChatMessage.fromJson(json);
  }

  Future<void> markRead(
    String clientToken,
    String conversationId,
    int sequence,
  ) async {
    await _json(
      'PUT',
      '/v1/conversations/$conversationId/read-cursor',
      auth: 'CF-Client-Token $clientToken',
      body: {'sequence': sequence},
    );
  }

  Future<int> unread(String clientToken, String conversationId) async {
    final json = await _json(
      'GET',
      '/v1/conversations/$conversationId/unread',
      auth: 'CF-Client-Token $clientToken',
    );
    return (json['unreadCount'] as num?)?.toInt() ?? 0;
  }

  // ---- attachments ----

  /// Uploads [bytes] and returns the attachment id once CF Meet has scanned
  /// it and marked it READY.
  Future<String> upload(
    String clientToken,
    String conversationId, {
    required Uint8List bytes,
    required String kind,
    required String mediaType,
    required String fileName,
    int? durationMs,
    Future<String> Function()? currentToken,
  }) async {
    final uploadMediaType = kind == 'IMAGE'
        ? photoMediaType(bytes, mediaType)
        : mediaType;
    final intent = await _json(
      'POST',
      '/v1/conversations/$conversationId/attachments',
      auth: 'CF-Client-Token $clientToken',
      body: {
        'kind': kind,
        'size': bytes.length,
        'sha256': sha256.convert(bytes).toString(),
        'mediaType': uploadMediaType,
        'fileName': fileName,
        'durationMs': ?durationMs,
      },
    );
    final attachmentId = intent['attachmentId'] as String;
    final upload = Map<String, dynamic>.from(intent['upload'] as Map);
    final put = http.Request(
      (upload['method'] as String?) ?? 'PUT',
      Uri.parse(upload['url'] as String),
    )..bodyBytes = bytes;
    for (final h in (upload['headers'] as List? ?? const [])) {
      if (h is Map) put.headers['${h['name']}'] = '${h['value']}';
    }
    final stored = await http.Response.fromStream(
      await _http.send(put).timeout(const Duration(minutes: 2)),
    );
    if (stored.statusCode >= 300) {
      throw CfMeetException(stored.statusCode, 'UPLOAD_FAILED');
    }
    for (var attempt = 0; attempt < 10; attempt++) {
      final freshToken = currentToken == null
          ? clientToken
          : await currentToken();
      final done = await _json(
        'POST',
        '/v1/conversations/$conversationId/attachments/$attachmentId/finalize',
        auth: 'CF-Client-Token $freshToken',
        body: const {},
      );
      final state = done['state'];
      if (state == 'READY') return attachmentId;
      if (state == 'QUARANTINED' || state == 'REJECTED') {
        throw CfMeetException(422, 'ATTACHMENT_REFUSED');
      }
      // VERIFYING while the scanner works.
      await Future<void>.delayed(Duration(milliseconds: 600 * (attempt + 1)));
    }
    throw CfMeetException(504, 'ATTACHMENT_NOT_READY');
  }

  Future<ChatAttachment> attachment(
    String clientToken,
    String conversationId,
    String attachmentId,
  ) async {
    final json = await _json(
      'GET',
      '/v1/conversations/$conversationId/attachments/$attachmentId',
      auth: 'CF-Client-Token $clientToken',
    );
    return ChatAttachment.fromJson(json);
  }

  /// Downloads an attachment's bytes through a fresh, membership-checked
  /// grant.
  Future<Uint8List> download(
    String clientToken,
    String conversationId,
    String attachmentId,
  ) async {
    final grant = await _json(
      'POST',
      '/v1/conversations/$conversationId/attachments/$attachmentId/download-grants',
      auth: 'CF-Client-Token $clientToken',
      body: const {},
    );
    final response = await _http
        .get(Uri.parse(grant['url'] as String))
        .timeout(const Duration(minutes: 2));
    if (response.statusCode >= 300) {
      throw CfMeetException(response.statusCode, 'DOWNLOAD_FAILED');
    }
    return response.bodyBytes;
  }

  /// The other members of a conversation and when it started.
  Future<ConversationFacts> conversation(
    String clientToken,
    String conversationId,
  ) async {
    final json = await _json(
      'GET',
      '/v1/conversations/$conversationId',
      auth: 'CF-Client-Token $clientToken',
    );
    return ConversationFacts(
      createdAt:
          DateTime.tryParse('${json['createdAt']}')?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
      memberIds: {
        for (final m in (json['members'] as List? ?? const []))
          if (m is Map) '${m['principalId']}',
      },
    );
  }

  /// This principal's call log since [since], newest first: the
  /// authoritative answered / missed outcome of every call.
  Future<List<CallLogEntry>> callHistory(
    String signaling, {
    DateTime? since,
    int limit = 50,
  }) async {
    final json = await _json(
      'GET',
      '/v1/calling/history',
      auth: 'Bearer $signaling',
      query: {
        'limit': '$limit',
        'createdAfter': ?since?.toUtc().toIso8601String(),
      },
    );
    return [
      for (final e in (json['data'] as List? ?? const []))
        if (e is Map) CallLogEntry.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  // ---- realtime ----

  Future<RealtimeTicket> realtimeTicket(String clientToken) async {
    final json = await _json(
      'POST',
      '/v1/realtime/tickets',
      auth: 'CF-Client-Token $clientToken',
    );
    return RealtimeTicket.fromJson(json, origin);
  }

  // ---- calls (device side) ----

  Future<List<CallInvitation>> invitations(String signaling) async {
    final json = await _json(
      'GET',
      '/v1/calling/invitations',
      auth: 'Bearer $signaling',
    );
    return [
      for (final i in (json['data'] as List? ?? const []))
        CallInvitation.fromJson(Map<String, dynamic>.from(i as Map)),
    ];
  }

  Future<String> acceptInvitation(String signaling, CallInvitation i) async {
    final json = await _json(
      'POST',
      '/v1/calling/invitations/${i.id}/accept',
      auth: 'Bearer $signaling',
      body: {'expectedVersion': i.callVersion},
    );
    return json['sessionId'] as String;
  }

  Future<void> declineInvitation(String signaling, CallInvitation i) async {
    await _json(
      'POST',
      '/v1/calling/invitations/${i.id}/decline',
      auth: 'Bearer $signaling',
      body: {'expectedVersion': i.callVersion},
    );
  }

  Future<MediaCredential> mediaCredential(
    String signaling,
    String sessionId,
  ) async {
    final json = await _json(
      'POST',
      '/v1/calling/sessions/$sessionId/media-credentials',
      auth: 'Bearer $signaling',
      body: const {},
    );
    return MediaCredential(json['url'] as String, json['token'] as String);
  }

  Uri signalingUri() => Uri.parse(
    '${origin.replaceFirst(RegExp('^http'), 'ws')}/v1/calling/signaling',
  );

  void close() => _http.close();

  static int _seq = 0;
  static String _key() =>
      'v-${DateTime.now().microsecondsSinceEpoch}-${_seq++}';
}

class CfMeetException implements Exception {
  CfMeetException(this.status, this.code);
  final int status;
  final String code;

  /// The chat ended or the branch is no longer in it.
  bool get gone => status == 404 || code == 'CONVERSATION_NOT_ACTIVE';

  @override
  String toString() => 'CF Meet $status $code';
}

class ChatDevice {
  ChatDevice({
    required this.principalId,
    required this.deviceId,
    required this.clientToken,
    required this.expiresAt,
  });
  factory ChatDevice.fromJson(Map<String, dynamic> j) => ChatDevice(
    principalId: j['principalId'] as String,
    deviceId: j['sessionDeviceId'] as String,
    clientToken: j['clientToken'] as String,
    expiresAt: DateTime.parse(j['clientTokenExpiresAt'] as String),
  );
  final String principalId, deviceId, clientToken;
  final DateTime expiresAt;
}

class CallingEndpoint {
  CallingEndpoint(this.endpointId, this.signaling, this.expiresAt);
  factory CallingEndpoint.fromJson(Map<String, dynamic> j) => CallingEndpoint(
    j['endpointId'] as String,
    j['signalingCredential'] as String,
    DateTime.tryParse('${j['signalingCredentialExpiresAt']}') ??
        DateTime.now().add(const Duration(minutes: 30)),
  );
  final String endpointId, signaling;
  final DateTime expiresAt;
}

class RealtimeTicket {
  RealtimeTicket(this.uri, this.protocols);
  factory RealtimeTicket.fromJson(Map<String, dynamic> j, String origin) =>
      RealtimeTicket(
        Uri.parse(
          origin.replaceFirst(RegExp('^http'), 'ws') + (j['path'] as String),
        ),
        [
          j['subprotocol'] as String,
          '${j['ticketSubprotocolPrefix']}${j['ticket']}',
        ],
      );
  final Uri uri;
  final List<String> protocols;
}

/// One message. Karryam chats are MANAGED, so the text arrives in
/// `managed.text`.
class ChatMessage {
  ChatMessage({
    required this.id,
    required this.clientMessageId,
    required this.sequence,
    required this.senderId,
    required this.text,
    required this.createdAt,
    this.replyToId,
    this.attachmentIds = const [],
    this.announcement = false,
    this.deleted = false,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> j) {
    final managed = j['managed'] is Map
        ? Map<String, dynamic>.from(j['managed'] as Map)
        : const <String, dynamic>{};
    return ChatMessage(
      id: j['messageId'] as String,
      clientMessageId: '${j['clientMessageId'] ?? ''}',
      sequence: (j['sequence'] as num).toInt(),
      senderId: '${j['senderPrincipalId'] ?? ''}',
      text: '${managed['text'] ?? ''}',
      createdAt:
          DateTime.tryParse('${j['createdAt']}')?.toLocal() ?? DateTime.now(),
      replyToId: j['replyToMessageId'] as String?,
      attachmentIds: [
        for (final a in (j['attachmentIds'] as List? ?? const [])) '$a',
      ],
      announcement: managed['presentation'] == 'ANNOUNCEMENT',
      deleted: j['lifecycle'] != null && j['lifecycle'] != 'ACTIVE',
    );
  }

  final String id, clientMessageId, senderId, text;
  final int sequence;
  final DateTime createdAt;
  final String? replyToId;
  final List<String> attachmentIds;
  final bool announcement, deleted;
}

class ChatAttachment {
  ChatAttachment({
    required this.id,
    required this.kind,
    required this.mediaType,
    required this.fileName,
    this.durationMs,
  });
  factory ChatAttachment.fromJson(Map<String, dynamic> j) {
    final media = j['media'] is Map ? j['media'] as Map : const {};
    return ChatAttachment(
      id: j['attachmentId'] as String,
      kind: '${j['kind']}',
      mediaType: '${j['mediaType'] ?? ''}',
      fileName: '${j['fileName'] ?? ''}',
      durationMs: (media['durationMs'] as num?)?.toInt(),
    );
  }
  final String id, kind, mediaType, fileName;
  final int? durationMs;
}

class CallInvitation {
  CallInvitation({
    required this.id,
    required this.callId,
    required this.callVersion,
    required this.status,
    required this.actionable,
    required this.expiresAt,
  });
  factory CallInvitation.fromJson(Map<String, dynamic> j) => CallInvitation(
    id: j['invitationId'] as String,
    callId: j['callId'] as String,
    callVersion: (j['callVersion'] as num?)?.toInt() ?? 0,
    status: '${j['status']}',
    actionable: j['actionable'] == true,
    expiresAt:
        DateTime.tryParse('${j['expiresAt']}') ??
        DateTime.now().add(const Duration(seconds: 45)),
  );
  final String id, callId, status;
  final int callVersion;
  final bool actionable;
  final DateTime expiresAt;
}

class ConversationFacts {
  ConversationFacts({required this.createdAt, required this.memberIds});
  final DateTime createdAt;
  final Set<String> memberIds;
}

/// One call as it appears in this principal's history.
class CallLogEntry {
  CallLogEntry({
    required this.callId,
    required this.at,
    required this.outbound,
    required this.outcome,
    required this.missed,
    required this.counterpartIds,
    this.durationMs,
  });

  factory CallLogEntry.fromJson(Map<String, dynamic> j) {
    final p = j['participation'] is Map
        ? Map<String, dynamic>.from(j['participation'] as Map)
        : const <String, dynamic>{};
    return CallLogEntry(
      callId: '${j['callId']}',
      at:
          DateTime.tryParse('${j['createdAt']}')?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
      outbound: p['direction'] == 'OUTBOUND',
      outcome: '${p['outcome'] ?? ''}',
      missed: p['missed'] == true,
      durationMs: (j['durationMs'] as num?)?.toInt(),
      counterpartIds: {
        for (final c in (j['counterparts'] as List? ?? const []))
          if (c is Map) '${c['principalId']}',
      },
    );
  }

  final String callId, outcome;
  final DateTime at;
  final bool outbound, missed;
  final int? durationMs;
  final Set<String> counterpartIds;

  /// Still ringing or live: not shown in the chat yet.
  bool get settled => outcome != 'RINGING' && outcome != 'IN_PROGRESS';

  bool get answered => outcome == 'ANSWERED';
}

class MediaCredential {
  MediaCredential(this.url, this.token);
  final String url, token;
}
