import 'package:flutter/material.dart';
import '../../../mock/customer_mock_scope.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../models/wallet_models.dart';
import '../../state/wallet_funding_controller.dart';
import '../widgets/wallet_flow_scaffold.dart';
import '../widgets/wallet_money_form.dart';

class WalletFundAmountView extends StatefulWidget {
  const WalletFundAmountView({super.key, required this.controller});
  final WalletFundingController controller;
  @override
  State<WalletFundAmountView> createState() => _WalletFundAmountViewState();
}

class _WalletFundAmountViewState extends State<WalletFundAmountView> {
  late final TextEditingController _amount;
  bool _seeded = false;
  @override
  void initState() {
    super.initState();
    final amount = widget.controller.amountKobo;
    _amount = TextEditingController(
      text: amount == 0
          ? ''
          : formatAmountInput((amount / 100).toStringAsFixed(2)),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_seeded && CustomerMockScope.maybeOf(context) != null) {
      _seeded = true;
      if (widget.controller.amountKobo == 0) {
        _amount.text = '5,000';
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.controller.setAmountNaira(5000);
        });
      }
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _paymentInfo() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.payments_outlined, size: 36),
            const SizedBox(height: 20),
            const Text(
              'Pay with Paystack',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            const Text(
              'Choose from the payment methods available on the secure checkout page. Your wallet is credited after payment is confirmed.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, height: 1.6),
            ),
            const SizedBox(height: 24),
            JourneyButton(
              label: 'Got it',
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    final busy = c.status == WalletFundingStatus.initializing;
    return PopScope(
      canPop: !busy,
      child: WalletFlowScaffold(
        title: 'Add money',
        onBack: busy ? () {} : null,
        body: ListView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
          children: [
            WalletMoneyField(
              controller: _amount,
              enabled: !busy,
              onChanged: (value) => c.setAmountNaira(num.tryParse(value) ?? 0),
              caption:
                  'Minimum ${formatKobo(WalletFundingController.minAmountKobo)}',
            ),
            const SizedBox(height: 20),
            WalletPresets(
              amountKobo: c.amountKobo,
              enabled: !busy,
              onSelected: (amount) {
                _amount.text = formatAmountInput('$amount');
                c.setAmountNaira(amount);
              },
            ),
            const SizedBox(height: 36),
            Text(
              'Payment method',
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.credit_card_rounded, size: 24),
              ),
              title: const Text(
                'Paystack',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Choose how to pay at checkout',
                style: TextStyle(fontSize: 13),
              ),
              trailing: const Icon(Icons.info_outline_rounded, size: 21),
              onTap: _paymentInfo,
            ),
            const Divider(),
            if (c.error != null) ...[
              const SizedBox(height: 24),
              JourneyNotice(
                c.error!,
                title: 'Payment not confirmed',
                tone: JourneyTone.error,
              ),
            ],
            const SizedBox(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.lock_outline_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Payment details are entered securely on Paystack.',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        bottom: JourneyButton(
          label: busy ? 'Opening checkout...' : 'Continue to payment',
          onPressed: c.canSubmit && !busy ? c.startCheckout : null,
        ),
      ),
    );
  }
}
