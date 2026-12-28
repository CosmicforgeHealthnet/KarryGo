import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taxi_provider/core/format/money_format.dart';
import 'package:taxi_provider/core/motion/karryam_celebration.dart';
import 'package:taxi_provider/core/motion/karryam_motion.dart';
import 'package:taxi_provider/core/theme/karryam_theme.dart';
import 'package:taxi_provider/core/widgets/karryam_ui.dart';

Widget _host(Widget child, {bool reduceMotion = false}) => MaterialApp(
  theme: karryamTheme(Brightness.dark),
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  setUp(() => KarryamMotion.ambientEnabled = false);
  tearDown(() => KarryamMotion.ambientEnabled = true);

  testWidgets('a count-up lands on the exact figure', (tester) async {
    await tester.pumpWidget(
      _host(const KarryamCountUp(value: 1234500, format: formatNaira)),
    );
    // Mid-roll it shows something smaller, never the final figure early.
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(formatNaira(1234500)), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text(formatNaira(1234500)), findsOneWidget);
    // Screen readers hear the real figure, not the rolling one.
    expect(find.bySemanticsLabel(formatNaira(1234500)), findsOneWidget);
  });

  testWidgets('with animations switched off, figures appear instantly', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const KarryamCountUp(value: 50000, format: formatNaira),
        reduceMotion: true,
      ),
    );
    await tester.pump();
    expect(find.text(formatNaira(50000)), findsOneWidget);
  });

  testWidgets('a reveal ends fully visible and in place', (tester) async {
    await tester.pumpWidget(
      _host(const KarryamReveal(index: 3, child: Text('hello'))),
    );
    await tester.pumpAndSettle();
    final opacity = tester.widget<Opacity>(
      find.ancestor(of: find.text('hello'), matching: find.byType(Opacity)),
    );
    expect(opacity.opacity, 1);
  });

  testWidgets('press feedback never swallows the tap', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 200,
          child: KarryamButton(label: 'Go', onPressed: () => taps++),
        ),
      ),
    );
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('tappable glass still taps through the press scale', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(
        KarryamQuickAction(
          icon: Icons.toll_rounded,
          label: 'Earnings',
          onTap: () => taps++,
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.toll_rounded));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('the segmented control reports the chosen option', (
    tester,
  ) async {
    int? chosen;
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 360,
          child: KarryamSegmentedControl<int>(
            value: 7,
            options: const [(1, 'Today'), (7, 'Week'), (30, 'Month')],
            onChanged: (v) => chosen = v,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    expect(chosen, 30);
  });

  testWidgets('the trip-complete burst plays through without error', (
    tester,
  ) async {
    await tester.pumpWidget(_host(const KarryamSuccessBurst()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('pushed screens use the app transition and arrive', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: karryamTheme(Brightness.light),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const Text('second'))),
            child: const Text('open'),
          ),
        ),
      ),
    );
    expect(
      Theme.of(
        tester.element(find.text('open')),
      ).pageTransitionsTheme.builders[TargetPlatform.android],
      isA<KarryamPageTransitionsBuilder>(),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('second'), findsOneWidget);
  });
}
