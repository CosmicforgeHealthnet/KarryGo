import 'package:flutter/material.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../models/wallet_models.dart';
import '../../state/wallet_withdrawal_controller.dart';
import '../widgets/wallet_flow_scaffold.dart';
import '../widgets/wallet_money_form.dart';
import 'wallet_bank_accounts_screen.dart';
import 'wallet_withdrawal_history_screen.dart';

class WalletWithdrawAmountView extends StatefulWidget {
  const WalletWithdrawAmountView({super.key, required this.controller});
  final WalletWithdrawalController controller;
  @override
  State<WalletWithdrawAmountView> createState() =>
      _WalletWithdrawAmountViewState();
}

class _WalletWithdrawAmountViewState extends State<WalletWithdrawAmountView> {
  late final TextEditingController _amount;
  bool _reviewing = false;
  @override
  void initState() {
    super.initState();
    _amount = TextEditingController(text: widget.controller.amountText);
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _chooseBank() async {
    final controller = widget.controller;
    final bank = await showModalBottomSheet<BankAccount>(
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
              const Text(
                'Withdraw to',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
              for (final account in controller.bankAccounts)
                WalletBankTile(
                  account: account,
                  selected: controller.selectedAccount?.id == account.id,
                  onTap: () => Navigator.pop(context, account),
                ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Manage bank accounts'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (bank != null) {
      controller.selectAccount(bank);
    } else {
      await _manageAccounts();
    }
  }

  Future<void> _manageAccounts() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            WalletBankAccountsScreen(gateway: widget.controller.gateway),
      ),
    );
    if (mounted) await widget.controller.refreshAccounts();
  }

  void _openHistory() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            WalletWithdrawalHistoryScreen(gateway: widget.controller.gateway),
      ),
    );
  }

  Future<void> _review() async {
    final c = widget.controller;
    if (_reviewing || !c.amountValid || c.selectedAccount == null) return;
    FocusScope.of(context).unfocus();
    setState(() => _reviewing = true);
    final confirmed = await showModalBottomSheet<bool>(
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
              const Text(
                'Review withdrawal',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 24),
              Text(
                c.amountDisplay,
                style: const TextStyle(
                  fontSize: 36,
                  letterSpacing: -1,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              WalletBankTile(account: c.selectedAccount!),
              const Divider(),
              WalletReceiptRow(
                'Account number',
                c.selectedAccount!.accountNumber,
              ),
              WalletReceiptRow('From', 'Karryam wallet'),
              const SizedBox(height: 16),
              Text(
                'Next you will confirm with your transaction PIN. Bank transfers usually arrive within minutes but can take longer.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              JourneyButton(
                label: 'Confirm withdrawal',
                onPressed: () => Navigator.pop(context, true),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep editing'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _reviewing = false);
    if (confirmed == true) await c.startAuthorize();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    final busy = c.status == WalletWithdrawalStatus.submitting;
    return PopScope(
      canPop: !busy,
      child: WalletFlowScaffold(
        title: 'Withdraw',
        onBack: busy ? () {} : null,
        actions: [
          IconButton(
            tooltip: 'Withdrawal history',
            icon: const Icon(Icons.history_rounded),
            onPressed: _openHistory,
          ),
        ],
        body: ListView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
          children: [
            WalletMoneyField(
              controller: _amount,
              enabled: !busy,
              onChanged: c.setAmount,
              caption: c.pendingKobo > 0
                  ? 'Available ${formatKobo(c.availableKobo)} · ${formatKobo(c.pendingKobo)} pending'
                  : 'Available ${formatKobo(c.availableKobo)}',
            ),
            const SizedBox(height: 20),
            WalletPresets(
              amountKobo: c.amountKobo,
              enabled: !busy,
              onSelected: (amount) {
                _amount.text = '$amount';
                c.setAmount('$amount');
              },
            ),
            const SizedBox(height: 36),
            Text(
              'To bank account',
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            if (c.loading)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (c.loadError case final e?)
              JourneyNotice(e.message, tone: JourneyTone.error)
            else if (c.selectedAccount case final account?)
              WalletBankTile(account: account, onTap: busy ? null : _chooseBank)
            else
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.account_balance_outlined),
                title: const Text('Add a bank account'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: busy ? null : _manageAccounts,
              ),
            const Divider(),
            if (c.amountError case final err?)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: JourneyNotice(err, tone: JourneyTone.error),
              )
            else if (c.amountText.isNotEmpty && !c.amountValid)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  c.amountKobo > c.availableKobo
                      ? 'This is more than your available balance.'
                      : 'Enter at least \u20a6100.',
                  style: TextStyle(color: scheme.error, fontSize: 14),
                ),
              ),
            const SizedBox(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Only your available balance can be withdrawn. Money held for active trips stays in escrow.',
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
          label: busy ? 'Submitting...' : 'Review withdrawal',
          onPressed: c.canReview && !busy && !_reviewing ? _review : null,
        ),
      ),
    );
  }
}
