import 'package:flutter_test/flutter_test.dart';
import 'package:karryam_chat/karryam_chat.dart';
import 'package:taxi_provider/features/chat/taxi_chat_backend.dart';

void main() {
  test('a ride chat is with the customer, a fleet chat with the fleet', () {
    final ride = TaxiChatBackend.threadFromJson({
      'thread_id': 't1',
      'kind': 'CUSTOMER_DRIVER',
      'reference': 'b1:d1',
      'state': 'OPEN',
      'counterpart_user_id': 'u_ada',
      'support': [
        {'user_id': 'u_s', 'display_name': 'Karryam Support · Ngozi'},
      ],
    });
    final job = TaxiChatBackend.threadFromJson({
      'thread_id': 't2',
      'kind': 'FLEET_DRIVER',
      'reference': 'asn_1',
      'state': 'CLOSED',
    });
    expect(ride.counterpartName, 'Customer');
    expect(ride.counterpartUserId, 'u_ada');
    expect(ride.supportNames['u_s'], 'Karryam Support · Ngozi');
    expect(chatRoleLabel(ride.kind), 'Customer');
    expect(job.counterpartName, 'Fleet');
    expect(job.open, isFalse);
    expect(chatRoleLabel(job.kind), 'Fleet');
  });
}
