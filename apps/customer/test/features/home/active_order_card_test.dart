import 'dart:io';
import 'dart:ui' as ui;

import 'package:customer/features/home/ui/widgets/active_order_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _page({
  required Widget child,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
}) => MaterialApp(
  themeMode: mode,
  theme: ThemeData(useMaterial3: true),
  darkTheme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAF8),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: RepaintBoundary(
            key: const ValueKey('cards'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ActiveOrdersHeader(onViewAll: () {}),
                child,
              ],
            ),
          ),
        ),
      ),
    ),
  ),
);

Widget _cards() => Column(
  children: [
    ActiveOrderCard(
      image: const ActiveOrderPicture.asset('assets/home/parcel-box.webp'),
      status: 'In transit',
      title: 'Parcel to Lekki Phase 1',
      subtitle: 'On the way to the drop-off',
      progress: .78,
      onTap: () {},
    ),
    ActiveOrderCard(
      image: const ActiveOrderPicture.icon(Icons.restaurant),
      extraItems: 2,
      status: 'Preparing',
      title: 'The Lunch Room · 3 items',
      subtitle: 'Delivering to 12 Admiralty Way',
      progress: .5,
      onTap: () {},
    ),
  ],
);

Future<void> _save(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject(find.byKey(const ValueKey('cards')))
            as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await Directory('build/design-preview').create(recursive: true);
    await File(
      'build/design-preview/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
  });
}

void main() {
  testWidgets('cards show status, title, detail and the +N badge', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      _page(
        child: ActiveOrderCard(
          image: const ActiveOrderPicture.icon(Icons.restaurant),
          extraItems: 2,
          status: 'Preparing',
          title: 'The Lunch Room · 3 items',
          subtitle: 'Delivering to 12 Admiralty Way',
          progress: .5,
          onTap: () => taps++,
        ),
      ),
    );
    expect(find.text('Active Orders'), findsOneWidget);
    expect(find.text('Preparing'), findsOneWidget);
    expect(find.text('+2'), findsOneWidget);
    await tester.tap(find.text('The Lunch Room · 3 items'));
    expect(taps, 1);
  });

  testWidgets('no progress line when progress is unknown', (tester) async {
    await tester.pumpWidget(
      _page(
        child: ActiveOrderCard(
          image: const ActiveOrderPicture.icon(Icons.directions_car),
          status: 'Booked',
          title: 'Ride',
          subtitle: 'Booked for later',
          onTap: () {},
        ),
      ),
    );
    expect(find.bySemanticsLabel(RegExp('Progress')), findsNothing);
  });

  for (final (size, scale, mode, name) in [
    (const Size(390, 844), 1.0, ThemeMode.light, 'active-orders-light'),
    (const Size(390, 844), 1.0, ThemeMode.dark, 'active-orders-dark'),
    (const Size(320, 640), 1.8, ThemeMode.light, 'active-orders-small-large'),
  ]) {
    testWidgets('fits $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _page(child: _cards(), mode: mode, textScale: scale),
      );
      await tester.runAsync(
        () => precacheImage(
          const AssetImage('assets/home/parcel-box.webp'),
          tester.element(find.byType(ActiveOrderCard).first),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _save(tester, name);
    });
  }
}
