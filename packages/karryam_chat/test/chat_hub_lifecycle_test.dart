import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:karryam_chat/src/chat_backend.dart';
import 'package:karryam_chat/src/state/chat_hub.dart';

class _Storage implements ChatStorage {
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
}

class _Backend implements ChatBackend {
  final grant = Completer<ChatGrant>();
  int issued = 0;
  @override
  String get accountKey => 'customer-test';
  @override
  Future<ChatGrant> issue() {
    issued++;
    return grant.future;
  }

  @override
  Future<List<ChatThread>> threads() async => [];
  @override
  Future<void> endCall(String callId) async {}
  @override
  Future<PlacedCall> placeCall(
    String threadId, {
    required String endpointId,
    required String requestKey,
  }) async => throw UnimplementedError();
}

void main() {
  testWidgets('disposing before queued connect prevents starting chat', (
    tester,
  ) async {
    final backend = _Backend();
    final hub = ChatHub(storage: _Storage());
    final pending = hub.connect(backend);
    hub.dispose();
    await pending;
    await hub.connect(backend);
    expect(backend.issued, 0);
    expect(hub.session, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'disposing during token request cancels inbox and prevents calls',
    (tester) async {
      final backend = _Backend();
      final hub = ChatHub(storage: _Storage());
      final pending = hub.connect(backend);
      await tester.pump();
      expect(backend.issued, 1);
      hub.dispose();
      backend.grant.complete(
        ChatGrant(
          token: 'test-token',
          userId: 'customer',
          expiresAt: DateTime.now().add(const Duration(minutes: 5)),
        ),
      );
      await tester.pump();
      await pending;
      await tester.pump(const Duration(seconds: 31));
      expect(hub.session, isNull);
      expect(hub.calls, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
