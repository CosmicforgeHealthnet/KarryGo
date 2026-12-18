import 'package:customer/features/dispatch/models/dispatch_models.dart';
import 'package:customer/features/dispatch/ui/widgets/parcel_send_by_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _options = ParcelOptions(
  options: [
    ParcelOption(
      mode: 'bike',
      label: 'Bike',
      fits: false,
      available: false,
      fareKobo: 217450,
      reason: 'Over 20 kg is too heavy for a bike.',
    ),
    ParcelOption(
      mode: 'car',
      vehicleClass: 'economy',
      label: 'Economy',
      fits: true,
      available: true,
      fareKobo: 137700,
      durationMin: 14,
    ),
    ParcelOption(
      mode: 'car',
      vehicleClass: 'comfort',
      label: 'Comfort',
      fits: true,
      available: true,
      fareKobo: 182600,
      durationMin: 14,
    ),
  ],
  recommended: 1,
);

Future<ParcelOption?> _open(
  WidgetTester tester,
  Future<ParcelOptions> Function() load, {
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  ParcelOption? result;
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
        ),
        child: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async =>
                    result = await showParcelSendBySheet(context, load),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  testWidgets('best fit is preselected and a car can be chosen', (
    tester,
  ) async {
    await _open(tester, () async => _options);
    expect(find.text('Over 20 kg is too heavy for a bike.'), findsOneWidget);
    expect(find.textContaining('Best fit'), findsOneWidget);
    await tester.tap(find.text('Continue with Economy'));
    await tester.pumpAndSettle();
    expect(find.text('How should we send it?'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits a small phone with very large text', (tester) async {
    await _open(
      tester,
      () async => _options,
      size: const Size(320, 640),
      textScale: 1.8,
    );
    expect(tester.takeException(), isNull);
    expect(find.text('How should we send it?'), findsOneWidget);
  });

  testWidgets('says so when nothing is free, and can check again', (
    tester,
  ) async {
    var calls = 0;
    await _open(tester, () async {
      calls++;
      return const ParcelOptions(
        options: [
          ParcelOption(
            mode: 'bike',
            label: 'Bike',
            fits: true,
            available: false,
            fareKobo: 100000,
          ),
        ],
        recommended: -1,
      );
    });
    expect(find.textContaining('No riders or drivers are free'), findsOneWidget);
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });

  testWidgets('a failed load shows the error and retries', (tester) async {
    var calls = 0;
    await _open(tester, () async {
      calls++;
      if (calls == 1) throw Exception('offline');
      return _options;
    });
    expect(find.textContaining('could not load prices'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Economy'), findsOneWidget);
  });
}
