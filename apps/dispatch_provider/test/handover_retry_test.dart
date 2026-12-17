import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:dispatch_provider/core/theme/dispatch_theme.dart';
import 'package:dispatch_provider/features/home/ui/widgets/trip_completed_screen.dart';
import 'package:dispatch_provider/features/requests/data/request_model.dart';
import 'package:dispatch_provider/features/trips/data/trip_model.dart';
import 'package:dispatch_provider/features/trips/data/trips_api.dart';
import 'package:dispatch_provider/features/trips/state/trips_controller.dart';

class _SavedProofController extends TripsController {
  _SavedProofController(this.status)
    : super(
        api: TripsApi(const ApiCoreConfig(baseUrl: 'https://example.test')),
        getAccessToken: () => 'test',
      );
  final String status;
  int uploads = 0, confirmations = 0, completions = 0;
  @override
  Future<ApiResult<TripModel>> loadTrip(String id) async =>
      ApiSuccess(TripModel.fromJson({'id': id, 'status': status}));
  @override
  Future<ApiResult<bool>> submitProof({
    required String id,
    required String photoPath,
    required Uint8List signaturePng,
    required String receiverName,
    required String receiverPhone,
    required String code,
  }) async {
    uploads++;
    return const ApiSuccess(true);
  }

  @override
  Future<ApiResult<bool>> confirmRecipient({
    required String id,
    required String verificationMethod,
    required String recipientContact,
    required int expectedSourceVersion,
    required String idempotencyKey,
  }) async {
    expect(verificationMethod, 'OTP');
    expect(idempotencyKey, 'recipient-confirmation-trip-one');
    confirmations++;
    return const ApiSuccess(true);
  }

  @override
  Future<ApiResult<bool>> completeTrip(String id) async {
    completions++;
    return const ApiSuccess(true);
  }
}

void main() {
  for (final status in ['proof_submitted', 'completed']) {
    testWidgets('handover resumes $status without re-uploading evidence', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = _SavedProofController(status);
      addTearDown(controller.dispose);
      var finished = false;
      final request = RequestModel.fromJson({
        'id': 'request',
        'booking_id': 'a0e61510-530e-4af8-a084-f2f3038ffe59',
        'receiver_name': 'Test Recipient',
        'receiver_phone': '+2348000000000',
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: DispatchTheme.light,
          home: TripCompletedScreen(
            request: request,
            tripId: 'trip-one',
            tripsController: controller,
            onConfirm: () => finished = true,
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Rate this delivery'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Confirm delivery'),
        350,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Confirm delivery'));
      await tester.pumpAndSettle();
      expect(controller.uploads, 0);
      expect(controller.confirmations, status == 'completed' ? 0 : 1);
      expect(controller.completions, status == 'completed' ? 0 : 1);
      expect(finished, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
