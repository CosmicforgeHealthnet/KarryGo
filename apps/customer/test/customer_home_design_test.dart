import 'dart:io';
import 'dart:ui' as ui;
import 'package:customer/core/cosmicforge_logistics_app_theme.dart';
import 'package:customer/features/home/ui/widgets/customer_home_content.dart';
import 'package:customer/features/home/ui/widgets/customer_home_bottom_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final spec in [
    (const Size(360, 640), 1.0, false),
    (const Size(430, 932), 1.0, false),
    (const Size(320, 640), 1.3, false),
    (const Size(360, 640), 1.8, false),
    (const Size(430, 932), 1.0, true),
  ]) {
    testWidgets('Home services remain usable at $spec', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = spec.$1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        await (FontLoader('Inter')
              ..addFont(rootBundle.load('assets/fonts/inter-regular.ttf'))
              ..addFont(rootBundle.load('assets/fonts/inter-bold.ttf')))
            .load();
        await (FontLoader(
          'MaterialIcons',
        )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      });
      int? selected;
      Offset? fixedHeaderPosition;
      final boundary = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: spec.$3
              ? buildCustomerDarkTheme()
              : buildCosmicforgeLogisticsAppTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(spec.$2)),
            child: child!,
          ),
          home: RepaintBoundary(
            key: boundary,
            child: Scaffold(
              body: CustomerHomeContent(
                firstName: 'Ada',
                onServiceTap: (value) => selected = value,
              ),
              bottomNavigationBar: CustomerHomeBottomNav(
                selectedIndex: 0,
                onTap: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        final context = tester.element(find.byType(CustomerHomeContent));
        await Future.wait([
          for (final asset in [
            'assets/home/hero-jollof-chicken.webp',
            'assets/home/hero-groceries.webp',
            'assets/home/hero-parcel.webp',
          ])
            precacheImage(AssetImage(asset), context),
        ]);
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // The filter icon sits inside the search pill, never past its edge.
      final field = tester.getRect(
        find.byKey(const ValueKey('home-search-field')),
      );
      final filter = tester.getRect(
        find.byKey(const ValueKey('home-search-filter')),
      );
      expect(field.contains(filter.center), isTrue);
      if (spec.$1.width == 430) {
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File(
            'build/design-preview/customer-home-${spec.$3 ? 'dark' : 'light'}-top.png',
          );
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      fixedHeaderPosition = tester.getTopLeft(
        find.byKey(const ValueKey('home-fixed-header')),
      );
      await tester.scrollUntilVisible(
        find.text('Ride'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Ride'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ride'));
      await tester.pumpAndSettle();
      expect(selected, 0);
      if (spec.$1.width == 430) {
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File(
            'build/design-preview/customer-home-${spec.$3 ? 'dark' : 'light'}.png',
          );
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      for (final item in [
        ('Parcel', 1),
        ('Food', 3),
        ('Groceries', 4),
        ('Truck', 2),
      ]) {
        await tester.scrollUntilVisible(
          find.text(item.$1),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await Scrollable.ensureVisible(
          tester.element(find.text(item.$1)),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(item.$1));
        expect(selected, item.$2);
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('home-fixed-header'))),
          fixedHeaderPosition,
        );
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('Campaigns rotate, swipe and open their own services', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    int? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomerHomeContent(
            firstName: 'Ada',
            onServiceTap: (value) => selected = value,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Order Food'));
    expect(selected, 3);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Shop Now'));
    expect(selected, 4);
    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Send a Parcel').first);
    expect(selected, 1);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.textContaining('Order Food').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
