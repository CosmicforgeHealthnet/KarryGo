import 'package:flutter/material.dart';
import '../../../journey/ui/journey_review_screen.dart';
import '../../state/hauling_booking_controller.dart';

class HaulingPaymentView extends StatelessWidget {
  const HaulingPaymentView({super.key, required this.controller});
  final HaulingBookingController controller;
  @override
  Widget build(BuildContext context) {
    final s = controller.state;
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
      amount: s.fareEstimate?.fareEstimateKobo ?? 0,
      service: 'Truck booking',
      onBack: controller.backToPackageInfo,
      onConfirm: controller.confirmPayment,
      truck: true,
      packageSummary: '${s.cargoDescription}\nTo ${s.receiverName}',
    );
  }
}
