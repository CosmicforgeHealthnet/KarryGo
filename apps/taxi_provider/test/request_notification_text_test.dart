import 'package:flutter_test/flutter_test.dart';

import 'package:taxi_provider/features/home/models/provider_booking.dart';
import 'package:taxi_provider/features/home/state/provider_home_controller.dart';

ProviderBooking _offer({
  String id = 'b1',
  int? fareKobo = 255250,
  String pickup = 'Awoyaya, Lekki-Epe Expressway',
  bool isParcel = false,
}) => ProviderBooking(
  id: id,
  status: BookingStatus.awaitingAcceptance,
  pickupVerification: PickupVerification.pending,
  deliveryVerification: DeliveryVerification.notRequired,
  isParcel: isParcel,
  vehicleClass: 'economy',
  stops: [
    if (pickup.isNotEmpty)
      BookingStop(
        sequence: 0,
        type: 'PICKUP',
        address: pickup,
        lat: 6.47,
        lng: 3.6,
      ),
  ],
  fareEstimateKobo: fareKobo,
);

void main() {
  test('no offers means no notification', () {
    expect(requestNotificationText(const []), isNull);
  });

  test('a ride offer leads with the fare and the pickup', () {
    final text = requestNotificationText([_offer()])!;
    expect(text.title, 'New trip request');
    expect(text.body, '₦2,552.50 · Pickup: Awoyaya, Lekki-Epe Expressway');
  });

  test('a parcel offer says so, so the driver knows what to expect', () {
    final text = requestNotificationText([_offer(isParcel: true)])!;
    expect(text.title, 'New parcel request');
  });

  test('extra offers are counted, singular and plural', () {
    expect(
      requestNotificationText([_offer(), _offer(id: 'b2')])!.body,
      endsWith('· 1 more waiting'),
    );
    expect(
      requestNotificationText([
        _offer(),
        _offer(id: 'b2'),
        _offer(id: 'b3'),
      ])!.body,
      endsWith('· 2 more waiting'),
    );
  });

  test('a bare offer still tells the driver what to do', () {
    final text = requestNotificationText([_offer(fareKobo: 0, pickup: '')])!;
    expect(text.body, 'Open Karryam Driver to accept or decline.');
  });
}
