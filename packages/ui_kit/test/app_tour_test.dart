import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';

void main() {
  group('MemoryTourStore', () {
    test('starts unseen and records markSeen', () async {
      final store = MemoryTourStore();
      expect(await store.hasSeen('home.v1'), isFalse);
      await store.markSeen('home.v1');
      expect(await store.hasSeen('home.v1'), isTrue);
      await store.reset('home.v1');
      expect(await store.hasSeen('home.v1'), isFalse);
    });

    test('can be pre-seeded as already seen', () async {
      final store = MemoryTourStore(seen: {'home.v1'});
      expect(await store.hasSeen('home.v1'), isTrue);
    });
  });

  group('AppTourController', () {
    test('replay request is consumed exactly once and notifies', () {
      final controller = AppTourController(
        store: MemoryTourStore(),
        tourId: 'home.v1',
      );
      var notifications = 0;
      controller.addListener(() => notifications++);

      expect(controller.takeReplayRequest(), isFalse);
      controller.requestReplay();
      expect(notifications, 1);
      expect(controller.takeReplayRequest(), isTrue);
      // Second read returns false — the request was already consumed.
      expect(controller.takeReplayRequest(), isFalse);

      controller.dispose();
    });

    test('scope defaults to the tour id', () {
      final controller = AppTourController(
        store: MemoryTourStore(),
        tourId: 'home.v1',
      );
      expect(controller.scope, 'home.v1');
      controller.dispose();
    });
  });

  testWidgets('TourTarget renders its child', (tester) async {
    // Register (and tear down) the scope so the Showcase binds to a real
    // registration and nothing leaks into the global service singleton.
    final controller = AppTourController(
      store: MemoryTourStore(),
      tourId: 'home.v1',
    );
    controller.register(
      const TourTheme(
        tooltipBackground: Color(0xFF0B1F44),
        tooltipText: Colors.white,
      ),
    );
    addTearDown(() {
      controller.disposeScope();
      controller.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TourTarget(
            tourKey: GlobalKey(),
            scope: controller.scope,
            theme: const TourTheme(
              tooltipBackground: Color(0xFF0B1F44),
              tooltipText: Colors.white,
            ),
            title: 'All services',
            description: 'Book a ride, send a parcel, and more.',
            child: const Text('Services'),
          ),
        ),
      ),
    );

    expect(find.text('Services'), findsOneWidget);
  });
}
