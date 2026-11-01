import 'package:flutter/material.dart';

import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../models/wallet_models.dart';
import '../../state/wallet_withdrawal_controller.dart';
import '../widgets/wallet_flow_scaffold.dart';
import '../widgets/wallet_pin_dots.dart';

/// Transaction PIN gate. Enters the existing PIN, or creates + confirms one
/// when the customer has none (`GET /pin/status` -> `POST /pin`).
class WalletWithdrawAuthorizeView extends StatelessWidget {
  const WalletWithdrawAuthorizeView({super.key, required this.controller});
  final WalletWithdrawalController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final busy =
        c.status == WalletWithdrawalStatus.submitting ||
        c.pinPhase == WalletPinPhase.checking;
    final (title, caption) = switch (c.pinPhase) {
      WalletPinPhase.create => (
        'Create a transaction PIN',
        'Choose ${WalletWithdrawalController.pinLength} digits. You will use it to approve withdrawals.',
      ),
      WalletPinPhase.confirm => (
        'Confirm your PIN',
        'Enter the same ${WalletWithdrawalController.pinLength} digits again.',
      ),
      _ => (
        'Enter your PIN',
        'Approve ${c.amountDisplay} to ${c.selectedAccount?.bankName ?? 'your bank'}.',
      ),
    };
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !busy) c.back();
      },
      child: WalletFlowScaffold(
        title: 'Authorize',
        onBack: busy ? () {} : c.back,
        body: ListView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
          children: [
            JourneyHeading(title, caption: caption),
            const SizedBox(height: 24),
            WalletPinDots(
              length: c.pin.length,
              count: WalletWithdrawalController.pinLength,
            ),
            const SizedBox(height: 20),
            if (busy)
              const Center(child: CircularProgressIndicator())
            else if (c.pinError case final err?)
              JourneyNotice(err, tone: JourneyTone.error),
            const SizedBox(height: 24),
            _PinPad(
              enabled: !busy,
              onDigit: c.appendPin,
              onBackspace: c.backspacePin,
            ),
            const SizedBox(height: 12),
            Text(
              'Withdrawable ${formatKobo(c.availableKobo)}',
              textAlign: TextAlign.center,
              style: customerTextStyle(
                context,
                journeyBody,
              ).copyWith(fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

class _PinPad extends StatelessWidget {
  const _PinPad({
    required this.enabled,
    required this.onDigit,
    required this.onBackspace,
  });
  final bool enabled;
  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;

  @override
  Widget build(BuildContext context) {
    const keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '', '0', '<'];
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 1.9,
      children: [
        for (final k in keys)
          if (k.isEmpty)
            const SizedBox.shrink()
          else
            TextButton(
              key: ValueKey('pin-key-$k'),
              onPressed: !enabled
                  ? null
                  : (k == '<' ? onBackspace : () => onDigit(k)),
              child: k == '<'
                  ? const Icon(Icons.backspace_outlined)
                  : Text(
                      k,
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w600,
                        color: customerColor(
                          context,
                          journeyInk,
                          role: CustomerColorRole.foreground,
                        ),
                      ),
                    ),
            ),
      ],
    );
  }
}
