import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taxi_provider/core/motion/karryam_motion.dart';
import 'package:taxi_provider/core/theme/karryam_theme.dart';
import 'package:taxi_provider/features/earnings/models/earnings_insights.dart';
import 'package:taxi_provider/features/home/ui/widgets/home_today_widgets.dart';

const _insights = EarningsInsights(
  tripsCompleted: 7,
  grossEarningsKobo: 1240000,
  cancelledByCustomer: 0,
  cancelledByProvider: 0,
  onlineTimeSeconds: 4 * 3600 + 12 * 60,
  activeTripTimeSeconds: 0,
  earningsPerOnlineHourKobo: 287000,
);

Widget _host(Widget child, {double textScale = 1}) => MaterialApp(
  theme: karryamTheme(Brightness.dark),
  home: MediaQuery(
    data: MediaQueryData(
      size: const Size(360, 800),
      textScaler: TextScaler.linear(textScale),
    ),
    child: Scaffold(
      body: Padding(padding: const EdgeInsets.all(36), child: child),
    ),
  ),
);

void main() {
  setUp(() => KarryamMotion.ambientEnabled = false);
  tearDown(() => KarryamMotion.ambientEnabled = true);

  test('formatters', () {
    expect(formatNairaCompact(1240000), '₦12.4k');
    expect(formatNairaCompact(2000000), '₦20k');
    expect(formatNairaCompact(85000), '₦850');
    expect(formatOnlineTime(4 * 3600 + 12 * 60), '4h 12m');
    expect(formatOnlineTime(35 * 60), '35m');
    expect(formatOnlineTime(2 * 3600), '2h');
    expect(homeGreeting(DateTime(2026, 1, 1, 8)), 'Good morning');
    expect(homeGreeting(DateTime(2026, 1, 1, 14)), 'Good afternoon');
    expect(homeGreeting(DateTime(2026, 1, 1, 20)), 'Good evening');
  });

  testWidgets('today stats show the real report and fit at large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      _host(
        Column(
          children: [
            HomeGreeting(
              firstName: 'Emeka',
              rating: 4.86,
              now: DateTime(2026, 1, 1, 20),
            ),
            const HomeTodayStats(insights: _insights, loading: false),
          ],
        ),
        textScale: 1.3,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Good evening, Emeka'), findsOneWidget);
    expect(find.text('4.9'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
    expect(find.text('4h 12m'), findsOneWidget);
    expect(find.text('₦2.9k'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no rating hides the chip', (tester) async {
    await tester.pumpWidget(
      _host(const HomeGreeting(firstName: 'Ada', rating: 0)),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.star_rounded), findsNothing);
    expect(find.textContaining('Ada'), findsOneWidget);
  });
}
