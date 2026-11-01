import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:customer/features/hauling/state/hauling_booking_controller.dart';
import 'package:flutter_test/flutter_test.dart';

ApiException _api(int? status, [String message = 'Booking not found.']) =>
    ApiException(code: 'x', message: message, statusCode: status);

void main() {
  group('isBookingGone', () {
    test('stops polling on not found and forbidden', () {
      expect(HaulingBookingController.isBookingGone(_api(404)), isTrue);
      expect(HaulingBookingController.isBookingGone(_api(403)), isTrue);
    });

    test('keeps polling through transient failures', () {
      for (final status in [null, 408, 429, 500, 503]) {
        expect(HaulingBookingController.isBookingGone(_api(status)), isFalse);
      }
    });
  });

  group('errorMessageFor', () {
    test('shows the server message', () {
      expect(
        HaulingBookingController.errorMessageFor(_api(400, 'Wallet too low.')),
        'Wallet too low.',
      );
    });

    test('hides raw exception text', () {
      for (final e in [
        StateError('bad state'),
        const FormatException('Unexpected character'),
        _api(500, '  '),
      ]) {
        expect(
          HaulingBookingController.errorMessageFor(e),
          HaulingBookingController.genericErrorMessage,
        );
      }
    });
  });
}
