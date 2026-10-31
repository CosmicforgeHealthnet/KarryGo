import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/core/cosmicforge_logistics_app_theme.dart';
import 'package:customer/features/auth/data/customer_auth_api.dart';
import 'package:customer/features/auth/data/customer_session_store.dart';
import 'package:customer/features/auth/state/customer_auth_controller.dart';
import 'package:customer/features/auth/ui/otp_verification_screen.dart';
import 'package:customer/features/media/data/media_file_api.dart';
import 'package:customer/features/media/data/media_upload_service.dart';
import 'package:customer/features/onboarding/data/onboarding_preview_client.dart';
import 'package:customer/features/profile_setup/ui/profile_details_screen.dart';
import 'package:customer/features/profile_setup/ui/photo_upload_screen.dart';
import 'package:customer/features/profile_setup/ui/all_set_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _RecoveringPreview extends OnboardingPreviewClient {
  bool rejectProfile = true;
  int writes = 0;
  Map<String, dynamic>? saved;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'PUT' && request.url.path.endsWith('/profile')) {
      writes++;
      saved =
          jsonDecode((request as http.Request).body) as Map<String, dynamic>;
      if (rejectProfile) {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'success': false,
                'error': {
                  'code': 'service_unavailable',
                  'message': 'Please try again.',
                },
              }),
            ),
          ),
          503,
          headers: {'content-type': 'application/json'},
        );
      }
    }
    return super.send(request);
  }
}

CustomerAuthController controllerFor(OnboardingPreviewClient client) {
  final store = MemoryCustomerSessionStore();
  return CustomerAuthController(
    api: CustomerAuthApi(
      config: const ApiCoreConfig(
        baseUrl: 'https://preview.invalid/api/v1/customer',
      ),
      client: client,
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

Future<void> verified(CustomerAuthController c) async {
  await c.initialize();
  await c.completeOnboarding();
  await c.startAuth(
    type: CustomerAuthIdentifierType.email,
    value: 'ada@example.com',
  );
  await c.verifyOtp('123456');
}

void main() {
  test(
    'failed saving stays on review; retry preserves compound names and confirms before home',
    () async {
      final client = _RecoveringPreview();
      final c = controllerFor(client);
      addTearDown(c.dispose);
      await verified(c);
      c.completeProfileDetails(
        firstName: 'Mary Jane',
        lastName: 'van der Meer',
      );
      c.completePhotoUpload();
      await c.finishProfileSetup();
      expect(c.state.status, CustomerAuthStatus.allSet);
      expect(c.state.isLoading, false);
      expect(c.state.error, isNotNull);
      c.completeSetup();
      expect(c.state.status, CustomerAuthStatus.allSet);
      client.rejectProfile = false;
      await Future.wait([c.finishProfileSetup(), c.finishProfileSetup()]);
      expect(client.writes, 2);
      expect(client.saved, {
        'first_name': 'Mary Jane',
        'last_name': 'van der Meer',
      });
      expect(c.state.status, CustomerAuthStatus.setupComplete);
      expect(c.state.error, isNull);
      c.completeSetup();
      expect(c.state.status, CustomerAuthStatus.authenticated);
    },
  );

  for (final size in [const Size(360, 640), const Size(430, 932)]) {
    testWidgets(
      'setup screens fit $size including pasted OTP and optional photo',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await (FontLoader('Inter')
              ..addFont(rootBundle.load('assets/fonts/inter-regular.ttf'))
              ..addFont(rootBundle.load('assets/fonts/inter-bold.ttf')))
            .load();
        await (FontLoader(
          'MaterialIcons',
        )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
        final c = controllerFor(OnboardingPreviewClient());
        addTearDown(c.dispose);
        await tester.runAsync(() async {
          await c.initialize();
          await c.completeOnboarding();
          await c.startAuth(
            type: CustomerAuthIdentifierType.email,
            value: 'ada@example.com',
          );
        });
        final capture = GlobalKey();
        Future<void> show(Widget screen, String name) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildCosmicforgeLogisticsAppTheme(),
              darkTheme: buildCustomerDarkTheme(),
              themeMode: const bool.fromEnvironment('CUSTOMER_TEST_DARK')
                  ? ThemeMode.dark
                  : ThemeMode.light,
              home: RepaintBoundary(key: capture, child: screen),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          if (size.width == 430) {
            await tester.runAsync(() async {
              final image =
                  await (capture.currentContext!.findRenderObject()
                          as RenderRepaintBoundary)
                      .toImage();
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final file = File('build/design-preview/$name.png');
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }
        }

        await show(
          OtpVerificationScreen(controller: c, state: c.state),
          'customer-verification',
        );
        await tester.enterText(find.byType(TextField), '');
        await tester.pump();
        await tester.enterText(find.byType(TextField), '123456');
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        expect(c.state.status, CustomerAuthStatus.profileDetails);
        await show(
          ProfileDetailsScreen(controller: c, state: c.state),
          'customer-profile',
        );
        final nameField = tester.widget<TextField>(
          find.byType(TextField).first,
        );
        final fieldTheme = Theme.of(
          tester.element(find.byType(TextField).first),
        );
        expect(nameField.decoration!.fillColor, fieldTheme.colorScheme.surface);
        expect(
          nameField.decoration!.labelStyle!.color,
          fieldTheme.colorScheme.onSurface,
        );
        await tester.enterText(find.byType(TextField).at(0), 'Mary Jane');
        await tester.enterText(find.byType(TextField).at(1), 'Okafor');
        await tester.pump();
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
        expect(c.state.profileFirstName, 'Mary Jane');
        await show(
          PhotoUploadScreen(controller: c, state: c.state),
          'customer-photo',
        );
        await tester.ensureVisible(find.text('Add photo'));
        await tester.tap(find.text('Add photo'));
        await tester.pumpAndSettle();
        expect(find.text('Choose from photos'), findsOneWidget);
        await tester.tap(find.text('Choose from photos'));
        await tester.pumpAndSettle();
        expect(c.state.hasProfilePhoto, true);
        await show(
          PhotoUploadScreen(controller: c, state: c.state),
          'customer-photo-added',
        );
        final removeText = tester.widget<Text>(find.text('Remove photo'));
        final removeColor = removeText.style!.color!;
        expect(removeColor.r, greaterThan(removeColor.g));
        expect(removeColor.r, greaterThan(removeColor.b));
        c.removeProfilePhoto();
        expect(c.state.hasProfilePhoto, false);
        c.completePhotoUpload();
        await show(
          AllSetScreen(controller: c, state: c.state),
          'customer-review',
        );
        await tester.tap(find.text('Finish setup'));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        expect(c.state.status, CustomerAuthStatus.setupComplete);
        await show(
          AllSetScreen(
            controller: c,
            state: c.state,
            onReplay: () {},
            onGoLive: () {},
          ),
          'customer-setup-complete',
        );
        expect(find.text("You're all set."), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
