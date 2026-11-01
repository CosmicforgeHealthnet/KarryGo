import 'package:flutter/material.dart';

import '../../models/wallet_models.dart';
import '../widgets/wallet_success_view.dart';

/// Withdrawal submitted screen. Transfers settle asynchronously, so this
/// reports the status the server returned rather than claiming payment.
class WalletWithdrawResultView extends StatelessWidget {
  const WalletWithdrawResultView({
    super.key,
    required this.onGoToHistory,
    this.withdrawal,
    this.account,
  });

  final VoidCallback onGoToHistory;
  final CustomerWithdrawal? withdrawal;
  final BankAccount? account;

  @override
  Widget build(BuildContext context) {
    final w = withdrawal;
    final amount = w == null ? 'Your withdrawal' : formatKobo(w.amountKobo);
    final to = account == null
        ? 'your bank account'
        : '${account!.bankName} ${account!.maskedNumber}';
    final paid = w?.status == WithdrawalStatus.paid;
    final failed =
        w?.status == WithdrawalStatus.failed ||
        w?.status == WithdrawalStatus.reversed;
    return WalletSuccessView(
      title: failed
          ? 'Withdrawal not completed'
          : (paid ? 'Withdrawal sent' : 'Withdrawal submitted'),
      message: failed
          ? (w?.failureReason ??
                'The transfer failed. Any reserved money returns to your wallet.')
          : paid
          ? '$amount has been sent to $to.'
          : '$amount is on its way to $to. It shows as pending until your bank confirms it.'
                '${w == null || w.reference.isEmpty ? '' : '\nReference: ${w.reference}'}',
      icon: failed ? Icons.close_rounded : Icons.check_rounded,
      primaryLabel: 'Back to wallet',
      onPrimary: onGoToHistory,
    );
  }
}
