import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dispatch_provider/features/home/ui/widgets/trip_peek_bar.dart';

void main() {
  testWidgets(
    'pickup and delivery show the stop and a clear action on narrow screens',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final stage in [1, 2, 3]) {
        var tapped = false;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: TripPeekBar(
                  stage: stage,
                  title: stage == 3 ? 'Deliver to customer' : 'Head to pickup',
                  statusText:
                      '12 Market Road, a long address that must stay readable',
                  onExpand: () => tapped = true,
                ),
              ),
            ),
          ),
        );
        final label = stage == 3
            ? 'Open delivery'
            : stage == 2
            ? 'Verify pickup'
            : 'Open pickup';
        await tester.tap(find.text(label));
        expect(tapped, isTrue);
        expect(tester.takeException(), isNull);
      }
    },
  );
}
