import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';

import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../../data/wallet_api.dart';
import '../../state/wallet_funding_controller.dart';
import '../widgets/wallet_flow_scaffold.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../../shared/design/customer_journey.dart';
import 'wallet_checkout_view.dart';
import 'wallet_fund_amount_view.dart';
import 'wallet_funding_result_view.dart';

/// Entry point + router for the Fund Wallet flow (mockup #12 -> Paystack
/// checkout -> success). Returns `true` to the caller if funding succeeded so
/// the wallet screen can refresh.
class WalletFundingFlowScreen extends StatefulWidget {
  const WalletFundingFlowScreen({
    super.key,
    required this.walletApi,
    required this.accessToken,
    required this.customerEmail,
  });

  final WalletApi walletApi;
  final String accessToken;
  final String customerEmail;

  @override
  State<WalletFundingFlowScreen> createState() =>
      _WalletFundingFlowScreenState();
}

class _WalletFundingFlowScreenState extends State<WalletFundingFlowScreen> {
  late final WalletFundingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = WalletFundingController(
      walletApi: widget.walletApi,
      accessToken: widget.accessToken,
      customerEmail: widget.customerEmail,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return switch (_controller.status) {
          WalletFundingStatus.enterAmount ||
          WalletFundingStatus.initializing ||
          WalletFundingStatus.error => WalletFundAmountView(
            controller: _controller,
          ),
          WalletFundingStatus.checkout => WalletCheckoutView(
            controller: _controller,
          ),
          WalletFundingStatus.verificationPending => WalletFlowScaffold(
            title: 'Payment status',
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 52,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 24),
                    const Text(
                      'Waiting for confirmation',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _controller.error ?? '',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 15, height: 1.6),
                    ),
                  ],
                ),
              ),
            ),
            bottom: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                JourneyButton(
                  label: 'Check again',
                  onPressed: _controller.onCheckoutReturned,
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Back to wallet'),
                ),
              ],
            ),
          ),
          WalletFundingStatus.verifying => const _VerifyingView(),
          WalletFundingStatus.success => WalletFundingResultView(
            onDone: () => Navigator.of(context).pop(true),
          ),
        };
      },
    );
  }
}

class _VerifyingView extends StatelessWidget {
  const _VerifyingView();

  @override
  Widget build(BuildContext context) {
    return WalletFlowScaffold(
      title: 'Confirming payment',
      onBack: () {},
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CustomerIcon(CustomerSymbol.shield, size: 48),
            SizedBox(height: 24),
            SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: customerColor(
                  context,
                  journeyTeal,
                  role: CustomerColorRole.surface,
                ),
              ),
            ),
            SizedBox(height: 20),
            Text(
              'Confirming your payment…',
              style: TextStyle(
                color: customerColor(
                  context,
                  CustomerFigmaColors.text,
                  role: CustomerColorRole.foreground,
                ),
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(height: 6),
            Text(
              'Please wait while we check the payment status.',
              style: TextStyle(
                color: customerColor(
                  context,
                  CustomerFigmaColors.muted,
                  role: CustomerColorRole.foreground,
                ),
                fontSize: 16,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
