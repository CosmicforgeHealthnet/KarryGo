import 'dart:io';
import 'dart:ui' as ui;

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/core/cosmicforge_logistics_app_theme.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/ui/phone_entry_screen.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/media/data/media_file_api.dart';
import 'package:customer/features/media/data/media_upload_service.dart';
import 'package:customer/features/onboarding/data/onboarding_preview_client.dart';
import 'package:customer/features/onboarding/ui/onboarding_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

CustomerAuthController previewController() {
  final store = MemoryCustomerSessionStore();
  return CustomerAuthController(
    api: CustomerAuthApi(
      config: const ApiCoreConfig(
        baseUrl: 'https://preview.invalid/api/v1/customer',
      ),
      client: OnboardingPreviewClient(),
    ),
    sessionStore: store,
    mediaUploadService: MediaUploadService(
      api: MediaFileApi(
        config: const ApiCoreConfig(baseUrl: 'https://preview.invalid'),
        sessionStore: store,
      ),
    ),
    isMock: true,
  );
}

void main() {
  test(
    'mock setup uses the existing auth contract and rejects an incorrect code',
    () async {
      final c = previewController();
      addTearDown(c.dispose);
      await c.initialize();
      expect(c.state.status, CustomerAuthStatus.onboarding);
      await c.completeOnboarding();
      expect(c.state.phone, '+2348012345678');
      await c.startAuth(
        type: CustomerAuthIdentifierType.email,
        value: 'ada@example.com',
      );
      await c.verifyOtp('000000');
      expect(c.state.error, isNotNull);
      await c.verifyOtp('123456');
      expect(c.state.status, CustomerAuthStatus.profileDetails);
      expect(c.state.profileName, 'Chidex Okafor');
      c.completeProfileDetails(
        fullName: 'Ada Okafor',
        email: 'ada@example.com',
      );
      c.completePhotoUpload();
      await c.finishProfileSetup();
      expect(c.state.status, CustomerAuthStatus.setupComplete);
      c.completeSetup();
      expect(c.state.status, CustomerAuthStatus.authenticated);
      expect(c.state.customer?.firstName, 'Ada');
      expect(c.state.customer?.lastName, 'Okafor');
    },
  );

  testWidgets(
    'large-text intro keeps Skip usable without a separate sign-in link',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = previewController();
      addTearDown(c.dispose);
      await c.initialize();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCosmicforgeLogisticsAppTheme(),
          darkTheme: buildCustomerDarkTheme(),
          themeMode: const bool.fromEnvironment('CUSTOMER_TEST_DARK')
              ? ThemeMode.dark
              : ThemeMode.light,
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 640),
              textScaler: TextScaler.linear(1.6),
            ),
            child: OnboardingScreen(controller: c),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('I already have an account'), findsNothing);
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      expect(c.state.status, CustomerAuthStatus.phoneEntry);
    },
  );

  for (final size in [const Size(360, 640), const Size(430, 932)]) {
    testWidgets('intro and permission flow fits $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fonts = FontLoader('Inter')
        ..addFont(rootBundle.load('assets/fonts/inter-regular.ttf'))
        ..addFont(rootBundle.load('assets/fonts/inter-bold.ttf'));
      await fonts.load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      final c = previewController();
      addTearDown(c.dispose);
      final capture = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCosmicforgeLogisticsAppTheme(),
          darkTheme: buildCustomerDarkTheme(),
          themeMode: const bool.fromEnvironment('CUSTOMER_TEST_DARK')
              ? ThemeMode.dark
              : ThemeMode.light,
          home: RepaintBoundary(
            key: capture,
            child: OnboardingScreen(controller: c, onSourceChanged: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      Future<void> captureScreen(String name) async {
        if (size.width != 430) return;
        await tester.runAsync(() async {
          final image =
              await (capture.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('build/design-preview/$name.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await captureScreen('customer-onboarding');
      expect(find.text('Ride'), findsNothing);
      expect(find.text('Send'), findsNothing);
      expect(find.text('Food'), findsNothing);
      expect(find.text('Shop'), findsNothing);
      await tester.drag(find.byType(PageView), Offset(-size.width * .85, 0));
      await tester.pumpAndSettle();
      expect(find.text('Life, with\nless effort.'), findsOneWidget);
      await captureScreen('customer-onboarding-everyday');
      await tester.drag(find.byType(PageView), Offset(-size.width * .85, 0));
      await tester.pumpAndSettle();
      expect(find.text('Sending\nsomething?'), findsOneWidget);
      await captureScreen('customer-onboarding-send');
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      expect(find.text('Enable location'), findsOneWidget);
      await captureScreen('customer-location');
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Sending\nsomething?'), findsOneWidget);
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Enable notifications'), findsOneWidget);
      await captureScreen('customer-notifications');
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(c.state.status, CustomerAuthStatus.phoneEntry);
      expect(tester.takeException(), isNull);
    });
  }
  for (final size in [const Size(360, 640), const Size(430, 932)]) {
    testWidgets('account entry fits $size and supports email verification', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = previewController();
      addTearDown(c.dispose);
      await c.initialize();
      await c.completeOnboarding();
      final capture = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildCosmicforgeLogisticsAppTheme(),
          darkTheme: buildCustomerDarkTheme(),
          themeMode: const bool.fromEnvironment('CUSTOMER_TEST_DARK')
              ? ThemeMode.dark
              : ThemeMode.light,
          home: RepaintBoundary(
            key: capture,
            child: PhoneEntryScreen(controller: c, state: c.state),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('+234'), findsOneWidget);
      expect(find.text('Continue with Google'), findsNothing);
      expect(tester.takeException(), isNull);
      if (size.width == 430) {
        await tester.runAsync(() async {
          final image =
              await (capture.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            'build/design-preview/customer-account.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.tap(find.text('Email'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'not-an-email');
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Send verification code'),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField), 'ada@example.com');
      await tester.pump();
      await tester.ensureVisible(find.text('Send verification code'));
      await tester.tap(find.text('Send verification code'));
      await tester.pumpAndSettle();
      expect(c.state.status, CustomerAuthStatus.otpVerification);
      expect(c.state.email, 'ada@example.com');
      expect(tester.takeException(), isNull);
    });
  }
}
