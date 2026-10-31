import 'package:flutter/material.dart';

import '../widgets/wallet_success_view.dart';

/// Withdrawal submitted success screen (mockup #11).
class WalletWithdrawResultView extends StatelessWidget {
  const WalletWithdrawResultView({super.key, required this.onGoToHistory});

  final VoidCallback onGoToHistory;

  @override
  Widget build(BuildContext context) {
    return WalletSuccessView(
      title: 'Preview complete',
      message:
          'Your mock withdrawal is complete. No real money was transferred.',
      primaryLabel: 'Back to wallet',
      onPrimary: onGoToHistory,
    );
  }
}
