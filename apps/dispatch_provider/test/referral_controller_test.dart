import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:dispatch_provider/features/referrals/data/referral_api.dart';
import 'package:dispatch_provider/features/referrals/data/referral_models.dart';
import 'package:dispatch_provider/features/referrals/state/referral_controller.dart';

/// A dashboard payload shaped exactly like referral-service's
/// `GET /me/dashboard` response, which the hauling and taxi apps already read.
Map<String, dynamic> dashboardJson({
  String status = 'active',
  List<Map<String, dynamic>>? referrals,
}) => {
  'code': 'KARRY-R1D3',
  'share_link': 'https://karryam.com/r/KARRY-R1D3',
  'status': status,
  'qualified_customer_referrals': 2,
  'power_user': false,
  'earnings': {
    'earned_kobo': 250000,
    'pending_kobo': 50000,
    'held_kobo': 0,
    'taken_back_kobo': 0,
    'net_kobo': 250000,
  },
  'promotional': {'net_kobo': 0},
  'referrals':
      referrals ??
      [
        {
          'id': 'ref-1',
          'kind': 'driver',
          'joined_at': '2026-11-01T10:00:00Z',
          'stage': 'earning',
          'jobs_required': 5,
          'jobs_counted': 5,
          'earning_until': '2027-02-01T10:00:00Z',
          'earned_kobo': 200000,
          'pending_kobo': 0,
        },
        {
          'id': 'ref-2',
          'kind': 'customer',
          'joined_at': '2026-11-20T10:00:00Z',
          'stage': 'signed_up',
          'jobs_required': 1,
          'jobs_counted': 0,
          'earned_kobo': 0,
          'pending_kobo': 50000,
        },
      ],
  'milestones': [
    {'referrals': 5, 'amount_kobo': 0, 'badge': false},
    {
      'referrals': 10,
      'amount_kobo': 750000,
      'badge': true,
      'achieved_at': null,
    },
  ],
  'rules': {
    'customer_referral_bonus_kobo': 50000,
    'provider_commission_bps': 1000,
    'provider_activation_jobs': 5,
    'provider_window_days': 90,
  },
};

void main() {
  RiderReferralController buildController(
    MockClient client, {
    String? token = 'tok',
  }) => RiderReferralController(
    api: ReferralApi(
      ApiCoreConfig(baseUrl: 'http://referral.test/api/v1/referrals'),
      client: client,
    ),
    accessToken: () => token,
  );

  test('loads the dashboard from /me/dashboard with the rider token', () async {
    Uri? requested;
    String? authorization;
    final controller = buildController(
      MockClient((request) async {
        requested = request.url;
        authorization = request.headers['Authorization'];
        return http.Response(
          jsonEncode({'success': true, 'data': dashboardJson()}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );

    await controller.load();

    expect(
      requested.toString(),
      'http://referral.test/api/v1/referrals/me/dashboard',
    );
    expect(authorization, 'Bearer tok');
    expect(controller.error, isNull);
    final dashboard = controller.dashboard!;
    expect(dashboard.code, 'KARRY-R1D3');
    expect(dashboard.earnings.earnedKobo, 250000);
    expect(dashboard.commissionBps, 1000);
    expect(dashboard.windowDays, 90);
    expect(dashboard.referrals, hasLength(2));
    expect(dashboard.referrals.first.isDriver, isTrue);
    expect(dashboard.referrals.last.isDriver, isFalse);
  });

  test(
    'surfaces the server message on failure and keeps no dashboard',
    () async {
      final controller = buildController(
        MockClient(
          (_) async => http.Response(
            jsonEncode({
              'success': false,
              'error': {
                'code': 'forbidden',
                'message': 'Your referral account is blocked.',
              },
            }),
            403,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );

      await controller.load();

      expect(controller.dashboard, isNull);
      expect(controller.error, 'Your referral account is blocked.');
    },
  );

  test('does not call the service without a token', () async {
    var calls = 0;
    final controller = buildController(
      MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      }),
      token: null,
    );

    await controller.load();

    expect(calls, 0);
    expect(controller.dashboard, isNull);
  });

  test('frozen and blocked statuses are distinguished', () {
    final frozen = ReferralDashboard.fromJson(dashboardJson(status: 'frozen'));
    expect(frozen.frozen, isTrue);
    expect(frozen.blocked, isFalse);

    final blocked = ReferralDashboard.fromJson(
      dashboardJson(status: 'blocked'),
    );
    expect(blocked.blocked, isTrue);
    expect(blocked.frozen, isFalse);
  });

  test('an unrecognised stage is shown rather than guessed at', () {
    final entry = ReferralEntry.fromJson({
      'id': 'ref-x',
      'kind': 'driver',
      'joined_at': '2026-11-01T10:00:00Z',
      'stage': 'awaiting_review_v2',
      'jobs_required': 5,
      'jobs_counted': 1,
      'earned_kobo': 0,
      'pending_kobo': 0,
    });

    expect(entry.stageLabel, 'awaiting review v2');
  });

  test('a malformed payload does not throw', () async {
    final controller = buildController(
      MockClient(
        (_) async => http.Response(
          jsonEncode({'success': true, 'data': <String, dynamic>{}}),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );

    await controller.load();

    expect(controller.error, isNull);
    expect(controller.dashboard!.code, isEmpty);
    expect(controller.dashboard!.referrals, isEmpty);
    expect(controller.dashboard!.earnings.earnedKobo, 0);
  });
}
