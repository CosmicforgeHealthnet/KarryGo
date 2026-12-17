import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:karryam_chat/src/chat_backend.dart';
import 'package:karryam_chat/src/cfmeet/cfmeet_api.dart';
import 'package:karryam_chat/src/cfmeet/cfmeet_realtime.dart';
import 'package:karryam_chat/src/state/chat_session.dart';
import 'package:karryam_chat/src/state/chat_inbox_controller.dart';

class Storage implements ChatStorage {
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
}

class Backend implements ChatBackend {
  @override
  String get accountKey => 'fixture';
  @override
  Future<ChatGrant> issue() async => throw UnimplementedError();
  @override
  Future<List<ChatThread>> threads() async => [
    ChatThread(
      threadId: 'thread',
      reference: 'order',
      kind: 'CUSTOMER_VENDOR',
      title: 'Order',
      state: 'OPEN',
      conversationId: 'conversation',
      canMessage: true,
      canCall: false,
      counterpartName: 'Test sender',
      counterpartRole: 'customer',
      counterpartUserId: 'sender',
    ),
  ];
  @override
  Future<void> endCall(String id) async {}
  @override
  Future<PlacedCall> placeCall(
    String id, {
    required String endpointId,
    required String requestKey,
  }) async => throw UnimplementedError();
}

class Realtime extends CfMeetRealtime {
  Realtime(CfMeetApi api) : super(api, () async => 'token');
  final events = StreamController<RealtimeFrame>.broadcast(sync: true);
  final reconnects = StreamController<void>.broadcast();
  final acks = <int>[];
  @override
  Stream<RealtimeFrame> get frames => events.stream;
  @override
  Stream<void> get reconnected => reconnects.stream;
  @override
  void subscribe(String id) {}
  @override
  void ack(String id, int sequence) {
    acks.add(sequence);
  }
}

class Session extends ChatSession {
  Session(CfMeetApi api)
    : super(backend: Backend(), storage: Storage(), api: api) {
    channel = Realtime(api);
  }
  late final Realtime channel;
  @override
  CfMeetRealtime get realtime => channel;
  @override
  Future<String> clientToken() async => 'token';
  @override
  Future<void> start() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'inbox acknowledges delivery without opening chat or marking it read',
    () async {
      var readWrites = 0;
      final api = CfMeetApi(
        client: MockClient((r) async {
          if (r.method == 'PUT') readWrites++;
          if (r.url.path.endsWith('/unread'))
            return http.Response('{"unreadCount":1}', 200);
          return http.Response(
            jsonEncode({
              'messages': [
                {
                  'messageId': 'message',
                  'sequence': 7,
                  'senderPrincipalId': 'sender',
                  'managed': {'text': 'Hello'},
                  'createdAt': '2026-12-08T00:00:00Z',
                },
              ],
            }),
            200,
          );
        }),
      );
      final session = Session(api);
      final inbox = ChatInboxController(session: session);
      await inbox.start();
      session.channel.events.add(
        RealtimeFrame('event', 'conversation', {
          'event': {'type': 'message.created', 'eventSequence': 42},
        }),
      );
      await Future<void>.delayed(Duration.zero);
      expect(session.channel.acks, [42]);
      expect(readWrites, 0);
      expect(inbox.unread['conversation'], 1);
      session.channel.events.add(
        RealtimeFrame('subscribed', 'conversation', {'afterEventSequence': 45}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(session.channel.acks, [42, 45]);
      expect(readWrites, 0);
      inbox.dispose();
      await session.channel.events.close();
      await session.channel.reconnects.close();
      api.close();
    },
  );
}
