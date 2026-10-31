import 'package:flutter/material.dart';
import '../../../journey/ui/journey_review_screen.dart';
import '../../state/dispatch_booking_controller.dart';

class DispatchPaymentView extends StatelessWidget {
  const DispatchPaymentView({super.key, required this.controller});
  final DispatchBookingController controller;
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
      service: 'Bike delivery',
      onBack: controller.backToPackageInfo,
      onConfirm: controller.confirmPayment,
      reserveBeforeSearch: true,
      packageSummary: '${s.packageDesc}\nTo ${s.receiverName}',
    );
  }
}
