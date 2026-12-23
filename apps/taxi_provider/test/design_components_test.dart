import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taxi_provider/core/theme/karryam_theme.dart';
import 'package:taxi_provider/core/widgets/karryam_icons.dart';
import 'package:taxi_provider/core/widgets/karryam_ui.dart';
import 'package:taxi_provider/core/widgets/nav_art.dart';

Widget _host(Widget child, Brightness brightness) => MaterialApp(
  theme: karryamTheme(brightness),
  home: Scaffold(
    body: Padding(padding: const EdgeInsets.all(20), child: child),
  ),
);

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('a full slide accepts in $brightness', (tester) async {
      var confirmed = 0;
      await tester.pumpWidget(
        _host(
          KarryamSlideToConfirm(
            label: 'Slide to accept',
            onConfirmed: () => confirmed++,
          ),
          brightness,
        ),
      );
      await tester.drag(find.byType(KarryamIcon).first, const Offset(600, 0));
      await tester.pump();
      expect(confirmed, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a short drag springs back without accepting', (tester) async {
    var confirmed = 0;
    await tester.pumpWidget(
      _host(
        KarryamSlideToConfirm(
          label: 'Slide to accept',
          onConfirmed: () => confirmed++,
        ),
        Brightness.dark,
      ),
    );
    await tester.drag(find.byType(KarryamIcon).first, const Offset(60, 0));
    await tester.pump();
    expect(confirmed, 0);
  });

  testWidgets('screen readers can accept with a tap', (tester) async {
    final handle = tester.ensureSemantics();
    var confirmed = 0;
    await tester.pumpWidget(
      _host(
        KarryamSlideToConfirm(
          label: 'Slide to accept',
          onConfirmed: () => confirmed++,
        ),
        Brightness.light,
      ),
    );
    tester.semantics.tap(find.semantics.byLabel('Slide to accept'));
    await tester.pump();
    expect(confirmed, 1);
    handle.dispose();
  });

  testWidgets('a busy slider ignores drags', (tester) async {
    var confirmed = 0;
    await tester.pumpWidget(
      _host(
        KarryamSlideToConfirm(
          label: 'Slide to accept',
          busy: true,
          onConfirmed: () => confirmed++,
        ),
        Brightness.light,
      ),
    );
    await tester.drag(find.byType(KarryamSlideToConfirm), const Offset(600, 0));
    await tester.pump();
    expect(confirmed, 0);
  });

  testWidgets('the nav bar reports the tapped tab by its label', (
    tester,
  ) async {
    int? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: karryamTheme(Brightness.dark),
        home: Scaffold(
          bottomNavigationBar: KarryamNavBar(
            selectedIndex: 0,
            onSelected: (i) => picked = i,
            items: const [
              KarryamNavItem(art: KarryamNavArt.home, label: 'Home'),
              KarryamNavItem(art: KarryamNavArt.home, label: 'Profile'),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Profile'));
    expect(picked, 1);
  });

  testWidgets('the nav bar survives rapid switching at large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var index = 0;
    const labels = ['Home', 'Trips', 'Earnings', 'Profile'];
    await tester.pumpWidget(
      MaterialApp(
        theme: karryamTheme(Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            bottomNavigationBar: KarryamNavBar(
              selectedIndex: index,
              onSelected: (i) => setState(() => index = i),
              items: [
                for (final label in labels)
                  KarryamNavItem(art: KarryamNavArt.home, label: label),
              ],
            ),
          ),
        ),
      ),
    );
    // All tabs are icon-only. The selected tab is still announced.
    await tester.pumpAndSettle();
    bool selected(String label) =>
        tester
            .widget<Semantics>(
              find
                  .ancestor(
                    of: find.byTooltip(label),
                    matching: find.byType(Semantics),
                  )
                  .first,
            )
            .properties
            .selected ==
        true;
    expect(selected('Home'), isTrue);
    expect(selected('Trips'), isFalse);
    for (final label in labels) {
      final size = tester.getSize(find.byTooltip(label));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
    for (final i in [1, 3, 2, 0, 3, 2]) {
      await tester.tap(find.byTooltip(labels[i]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(tester.takeException(), isNull);
    }
    await tester.pumpAndSettle();
    expect(index, 2);
    expect(selected('Earnings'), isTrue);
    expect(tester.takeException(), isNull);
  });
}
