import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taxi_provider/core/motion/karryam_motion.dart';
import 'package:taxi_provider/core/theme/karryam_theme.dart';
import 'package:taxi_provider/features/auth/data/provider_auth_api.dart';
import 'package:taxi_provider/features/auth/data/provider_session_store.dart';
import 'package:taxi_provider/features/auth/models/provider_auth_models.dart';
import 'package:taxi_provider/features/auth/state/provider_auth_controller.dart';
import 'package:taxi_provider/features/earnings/models/earnings_series.dart';
import 'package:taxi_provider/features/earnings/ui/earnings_chart.dart';
import 'package:taxi_provider/features/earnings/ui/provider_earnings_screen.dart';
import 'package:taxi_provider/features/home/data/provider_api.dart';
import 'package:taxi_provider/features/home/models/provider_booking.dart';

final _now = DateTime(2026, 12, 16, 15, 30);

ProviderBooking _trip(DateTime at, int? fare, {String status = 'completed'}) =>
    ProviderBooking(
      id: 'trip',
      status: BookingStatus.fromString(status),
      pickupVerification: PickupVerification.verified,
      deliveryVerification: DeliveryVerification.notRequired,
      isParcel: false,
      vehicleClass: 'economy',
      stops: const [],
      fareFinalKobo: fare,
      fareEstimateKobo: 999999,
      createdAt: at,
    );

class _SignedIn extends ProviderAuthController {
  _SignedIn(ProviderAuthApi api)
    : super(api: api, sessionStore: MemoryProviderSessionStore());
  @override
  ProviderAuthState get state => const ProviderAuthState(
    status: ProviderAuthStatus.authenticated,
    session: ProviderSession(
      accessToken: 'test',
      refreshToken: 'test',
      provider: TaxiProvider(
        id: 'driver',
        phone: '',
        firstName: 'Ada',
        lastName: '',
        accountStatus: 'active',
        onboardingStatus: 'complete',
        acceptsParcels: false,
      ),
    ),
  );
}

void main() {
  setUp(() => KarryamMotion.ambientEnabled = false);
  tearDown(() => KarryamMotion.ambientEnabled = true);

  group('series', () {
    test('puts each completed trip on its own day, at its final fare', () {
      final series = EarningsSeries.from(
        [
          _trip(DateTime(2026, 12, 16, 9), 150000),
          _trip(DateTime(2026, 12, 16, 0, 0), 50000),
          _trip(DateTime(2026, 12, 15, 23, 59), 70000),
          _trip(DateTime(2026, 12, 15, 12), 90000, status: 'cancelled'),
          _trip(DateTime(2026, 12, 14, 12), null), // no final fare: earns 0
          _trip(DateTime(2026, 12, 10), 40000), // first instant of the window
          _trip(DateTime(2026, 12, 9, 23, 59), 999), // just outside it
        ],
        days: 7,
        now: _now,
      );
      expect(series.buckets, hasLength(7));
      expect(series.buckets.map((b) => b.earnedKobo), [
        40000, 0, 0, 0, 0, 70000, 200000, //
      ]);
      expect(series.buckets.last.trips, 2);
      expect(series.buckets[4].trips, 1);
      expect(series.totalKobo, 310000);
      expect(series.best, 6);
      expect(series.complete, isTrue);
    });

    test('splits today by hour and spans a month end', () {
      final today = EarningsSeries.from(
        [_trip(DateTime(2026, 12, 16, 14, 59), 100)],
        days: 1,
        now: _now,
      );
      expect(today.buckets, hasLength(24));
      expect(today.best, 14);
      final month = EarningsSeries.from(const [], days: 30, now: _now);
      expect(month.buckets.first.start, DateTime(2026, 11, 17));
      expect(month.buckets.last.start, DateTime(2026, 12, 16));
      expect(month.best, isNull);
    });

    test('says so when the history limit cuts the period short', () {
      final busy = [
        for (var i = 0; i < EarningsSeries.historyLimit; i++)
          _trip(_now.subtract(Duration(hours: i)), 100),
      ];
      expect(EarningsSeries.from(busy, days: 30, now: _now).complete, isFalse);
      expect(EarningsSeries.from(busy, days: 1, now: _now).complete, isTrue);
    });
  });

  test('axis steps are round and always cover the tallest bar', () {
    expect(earningsAxisTicks(1240000), [0, 500000, 1000000, 1500000]);
    for (final max in [0, 1, 29999, 30000, 123456, 999900, 7654321, 90000000]) {
      final ticks = earningsAxisTicks(max);
      expect(ticks.last, greaterThanOrEqualTo(max));
      expect(ticks.length, inInclusiveRange(3, 5), reason: '$max: $ticks');
    }
  });

  Widget host(Widget child, {double scale = 1}) => MaterialApp(
    theme: karryamTheme(Brightness.dark),
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(360, 800),
        textScaler: TextScaler.linear(scale),
      ),
      child: Scaffold(body: child),
    ),
  );

  testWidgets('tapping a bar reads it out; tapping again lets go', (
    tester,
  ) async {
    final series = EarningsSeries.from(
      [
        _trip(DateTime(2026, 12, 16, 9), 150000),
        _trip(DateTime(2026, 12, 10, 9), 40000),
      ],
      days: 7,
      now: _now,
    );
    await tester.pumpWidget(
      host(Center(child: EarningsChart(series: series)), scale: 1.5),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Best day: Wed 16 Dec · ₦1,500.00 · 1 trip'),
      findsOneWidget,
    );
    final plot = tester.getRect(
      find.descendant(
        of: find.byType(EarningsChart),
        matching: find.byWidgetPredicate(
          (w) => w is CustomPaint && w.size.height > 100,
        ),
      ),
    );
    final first = Offset(plot.left + 56, plot.center.dy);
    await tester.tapAt(first);
    await tester.pump();
    expect(find.text('Thu 10 Dec · ₦400.00 · 1 trip'), findsOneWidget);
    await tester.tapAt(first);
    await tester.pump();
    expect(find.textContaining('Best day'), findsOneWidget);
    // Sliding to the far end lands on today, never past it.
    await tester.dragFrom(first, Offset(plot.width, 0));
    await tester.pump();
    expect(find.text('Wed 16 Dec · ₦1,500.00 · 1 trip'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  Future<List<Uri>> openScreen(
    WidgetTester tester, {
    required int status,
    required Future<List<ProviderBooking>> Function() trips,
  }) async {
    final asked = <Uri>[];
    final client = MockClient((request) async {
      asked.add(request.url);
      return http.Response(
        jsonEncode(
          status == 200
              ? {
                  'success': true,
                  'data': {'trips_completed': 1, 'gross_earnings_kobo': 150000},
                }
              : {
                  'success': false,
                  'error': {'code': 'unavailable', 'message': 'Try later.'},
                },
        ),
        status,
      );
    });
    const config = ApiCoreConfig(baseUrl: 'http://localhost/api/v1/taxi');
    await tester.pumpWidget(
      host(
        ProviderEarningsScreen(
          api: ProviderApi(config: config, client: client),
          authController: _SignedIn(
            ProviderAuthApi(config: config, client: client),
          ),
          loadTrips: trips,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return asked;
  }

  testWidgets('the screen asks for whole days and shows the chart', (
    tester,
  ) async {
    final asked = await openScreen(
      tester,
      status: 200,
      trips: () async => [_trip(DateTime.now(), 150000)],
    );
    expect(find.text('Earnings by day'), findsOneWidget);
    final from = DateTime.parse(
      asked.single.queryParameters['from']!,
    ).toLocal();
    expect((from.hour, from.minute, from.second), (0, 0, 0));
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(find.text('Earnings by hour'), findsOneWidget);
  });

  testWidgets('without trip history the report still shows', (tester) async {
    await openScreen(
      tester,
      status: 200,
      trips: () async => throw Exception('offline'),
    );
    expect(find.text('Gross earnings'), findsOneWidget);
    expect(find.byType(EarningsChart), findsNothing);
  });

  testWidgets('a failed report shows its own message', (tester) async {
    await openScreen(tester, status: 503, trips: () async => const []);
    expect(find.text('Try later.'), findsOneWidget);
  });
}
