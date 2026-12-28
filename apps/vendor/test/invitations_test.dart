import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/features/auth/models/vendor_session.dart';

void main() {
  test('an invitation answer carries the businesses and no session', () {
    final value = VendorVerification.fromJson({
      'requires_invite_decision': true,
      'pending_invites': [
        {
          'staff_id': 'vs_1',
          'vendor_id': 'biz_1',
          'vendor_name': 'Ada’s Kitchen',
          'role_name': 'Vendor Rider',
        },
      ],
    });
    expect(value.requiresInviteDecision, isTrue);
    expect(value.requiresVendorChoice, isFalse);
    expect(value.session, isNull);
    expect(value.pendingInvites.single['vendor_name'], 'Ada’s Kitchen');
  });

  test('a normal sign-in has no invitations', () {
    final value = VendorVerification.fromJson({
      'requires_vendor_choice': true,
      'available_vendor_ids': ['biz_1', 'biz_2'],
    });
    expect(value.requiresInviteDecision, isFalse);
    expect(value.pendingInvites, isEmpty);
  });
}
