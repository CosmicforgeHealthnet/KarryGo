import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:truck_provider/features/auth/data/provider_auth_api.dart';
import 'package:truck_provider/features/auth/data/provider_session_store.dart';
import 'package:truck_provider/features/auth/models/provider_auth_models.dart';
import 'package:truck_provider/features/auth/state/provider_auth_controller.dart';
import 'package:truck_provider/features/media/data/media_file_api.dart';
import 'package:truck_provider/features/media/data/media_upload_service.dart';
import 'package:truck_provider/features/profile/data/provider_profile_api.dart';
import 'package:truck_provider/features/profile/state/provider_profile_controller.dart';
import 'package:truck_provider/features/profile/ui/provider_profile_info_screen.dart';
import 'package:truck_provider/core/theme/karryam_theme.dart';

class _Store implements ProviderSessionStore {
  @override
  Future<ProviderSession?> loadSession() async => null;
  @override
  Future<void> saveSession(ProviderSession session) async {}
  @override
  Future<void> clearSession() async {}
}

void main() {
  // The app theme makes buttons full-width by default; the photo buttons sit in
  // a Row, where that is unbounded and used to blank the whole screen.
  testWidgets('profile info renders under the app theme', (tester) async {
    tester.view.physicalSize = const Size(720, 1612);
    tester.view.devicePixelRatio = 2.0;
    const cfg = ApiCoreConfig(baseUrl: 'http://x/api');
    final client = MockClient((_) async => http.Response('{}', 500));
    final media = MediaUploadService(api: MediaFileApi(config: cfg, accessToken: () => null, client: client));
    final auth = ProviderAuthController(api: ProviderAuthApi(config: cfg, client: client), sessionStore: _Store(), mediaUploadService: media);
    final profile = ProviderProfileController(api: ProviderProfileApi(config: cfg, client: client), authController: auth, mediaUploadService: media);
    await tester.pumpWidget(MaterialApp(theme: karryamTruckTheme(Brightness.dark), home: ProviderProfileInfoScreen(authController: auth, profileController: profile)));
    await tester.pump();
    expect(find.text('Full Name'), findsOneWidget);
  });
}
