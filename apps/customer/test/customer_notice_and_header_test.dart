import 'package:customer/features/home/ui/widgets/customer_home_bottom_nav.dart';
import 'package:customer/features/home/ui/widgets/customer_home_content.dart';
import 'package:customer/features/profile/ui/customer_profile_tab.dart';
import 'package:customer/shared/design/customer_icons.dart';
import 'package:customer/shared/design/customer_journey.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CustomerSymbol _noticeSymbol(WidgetTester tester) => tester
    .widget<CustomerIcon>(
      find.descendant(
        of: find.byType(JourneyNotice),
        matching: find.byType(CustomerIcon),
      ),
    )
    .symbol;

Color _noticeFill(WidgetTester tester) {
  final container = tester.widget<Container>(
    find
        .descendant(
          of: find.byType(JourneyNotice),
          matching: find.byType(Container),
        )
        .first,
  );
  return (container.decoration! as BoxDecoration).color!;
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('notice tones are visually distinct ($brightness)', (
      tester,
    ) async {
      final symbols = <CustomerSymbol>{};
      final fills = <Color>{};
      for (final tone in JourneyTone.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(body: JourneyNotice('Message', tone: tone)),
          ),
        );
        symbols.add(_noticeSymbol(tester));
        fills.add(_noticeFill(tester));
        expect(_noticeSymbol(tester), journeyToneSymbol(tone));
      }
      expect(symbols, hasLength(JourneyTone.values.length));
      expect(fills, hasLength(JourneyTone.values.length));
    });
  }

  test('alert badge label caps at 9+', () {
    expect(alertBadgeLabel(3), '3');
    expect(alertBadgeLabel(9), '9');
    expect(alertBadgeLabel(10), '9+');
  });

  Widget home({int alerts = 0, String? photo}) => MaterialApp(
    home: Scaffold(
      body: CustomerHomeContent(
        firstName: 'Ada',
        onServiceTap: (_) {},
        alertCount: alerts,
        profilePhotoUrl: photo,
      ),
    ),
  );

  testWidgets('home bell shows a red dot for unread alerts and hides at zero', (
    tester,
  ) async {
    await tester.pumpWidget(home(alerts: 4));
    final badge = find.byKey(const ValueKey('home-alerts-badge'));
    expect(tester.widget<Badge>(badge).isLabelVisible, isTrue);
    expect(find.byTooltip('Notifications, 4 unread'), findsOneWidget);

    await tester.pumpWidget(home(alerts: 12));
    expect(find.byTooltip('Notifications, 9+ unread'), findsOneWidget);

    await tester.pumpWidget(home());
    expect(tester.widget<Badge>(badge).isLabelVisible, isFalse);
    expect(find.byTooltip('Notifications'), findsOneWidget);
  });

  testWidgets('home profile button shows the customer photo', (tester) async {
    await tester.pumpWidget(home(photo: 'assets/onboarding/everyday.png'));
    final avatar = tester.widget<CustomerProfileAvatar>(
      find.byKey(const ValueKey('home-profile-avatar')),
    );
    expect(avatar.photoUrl, 'assets/onboarding/everyday.png');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('home-profile-avatar')),
        matching: find.byType(Image),
      ),
      findsOneWidget,
    );
  });
}
