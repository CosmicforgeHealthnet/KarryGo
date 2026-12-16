import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taxi_provider/core/theme/karryam_theme.dart';
import 'package:taxi_provider/core/widgets/karryam_ui.dart';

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
      await tester.drag(
        find.byIcon(Icons.keyboard_double_arrow_right_rounded),
        const Offset(600, 0),
      );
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
    await tester.drag(
      find.byIcon(Icons.keyboard_double_arrow_right_rounded),
      const Offset(60, 0),
    );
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
              KarryamNavItem(
                icon: Icons.home_outlined,
                selectedIcon: Icons.home_rounded,
                label: 'Home',
              ),
              KarryamNavItem(
                icon: Icons.person_outline,
                selectedIcon: Icons.person,
                label: 'Profile',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Profile'));
    expect(picked, 1);
  });
}
