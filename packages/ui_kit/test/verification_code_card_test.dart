import 'package:cosmicforge_logistics_ui_kit/src/verification_code_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatCountdown', () {
    // Unpadded seconds made the label jitter: "14m 5s" is narrower than
    // "14m 10s", so the text shifted every second as it counted down.
    test('zero-pads seconds so the label does not change width', () {
      expect(formatCountdown(const Duration(minutes: 14, seconds: 5)),
          '14m 05s');
      expect(formatCountdown(const Duration(minutes: 14, seconds: 10)),
          '14m 10s');
    });

    test('drops the minutes segment under a minute', () {
      expect(formatCountdown(const Duration(seconds: 42)), '42s');
    });

    test('never renders a negative remainder', () {
      expect(formatCountdown(const Duration(seconds: -30)), '0s');
    });
  });

  testWidgets('shows the code as readable digits, not an entry field',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: CosmicforgeLogisticsVerificationCodeCard(
          title: 'Show this code to your driver',
          code: '021631',
        ),
      ),
    ));

    // Each digit is its own tile, so the code reads out cleanly.
    for (final digit in ['0', '2', '1', '6', '3', '1']) {
      expect(find.text(digit), findsWidgets);
    }
    // The QR is one tap away, not the headline.
    expect(find.text('Show QR'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
  });

  testWidgets('shows a spinner instead of an empty code', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: CosmicforgeLogisticsVerificationCodeCard(
          title: 'Show this code to your driver',
          isLoading: true,
        ),
      ),
    ));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Show QR'), findsNothing);
  });

  testWidgets('says so when the code has already expired', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CosmicforgeLogisticsVerificationCodeCard(
          title: 'Show this code to your driver',
          code: '021631',
          expiresAt: DateTime.now().subtract(const Duration(seconds: 5)),
        ),
      ),
    ));
    expect(find.text('This code has expired'), findsOneWidget);
  });

  // The card drives its own once-a-second tick so the countdown cannot sit
  // frozen (the old build-time-only label did). A live Timer has to be given
  // back when the card goes away: flutter_test fails the test if one is
  // still pending after the tree is torn down, so this covers the leak.
  testWidgets('cancels its ticker when disposed', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CosmicforgeLogisticsVerificationCodeCard(
          title: 'Show this code to your driver',
          code: '021631',
          expiresAt: DateTime.now().add(const Duration(minutes: 5)),
        ),
      ),
    ));
    expect(find.textContaining('Expires in '), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('starts no ticker for a code with no deadline', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: CosmicforgeLogisticsVerificationCodeCard(
          title: 'Show this code to your driver',
          code: '021631',
        ),
      ),
    ));
    expect(find.textContaining('Expires in '), findsNothing);
    await tester.pump(const Duration(seconds: 2));
  });

  // Six tiles at their natural width exceed the card's inner width on a
  // 360dp phone, which is the common case -- the row has to scale down
  // rather than overflow. Pumped inside a tight box so an overflow would
  // throw rather than be absorbed by a roomy test surface.
  testWidgets('fits a six-digit code on a narrow phone', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: EdgeInsets.symmetric(horizontal: 20),
          child: CosmicforgeLogisticsVerificationCodeCard(
            title: 'Show this code to your driver',
            subtitle: 'They will scan or enter it to confirm they picked up '
                'the right passenger.',
            code: '021631',
          ),
        ),
      ),
    ));

    expect(tester.takeException(), isNull);
    expect(find.text('Show QR'), findsOneWidget);
  });

  testWidgets('asks for a new code by itself once the code expires',
      (tester) async {
    var renewals = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CosmicforgeLogisticsVerificationCodeCard(
          title: 'Your delivery code',
          code: '021631',
          expiresAt: DateTime.now().subtract(const Duration(seconds: 5)),
          onResend: () => renewals++,
        ),
      ),
    ));
    await tester.pump();
    expect(renewals, 1);
    expect(find.text('Getting a new code…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(renewals, 1, reason: 'one request per expired code');
  });

  testWidgets('opens a large QR to scan', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: CosmicforgeLogisticsVerificationCodeCard(
          title: 'Your delivery code',
          code: '021631',
        ),
      ),
    ));
    await tester.tap(find.text('Show QR'));
    await tester.pumpAndSettle();
    expect(find.text('Let them scan this'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Let them scan this'), findsNothing);
  });
}
