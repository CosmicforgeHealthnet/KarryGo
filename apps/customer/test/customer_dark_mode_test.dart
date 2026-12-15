import 'package:customer/features/home/ui/widgets/customer_home_bottom_nav.dart';
import 'package:customer/shared/design/customer_colors.dart';
import 'package:customer/core/cosmicforge_logistics_app_theme.dart';
import 'support/customer_visual_audit.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:customer/app/customer_app.dart';
import 'package:customer/core/customer_appearance.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/mock/customer_mock_backend.dart';
import 'package:customer/features/mock/customer_mock_scope.dart';
import 'package:customer/features/media/data/media_file_api.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'dark mode preserves brand panels separately from neutral cards',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCustomerDarkTheme(),
          home: Builder(
            builder: (context) {
              final brand = customerColor(
                context,
                const Color(0xFFEBF4EE),
                role: CustomerColorRole.brandSurface,
              );
              final neutral = customerColor(context, Colors.white);
              expect(brand, const Color(0xFF123C38));
              expect(neutral, const Color(0xFF202124));
              expect(
                customerColor(context, const Color(0xFF00BFAE)),
                const Color(0xFF00BFAE),
              );
              final ink = customerColor(
                context,
                const Color(0xFF092339),
                role: CustomerColorRole.foreground,
              );
              final contrast =
                  (ink.computeLuminance() + .05) /
                  (brand.computeLuminance() + .05);
              expect(contrast, greaterThanOrEqualTo(4.5));
              return const SizedBox();
            },
          ),
        ),
      );
    },
  );
  test('appearance choice is saved and restored', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final first = CustomerAppearanceController();
    await first.setMode(ThemeMode.dark);
    final restored = CustomerAppearanceController();
    await restored.load();
    expect(restored.mode, ThemeMode.dark);
    await restored.setMode(ThemeMode.system);
    final automatic = CustomerAppearanceController();
    await automatic.load();
    expect(automatic.mode, ThemeMode.system);
  });

  testWidgets(
    'all main tabs follow dark mode and preserve the session when switching',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'customer.appearance': 'dark',
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final backend = CustomerMockBackend()..latency = Duration.zero;
      final config = ApiCoreConfig(
        baseUrl: 'https://mock.invalid/api/v1/customer',
      );
      final auth = CustomerAuthApi(
        config: config,
        client: backend.client('customer'),
      );
      final store = MemoryCustomerSessionStore();
      final controller = CustomerAuthController(
        api: auth,
        sessionStore: store,
        isMock: true,
        mediaUploadService: MockMediaUploadService(
          api: MediaFileApi(config: config, sessionStore: store),
          backend: backend,
        ),
      );
      await tester.runAsync(() async {
        await (FontLoader('Inter')
              ..addFont(rootBundle.load('assets/fonts/inter-regular.ttf'))
              ..addFont(rootBundle.load('assets/fonts/inter-bold.ttf')))
            .load();
        await controller.completeOnboarding();
        await controller.startAuth(
          type: CustomerAuthIdentifierType.email,
          value: 'ada@example.com',
        );
        await controller.verifyOtp('123456');
        controller.completeProfileDetails(firstName: 'Ada', lastName: 'Okafor');
        controller.completePhotoUpload();
        await controller.finishProfileSetup();
        controller.completeSetup();
      });
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: CustomerApp(
            controller: controller,
            autoInitialize: false,
            mock: true,
            mockBackend: backend,
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.runAsync(() async {
        final context = tester.element(find.byType(CustomerHomeBottomNav));
        await precacheImage(
          const AssetImage('assets/onboarding/ride.png'),
          context,
        );
      });
      await tester.pump(const Duration(seconds: 1));
      final nav = find.byType(CustomerHomeBottomNav);
      final audit = <String>[];
      for (final name in ['Home', 'Orders', 'Alerts', 'Wallet', 'Profile']) {
        if (name == 'Alerts') {
          await tester.tap(
            find.descendant(of: nav, matching: find.text('Home')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('home-alerts-button')));
        } else {
          await tester.tap(find.descendant(of: nav, matching: find.text(name)));
        }
        await tester.pumpAndSettle();
        expect(
          Theme.of(tester.element(nav)).brightness,
          Brightness.dark,
          reason: name,
        );
        expect(tester.takeException(), isNull, reason: name);
        audit.add('## $name\n${auditTextContrast(tester).join('\n')}');
        final vertical = find.byType(Scrollable).evaluate().where((e) {
          final state = (e as StatefulElement).state as ScrollableState;
          return state.axisDirection == AxisDirection.down &&
              state.position.maxScrollExtent > 20;
        }).toList();
        if (vertical.isNotEmpty) {
          final state =
              (vertical.first as StatefulElement).state as ScrollableState;
          for (final fraction in [.5, 1.0]) {
            state.position.jumpTo(state.position.maxScrollExtent * fraction);
            await tester.pumpAndSettle();
            audit.add(
              '## $name-scroll-$fraction\n${auditTextContrast(tester).join('\n')}',
            );
          }
          state.position.jumpTo(0);
          await tester.pumpAndSettle();
        }

        await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          final image = await render.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File(
            'build/design-preview/dark-audit-${name.toLowerCase()}.png',
          );
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.runAsync(() async {
        final render =
            boundary.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final image = await render.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/design-preview/customer-profile-dark.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await tester.runAsync(
        () => File(
          'build/design-preview/dark-contrast-audit.txt',
        ).writeAsString(audit.join('\n\n')),
      );
      await tester.scrollUntilVisible(
        find.text('Appearance'),
        180,
        scrollable: find
            .descendant(
              of: find.byType(Scaffold).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      // Bring the row clear of the bottom tab bar before tapping it.
      await tester.drag(
        find
            .descendant(
              of: find.byType(Scaffold).last,
              matching: find.byType(Scrollable),
            )
            .first,
        const Offset(0, -240),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Light'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.text('Appearance').last)).brightness,
        Brightness.light,
      );
      expect(controller.state.status, CustomerAuthStatus.authenticated);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      backend.dispose();
    },
  );
}
