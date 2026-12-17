import 'package:flutter_test/flutter_test.dart';
import 'package:karryam_chat/karryam_chat.dart';
import 'package:truck_provider/features/chat/truck_chat_backend.dart';

void main() {
  test('a haul chat is with the customer, a fleet chat with the fleet', () {
    final haul = TruckChatBackend.threadFromJson({
      'thread_id': 't1',
      'kind': 'CUSTOMER_DRIVER',
      'reference': 'b1:d1',
      'state': 'OPEN',
      'counterpart_user_id': 'u_ada',
    });
    final job = TruckChatBackend.threadFromJson({
      'thread_id': 't2',
      'kind': 'FLEET_DRIVER',
      'reference': 'asn_1',
      'state': 'OPEN',
    });
    expect(haul.counterpartName, 'Customer');
    expect(haul.title, 'Haul');
    expect(chatRoleLabel(haul.kind), 'Customer');
    expect(job.counterpartName, 'Fleet');
    expect(chatRoleLabel(job.kind), 'Fleet');
  });
}
