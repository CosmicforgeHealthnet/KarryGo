import 'package:flutter/material.dart';
import '../../state/wallet_withdrawal_controller.dart';
import 'wallet_withdraw_amount_view.dart';

/// Compatibility entry point; withdrawal now uses a single form and review sheet.
class WalletWithdrawAuthorizeView extends StatelessWidget {
  const WalletWithdrawAuthorizeView({super.key, required this.controller});
  final WalletWithdrawalController controller;
  @override
  Widget build(BuildContext context) =>
      WalletWithdrawAmountView(controller: controller);
}
