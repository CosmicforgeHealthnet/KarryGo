import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:customer/features/journey/ui/journey_package_editor.dart';
import 'package:customer/shared/design/customer_journey.dart';

void main() {
  for (final settings in [
    (const Size(360, 640), 1.0),
    (const Size(430, 932), 1.5),
  ]) {
    testWidgets('Package review remains reachable at $settings', (
      tester,
    ) async {
      tester.view.physicalSize = settings.$1;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var continued = false;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(settings.$2)),
            child: child!,
          ),
          home: JourneyPackageEditor(
            initial: const PackageDraft(
              description: 'Books',
              size: 'small',
              name: 'Ada',
              phone: '+2348012345678',
            ),
            onChanged: (_) {},
            onBack: () {},
            onContinue: () => continued = true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Review delivery'));
      expect(continued, isTrue);
    });
  }
  testWidgets('Incomplete package cannot continue and feedback is accessible', (
    tester,
  ) async {
    var continued = false;
    await tester.pumpWidget(
      MaterialApp(
        home: JourneyPackageEditor(
          initial: const PackageDraft(),
          onChanged: (_) {},
          onBack: () {},
          onContinue: () => continued = true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review delivery'));
    expect(continued, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: JourneyNotice(
            'Choose a later pickup time.',
            title: 'Check the time',
            tone: JourneyTone.error,
          ),
        ),
      ),
    );
    expect(find.text('Check the time'), findsOneWidget);
    expect(find.text('Choose a later pickup time.'), findsOneWidget);
  });
  testWidgets('Cancellation confirmation scrolls at larger text sizes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.8)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showJourneyConfirm(
                  context,
                  title: 'Cancel this delivery?',
                  message:
                      'Your rider has already been assigned. Confirm to request cancellation.',
                  action: 'Cancel booking',
                  destructive: true,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Cancel booking'));
    await tester.tap(find.text('Cancel booking'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(tester.takeException(), isNull);
  });
}
