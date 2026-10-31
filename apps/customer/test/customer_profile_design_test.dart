import 'package:customer/features/profile/ui/profile_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('Profile empty states remain actionable at text scale $scale', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final places in [false, true]) {
        var tapped = false;
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(360, 640),
                textScaler: TextScaler.linear(scale),
                disableAnimations: true,
              ),
              child: Scaffold(
                body: ListView(
                  padding: const EdgeInsets.all(22),
                  children: [
                    ProfileEmptyState(
                      places: places,
                      title: 'Someone you can count on',
                      message:
                          'Save a trusted contact or favourite place for next time.',
                      action: 'Add now',
                      onAction: () => tapped = true,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('Add now'), 180);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add now'));
        expect(tapped, isTrue);
        expect(tester.takeException(), isNull);
      }
    });
  }
}
