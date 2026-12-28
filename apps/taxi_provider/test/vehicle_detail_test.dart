import 'dart:convert';
import 'dart:typed_data';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:taxi_provider/app/driver_services.dart';
import 'package:taxi_provider/core/config/taxi_provider_config.dart';
import 'package:taxi_provider/core/data/driver_client.dart';
import 'package:taxi_provider/core/widgets/karryam_kit.dart';
import 'package:taxi_provider/core/widgets/taxi_side_art.dart';
import 'package:taxi_provider/core/theme/karryam_theme.dart';
import 'package:taxi_provider/features/auth/data/provider_auth_api.dart';
import 'package:taxi_provider/features/auth/models/provider_auth_models.dart';
import 'package:taxi_provider/features/home/data/provider_api.dart';
import 'package:taxi_provider/features/home/state/provider_home_controller.dart';
import 'package:taxi_provider/features/onboarding/data/onboarding_api.dart';
import 'package:taxi_provider/features/profile/ui/provider_profile_screen.dart';
import 'package:taxi_provider/features/profile/ui/vehicle_detail_screen.dart';
import 'package:taxi_provider/features/profile/ui/vehicle_photos_screen.dart';

import 'redesign_test.dart' show SignedInAuth;

const _vehicleJson = {
  'id': 'car-1',
  'vehicle_class': 'economy',
  'plate_number': 'LND123AB',
  'seats': 4,
  'year': 2019,
  'make': 'Toyota',
  'model': 'Corolla',
  'color': 'Yellow',
  'status': 'active',
  'created_at': '2026-12-14T17:34:00Z',
};

const _photographed = {
  ..._vehicleJson,
  'photo_front_url': 'https://media.example/front.jpg',
  'photo_back_url': 'https://media.example/back.jpg',
  'photo_side_url': 'https://media.example/side.jpg',
};

/// An [OnboardingApi] whose server answers every request with
/// `reply(path)`, recording "METHOD path body" for each request.
(OnboardingApi, List<String>, void Function()) _onboardingApi(
  Map<String, Object?> Function(String path) reply,
) {
  final authApi = ProviderAuthApi(
    config: const ApiCoreConfig(baseUrl: 'http://localhost/api/v1/taxi'),
    client: MockClient((_) async => http.Response('{}', 200)),
  );
  final auth = SignedInAuth(authApi);
  final sent = <String>[];
  final api = OnboardingApi(
    DriverClient(
      baseUrl: 'http://localhost/api/v1/taxi',
      auth: auth,
      client: MockClient((request) async {
        final body = request.url.path.endsWith('/uploads') ? '' : request.body;
        sent.add('${request.method} ${request.url.path} $body');
        return http.Response(
          jsonEncode({'success': true, 'data': reply(request.url.path)}),
          200,
        );
      }),
    ),
  );
  return (
    api,
    sent,
    () {
      auth.dispose();
      authApi.close();
    },
  );
}

Widget _host(Widget child) => MaterialApp(
  theme: karryamTheme(Brightness.dark),
  home: MediaQuery(
    data: const MediaQueryData(
      size: Size(360, 800),
      textScaler: TextScaler.linear(1.3),
      disableAnimations: true,
    ),
    child: child,
  ),
);

final _networkPhoto = find.byWidgetPredicate(
  (w) => w is Image && w.image is NetworkImage,
);

void main() {
  test('a vehicle reads its year, the day it was added and its photos', () {
    final v = ProviderVehicle.fromJson(_vehicleJson);
    expect(v.year, 2019);
    expect(v.createdAt, DateTime.utc(2026, 12, 14, 17, 34));
    expect(v.hasPhotos, isFalse);
    expect(v.displayPhotoUrl, isEmpty);
    final bare = ProviderVehicle.fromJson(const {'id': 'x'});
    expect(bare.year, isNull);
    expect(bare.createdAt, isNull);

    final pictured = ProviderVehicle.fromJson(_photographed);
    expect(pictured.hasPhotos, isTrue);
    expect(pictured.photoFrontUrl, 'https://media.example/front.jpg');
    expect(pictured.photoBackUrl, 'https://media.example/back.jpg');
    // The side shows the most of the car, so it leads.
    expect(pictured.displayPhotoUrl, 'https://media.example/side.jpg');

    final frontOnly = ProviderVehicle.fromJson({
      ..._vehicleJson,
      'photo_front_url': 'https://media.example/front.jpg',
    });
    expect(frontOnly.hasPhotos, isFalse);
    expect(frontOnly.displayPhotoUrl, 'https://media.example/front.jpg');
  });

  testWidgets('the taxi stands in only when there are no photos', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        VehicleDetailScreen(vehicle: ProviderVehicle.fromJson(_vehicleJson)),
      ),
    );
    expect(find.byType(TaxiSideArt), findsOneWidget);
    expect(_networkPhoto, findsNothing);

    await tester.pumpWidget(
      _host(
        VehicleDetailScreen(vehicle: ProviderVehicle.fromJson(_photographed)),
      ),
    );
    // The large photo plus one thumbnail for each angle.
    expect(_networkPhoto, findsNWidgets(4));
    expect(find.byType(TaxiSideArt), findsNothing);
    for (final label in ['Front', 'Side', 'Back']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
  });

  testWidgets('a car without photos asks for all three', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (api, _, dispose) = _onboardingApi((_) => _vehicleJson);
    addTearDown(dispose);
    await tester.pumpWidget(
      _host(
        VehicleDetailScreen(
          api: api,
          vehicle: ProviderVehicle.fromJson(_vehicleJson),
        ),
      ),
    );
    expect(
      find.text('Add photos of the front, back and side of this car.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Add photos'));
    await tester.pumpAndSettle();
    expect(find.byType(VehiclePhotosScreen), findsOneWidget);
    for (final label in [
      'Front of the car',
      'Back of the car',
      'Side of the car',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // Nothing picked yet, so there is nothing to save.
    final save = tester.widget<KarryamAction>(
      find.widgetWithText(KarryamAction, 'Save photos'),
    );
    expect(save.onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a car with all three photos offers to update them', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (api, _, dispose) = _onboardingApi((_) => _photographed);
    addTearDown(dispose);
    await tester.pumpWidget(
      _host(
        VehicleDetailScreen(
          api: api,
          vehicle: ProviderVehicle.fromJson(_photographed),
        ),
      ),
    );
    expect(find.text('Update photos'), findsOneWidget);
    expect(
      find.textContaining('front, back and side of this car'),
      findsNothing,
    );
  });

  test('saving photos uploads only the new ones and keeps the rest', () async {
    final (api, sent, dispose) = _onboardingApi(
      (path) => path.endsWith('/uploads')
          ? {'id': 'm-1', 'url': 'https://media.example/new-side.jpg'}
          : {
              ..._photographed,
              'photo_side_url': 'https://media.example/new-side.jpg',
            },
    );
    addTearDown(dispose);
    final saved = await api.setVehiclePhotos(
      'car-1',
      side: XFile.fromData(Uint8List.fromList([1, 2, 3]), name: 'side.jpg'),
    );
    expect(sent.first, startsWith('POST /api/v1/taxi/provider/uploads'));
    expect(sent, hasLength(2));
    final put = sent.last;
    expect(put, startsWith('PUT /api/v1/taxi/provider/vehicles/car-1/photos '));
    expect(jsonDecode(put.substring(put.indexOf('{'))), {
      'front_url': '',
      'back_url': '',
      'side_url': 'https://media.example/new-side.jpg',
    });
    expect(saved.displayPhotoUrl, 'https://media.example/new-side.jpg');
  });

  testWidgets('the car details list what the car is and link to support', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var support = 0;
    await tester.pumpWidget(
      _host(
        VehicleDetailScreen(
          vehicle: ProviderVehicle.fromJson(_vehicleJson),
          onContactSupport: () => support++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Your car'), findsOneWidget);
    expect(find.text('Toyota Corolla'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('This car can take trips.'), findsOneWidget);
    for (final value in ['2019', 'Yellow', 'Economy', '4', '14 Dec 2026']) {
      expect(find.text(value), findsOneWidget, reason: value);
    }
    await tester.scrollUntilVisible(find.text('Something wrong here?'), 200);
    await tester.tap(find.text('Something wrong here?'));
    expect(support, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an inactive car says it cannot take trips', (tester) async {
    await tester.pumpWidget(
      _host(
        VehicleDetailScreen(
          vehicle: ProviderVehicle.fromJson({
            ..._vehicleJson,
            'status': 'inactive',
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Inactive'), findsOneWidget);
    expect(find.textContaining('can’t take trips'), findsOneWidget);
    expect(find.text('Something wrong here?'), findsNothing);
  });

  testWidgets('tapping a car on the profile opens its details', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const config = ApiCoreConfig(baseUrl: 'http://localhost/api/v1/taxi');
    final client = MockClient(
      (request) async => http.Response(
        jsonEncode({
          'success': true,
          'data': {
            'vehicles': [_vehicleJson],
          },
        }),
        200,
      ),
    );
    final authApi = ProviderAuthApi(config: config, client: client);
    final api = ProviderApi(config: config, client: client);
    final auth = SignedInAuth(authApi);
    final home = ProviderHomeController(
      api: api,
      authApi: authApi,
      authController: auth,
    );
    addTearDown(() {
      home.dispose();
      auth.dispose();
      api.close();
      authApi.close();
    });
    await tester.pumpWidget(
      _host(
        ProviderProfileScreen(
          authApi: authApi,
          authController: auth,
          homeController: home,
          services: DriverServices(
            config: const TaxiProviderConfig(
              taxiApiBaseUrl: 'http://localhost/api/v1/taxi',
              walletApiBaseUrl: 'http://localhost/api/v1/payment-wallet',
              supportApiBaseUrl: 'http://localhost/api/v1/support-disputes',
              referralApiBaseUrl: 'http://localhost/api/v1/referrals',
            ),
            auth: auth,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final card = find.text('Toyota Corolla');
    await tester.scrollUntilVisible(card, 300);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byType(VehicleDetailScreen), findsOneWidget);
    expect(find.text('Your car'), findsOneWidget);
  });
}
