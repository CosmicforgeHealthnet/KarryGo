import 'package:flutter/material.dart';
import '../../../journey/ui/journey_outcome_screen.dart';
import '../../../wallet/ui/funding/wallet_funding_flow_screen.dart';
import '../../state/taxi_booking_controller.dart';

class TaxiCancelledView extends StatelessWidget {
  const TaxiCancelledView({
    super.key,
    required this.controller,
    required this.state,
  });
  final TaxiBookingController controller;
  final TaxiBookingState state;
  Future<void> _topUp(BuildContext context) async {
    final token = controller.accessTokenForWallet;
    if (token == null) return;
    final funded = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => WalletFundingFlowScreen(
          walletApi: controller.walletApi,
          accessToken: token,
          customerEmail: controller.customerEmail,
        ),
      ),
    );
    if (funded == true) await controller.refreshWalletBalance();
  }

  @override
  Widget build(BuildContext context) {
    final booking = state.activeBooking;
    final unmatched = booking?.status.name == 'unmatched';
    if (booking?.isPaymentFailure ?? false) {
      return JourneyOutcomeScreen(
        title: 'Payment failed.',
        message: booking!.outcomeMessage!,
        action: 'Top up wallet',
        onAction: () => _topUp(context),
        secondary: 'Back to home',
        onSecondary: () {
          controller.reset();
          Navigator.maybePop(context);
        },
      );
    }
    return JourneyOutcomeScreen(
      title: unmatched ? 'No driver found.' : 'Ride cancelled.',
      message:
          state.error ??
          (unmatched
              ? 'No one accepted this request. You can try again with the same details.'
              : 'This request has been cancelled.'),
      action: 'Try another request',
      onAction: () {
        controller.startTaxiFlow();
      },
      secondary: 'Back to home',
      onSecondary: () {
        controller.reset();
        Navigator.maybePop(context);
      },
    );
  }
}
