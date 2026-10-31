import 'package:flutter/material.dart';
import '../../../journey/ui/journey_review_screen.dart';
import '../../state/taxi_booking_controller.dart';

class TaxiRideOptionsView extends StatelessWidget {
  const TaxiRideOptionsView({
    super.key,
    required this.controller,
    required this.state,
  });
  final TaxiBookingController controller;
  final TaxiBookingState state;
  @override
  Widget build(BuildContext context) {
    final s = state;
    return JourneyReviewScreen(
      pickup: s.pickupAddress,
      dropoff: s.dropoffAddress,
      balance: s.walletBalanceKobo,
      busy: s.isLoading,
      error: s.error,
      walletApi: controller.walletApi,
      token: controller.accessTokenForWallet,
      email: controller.customerEmail,
      onWalletRefresh: controller.refreshWalletBalance,
      amount: s.selectedClass?.fareKobo ?? 0,
      service: s.selectedClass?.label ?? 'Car ride',
      onBack: s.rideMode.isParcel
          ? controller.backToParcelDetails
          : controller.backToFareSelection,
      onConfirm: controller.confirmBooking,
      notes: s.rideNotes,
      onNotes: controller.setRideNotes,
      packageSummary: s.rideMode.isParcel
          ? '${s.packageDesc}\nTo ${s.receiverName}'
          : null,
    );
  }
}
