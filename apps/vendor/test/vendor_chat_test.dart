import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/features/chat/vendor_chat_backend.dart';

void main() {
  test('a closed chat is read-only and keeps its order reference', () {
    final t = VendorChatBackend.threadFromJson({
      'thread_id': 't1',
      'kind': 'CUSTOMER_VENDOR',
      'reference': 'vo_1',
      'title': 'Order #AB12CD',
      'state': 'CLOSED',
      'close_reason': 'COMPLETED',
      'closed_at': '2026-11-30T10:00:00Z',
      'conversation_id': 'conv',
      'can_message': false,
      'can_call': false,
      'counterpart_name': 'Ada',
      'counterpart_role': 'customer',
    });
    expect(t.open, isFalse);
    expect(t.canMessage, isFalse);
    expect(t.reference, 'vo_1');
    expect(t.counterpartName, 'Ada');
  });

  test('rider chats are told apart from customer chats', () {
    final t = VendorChatBackend.threadFromJson({
      'thread_id': 't2',
      'kind': 'VENDOR_RIDER',
      'reference': 'vo_1',
      'state': 'OPEN',
      'conversation_id': 'c',
      'counterpart_name': 'Tunde',
      'counterpart_role': 'rider',
    });
    expect(t.kind, 'VENDOR_RIDER');
    expect(t.counterpartRole, 'rider');
  });

  test('older servers without kind or counterpart still work', () {
    final t = VendorChatBackend.threadFromJson({
      'thread_id': 't',
      'state': 'OPEN',
      'conversation_id': 'c',
      'vendor_order_id': 'vo_9',
      'customer_name': 'Bola',
    });
    expect(t.reference, 'vo_9');
    expect(t.counterpartName, 'Bola');
    expect(t.kind, 'CUSTOMER_VENDOR');
  });

  test('a rider sees whether a chat is with the customer or the branch', () {
    final customer = VendorRiderChatBackend.riderThreadFromJson({
      'thread_id': 't1',
      'kind': 'CUSTOMER_RIDER',
      'reference': 'vm_1',
      'state': 'OPEN',
    });
    final branch = VendorRiderChatBackend.riderThreadFromJson({
      'thread_id': 't2',
      'kind': 'VENDOR_RIDER',
      'reference': 'vm_1',
      'state': 'CLOSED',
      'counterpart_name': 'Mama Put - Lekki',
    });
    expect(customer.counterpartName, 'Customer');
    expect(customer.reference, 'vm_1');
    expect(branch.counterpartName, 'Mama Put - Lekki');
    expect(branch.open, isFalse);
  });
}
