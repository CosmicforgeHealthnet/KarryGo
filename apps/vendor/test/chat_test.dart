import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/features/chat/cfmeet/cfmeet_api.dart';
import 'package:vendor/features/chat/cfmeet/cfmeet_realtime.dart';
import 'package:vendor/features/chat/state/chat_inbox_controller.dart';
import 'package:vendor/features/chat/ui/chat_design.dart';

void main() {
  group('CF Meet messages', () {
    test('MANAGED text, reply, attachments and announcements are read', () {
      final m = ChatMessage.fromJson({
        'messageId': 'm1',
        'clientMessageId': 'c1',
        'sequence': 7,
        'senderPrincipalId': 'p1',
        'createdAt': '2026-11-30T09:00:00Z',
        'replyToMessageId': 'm0',
        'attachmentIds': ['a1'],
        'lifecycle': 'ACTIVE',
        'managed': {'presentation': 'STANDARD', 'text': 'Your order is ready'},
      });
      expect(m.text, 'Your order is ready');
      expect(m.sequence, 7);
      expect(m.replyToId, 'm0');
      expect(m.attachmentIds, ['a1']);
      expect(m.announcement, isFalse);
      expect(m.deleted, isFalse);

      final notice = ChatMessage.fromJson({
        'messageId': 'm2',
        'sequence': 8,
        'senderPrincipalId': 'sup',
        'createdAt': '2026-11-30T09:01:00Z',
        'managed': {
          'presentation': 'ANNOUNCEMENT',
          'text': 'Karryam Support has joined this chat.',
        },
      });
      expect(notice.announcement, isTrue);
    });

    test('a refused send is "gone" only when the chat ended', () {
      expect(CfMeetException(409, 'CONVERSATION_NOT_ACTIVE').gone, isTrue);
      expect(CfMeetException(404, 'NOT_FOUND').gone, isTrue);
      expect(CfMeetException(503, 'UNAVAILABLE').gone, isFalse);
      expect(CfMeetException(429, 'RATE_LIMITED').gone, isFalse);
    });

    test('voice note attachments carry their length', () {
      final a = ChatAttachment.fromJson({
        'attachmentId': 'a1',
        'kind': 'VOICE_NOTE',
        'mediaType': 'audio/mp4',
        'fileName': 'voice-note.m4a',
        'media': {'durationMs': 4200},
      });
      expect(a.durationMs, 4200);
      expect(a.kind, 'VOICE_NOTE');
    });
  });

  group('realtime frames', () {
    test('event frames name their conversation, type and sequence', () {
      final f = RealtimeFrame('event', 'conv', {
        'type': 'event',
        'event': {
          'type': 'message.created',
          'eventSequence': 12,
          'conversationId': 'conv',
        },
      });
      expect(f.eventType, 'message.created');
      expect(f.eventSequence, 12);
    });
  });

  group('threads', () {
    test('a closed thread is read-only and keeps its order reference', () {
      final t = ChatThread.fromJson({
        'thread_id': 't1',
        'vendor_order_id': 'vo_1',
        'title': 'Order #AB12CD',
        'state': 'CLOSED',
        'close_reason': 'COMPLETED',
        'closed_at': '2026-11-30T10:00:00Z',
        'conversation_id': 'conv',
        'can_message': false,
        'can_call': false,
        'customer_name': 'Ada',
      });
      expect(t.open, isFalse);
      expect(t.canMessage, isFalse);
      expect(t.vendorOrderId, 'vo_1');
      expect(t.customerName, 'Ada');
    });

    test('a customer with no name yet is "Customer"', () {
      final t = ChatThread.fromJson({
        'thread_id': 't',
        'state': 'OPEN',
        'conversation_id': 'c',
      });
      expect(t.customerName, 'Customer');
    });
  });

  group('labels', () {
    test('times read naturally', () {
      final now = DateTime.now();
      expect(
        chatListTime(DateTime(now.year, now.month, now.day, 9, 5)),
        '9:05 am',
      );
      expect(
        chatListTime(DateTime(now.year, now.month, now.day, 0, 0)),
        '12:00 am',
      );
      expect(
        chatListTime(DateTime(now.year, now.month, now.day, 13, 30)),
        '1:30 pm',
      );
      expect(chatListTime(now.subtract(const Duration(days: 1))), 'Yesterday');
      expect(chatDayLabel(now), 'Today');
      expect(durationLabel(65000), '1:05');
    });

    test('media previews hide the label the sender had to add', () {
      expect(previewText('Photo', 'IMAGE'), 'Photo');
      expect(
        previewText('Fresh from the oven', 'IMAGE'),
        'Photo · Fresh from the oven',
      );
      expect(previewText('Voice message', 'VOICE_NOTE'), 'Voice message');
      expect(previewText('Hi', null), 'Hi');
    });
  });

  group('call log', () {
    CallLogEntry entry(String direction, String outcome, {int? ms}) =>
        CallLogEntry.fromJson({
          'callId': 'c1',
          'createdAt': '2026-11-30T09:00:00Z',
          'durationMs': ms,
          'participation': {
            'direction': direction,
            'outcome': outcome,
            'missed': outcome == 'MISSED',
          },
          'counterparts': [
            {
              'principalId': 'cust',
              'direction': direction == 'OUTBOUND' ? 'INBOUND' : 'OUTBOUND',
            },
          ],
        });

    test('outcomes and counterparts are read', () {
      final answered = entry('OUTBOUND', 'ANSWERED', ms: 151000);
      expect(answered.answered, isTrue);
      expect(answered.outbound, isTrue);
      expect(answered.durationMs, 151000);
      expect(answered.counterpartIds, {'cust'});
      final missed = entry('INBOUND', 'MISSED');
      expect(missed.missed, isTrue);
      expect(missed.answered, isFalse);
    });

    test('ringing and live calls are not shown yet', () {
      expect(entry('INBOUND', 'RINGING').settled, isFalse);
      expect(entry('OUTBOUND', 'IN_PROGRESS').settled, isFalse);
      expect(entry('INBOUND', 'DECLINED').settled, isTrue);
    });
  });

  testWidgets('avatar initials', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ChatAvatar(name: 'Ada Lovelace')),
      ),
    );
    expect(find.text('AL'), findsOneWidget);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ChatAvatar(name: '')),
      ),
    );
    expect(find.text('?'), findsOneWidget);
  });
}
