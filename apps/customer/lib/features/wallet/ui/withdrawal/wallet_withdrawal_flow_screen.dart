import 'package:flutter/material.dart';

import '../../../mock/customer_mock_scope.dart';
import '../../data/wallet_api.dart';
import '../../data/wallet_withdrawal_gateway.dart';
import '../../state/wallet_withdrawal_controller.dart';
import 'wallet_withdraw_amount_view.dart';
import 'wallet_withdraw_authorize_view.dart';
import 'wallet_withdraw_result_view.dart';

/// Picks the real payment-wallet gateway, or the in-memory one in mock mode
/// (or when no API/token is supplied).
WalletWithdrawalGateway resolveWithdrawalGateway(
  BuildContext context, {
  WalletApi? walletApi,
  String? accessToken,
}) {
  if (CustomerMockScope.maybeOf(context) != null ||
      walletApi == null ||
      accessToken == null) {
    return MockWalletWithdrawalGateway();
  }
  return ApiWalletWithdrawalGateway(api: walletApi, accessToken: accessToken);
}

/// Entry point + router for the withdrawal flow:
/// amount + account -> review -> PIN gate -> result.
/// Pops with `true` once a withdrawal was submitted.
class WalletWithdrawalFlowScreen extends StatefulWidget {
  const WalletWithdrawalFlowScreen({
    super.key,
    required this.availableKobo,
    this.pendingKobo = 0,
    this.walletApi,
    this.accessToken,
    this.gateway,
  });

  final int availableKobo;
  final int pendingKobo;
  final WalletApi? walletApi;
  final String? accessToken;
  final WalletWithdrawalGateway? gateway;

  @override
  State<WalletWithdrawalFlowScreen> createState() =>
      _WalletWithdrawalFlowScreenState();
}

class _WalletWithdrawalFlowScreenState
    extends State<WalletWithdrawalFlowScreen> {
  WalletWithdrawalController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    _controller = WalletWithdrawalController(
      gateway:
          widget.gateway ??
          resolveWithdrawalGateway(
            context,
            walletApi: widget.walletApi,
            accessToken: widget.accessToken,
          ),
      availableKobo: widget.availableKobo,
      pendingKobo: widget.pendingKobo,
    )..load();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller!;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        return switch (controller.status) {
          WalletWithdrawalStatus.enterAmount ||
          WalletWithdrawalStatus.selectAccount => WalletWithdrawAmountView(
            controller: controller,
          ),
          WalletWithdrawalStatus.authorize ||
          WalletWithdrawalStatus.submitting => WalletWithdrawAuthorizeView(
            controller: controller,
          ),
          WalletWithdrawalStatus.success => WalletWithdrawResultView(
            withdrawal: controller.result,
            account: controller.selectedAccount,
            onGoToHistory: () => Navigator.of(context).pop(true),
          ),
        };
      },
    );
  }
}
