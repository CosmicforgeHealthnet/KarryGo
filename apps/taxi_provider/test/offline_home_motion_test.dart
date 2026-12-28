import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taxi_provider/core/motion/karryam_motion.dart';
import 'package:taxi_provider/core/theme/karryam_theme.dart';
import 'package:taxi_provider/features/home/ui/widgets/offline_home_motion.dart';

Widget _host({bool disableAnimations = false, bool enabled = true}) =>
    MaterialApp(
      theme: karryamTheme(Brightness.dark),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: disableAnimations),
        child: Scaffold(
          body: Column(
            children: [
              const ReadyRadar(),
              GoOnlineShine(
                enabled: enabled,
                child: const SizedBox(width: 200, height: 60),
              ),
            ],
          ),
        ),
      ),
    );

void main() {
  testWidgets('the offline home radar and button shine keep moving', (
    tester,
  ) async {
    await tester.pumpWidget(_host());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.hasRunningAnimations, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('they stand still when the system asks for less motion', (
    tester,
  ) async {
    await tester.pumpWidget(_host(disableAnimations: true));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('the shine stops while going online', (tester) async {
    KarryamMotion.ambientEnabled = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: karryamTheme(Brightness.dark),
        home: const GoOnlineShine(
          enabled: false,
          child: SizedBox(width: 200, height: 60),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.hasRunningAnimations, isFalse);
  });
}
