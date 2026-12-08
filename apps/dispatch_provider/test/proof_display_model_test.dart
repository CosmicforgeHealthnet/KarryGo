import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/painting.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:dispatch_provider/features/trips/data/trip_model.dart';
import 'package:dispatch_provider/features/trips/data/trips_api.dart';
import 'package:dispatch_provider/features/trips/state/trips_controller.dart';

void main() {
  test(
    'canonical proof references and recipient are read from nested record',
    () {
      final trip = TripModel.fromJson({
        'id': 'trip-one',
        'status': 'completed',
        'proof': {
          'photo_ref': 'local-private://trips/owner/trip-one/proof/photo.jpg',
          'signature_ref':
              'local-private://trips/owner/trip-one/proof/sign.png',
          'receiver_name': 'Test Recipient',
          'receiver_phone': '+2348000000000',
        },
      });
      expect(trip.hasProof, isTrue);
      expect(trip.proofUrl, endsWith('photo.jpg'));
      expect(trip.proofSignatureUrl, endsWith('sign.png'));
      expect(trip.receiverName, 'Test Recipient');
    },
  );
  test('private evidence uses authenticated owner endpoint', () {
    final controller = TripsController(
      api: TripsApi(const ApiCoreConfig(baseUrl: 'https://example.test')),
      getAccessToken: () => 'test-owner-token',
    );
    final image =
        controller.proofImageProvider(
              'trip-one',
              'local-private://private',
              'photo',
            )
            as NetworkImage;
    expect(
      image.url,
      'https://example.test/api/v1/provider/trips/trip-one/proof/photo',
    );
    expect(image.headers?['Authorization'], 'Bearer test-owner-token');
    controller.dispose();
  });
}
