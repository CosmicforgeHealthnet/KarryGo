import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../core/format/money_format.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/motion/karryam_motion.dart';
import '../../../core/widgets/karryam_ui.dart';
import '../data/wallet_api.dart';
import 'add_bank_account_screen.dart';
import 'withdraw_screen.dart';

/// Wallet: balance, payout accounts and withdrawals.
class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key, required this.api});
  final WalletApi api;

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  WalletBalance? _balance;
  List<BankAccount>? _accounts;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final results = await Future.wait([
        widget.api.balance(),
        widget.api.bankAccounts(),
      ]);
      if (!mounted) return;
      setState(() {
        _balance = results[0] as WalletBalance;
        _accounts = results[1] as List<BankAccount>;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _open(Widget screen) async {
    final changed = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => screen));
    if (changed == true) _load();
  }

  Future<void> _remove(BankAccount account) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Remove this account?'),
        content: Text(account.masked),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.removeBankAccount(account.id);
      _load();
    } on ApiException catch (e) {
      if (mounted) showApiError(context, e);
    }
  }

  Future<void> _makeDefault(BankAccount account) async {
    try {
      await widget.api.setDefault(account.id);
      _load();
    } on ApiException catch (e) {
      if (mounted) showApiError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = KarryamColors.of(context);
    final balance = _balance;
    final accounts = _accounts;
    return KarryamPage(
      title: 'Wallet',
      subtitle: 'Your earnings and payouts',
      body: _error != null && balance == null
          ? KarryamPlaceholder.error(message: _error!, onRetry: _load)
          : balance == null || accounts == null
          ? const KarryamPlaceholder.loading()
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  _BalanceCard(
                    availableKobo: balance.availableKobo,
                    pendingKobo: balance.pendingKobo,
                    // Withdrawing needs both money and somewhere to send it.
                    // Opening the form with no account only to reject it at
                    // the end wastes the driver's time, so the reason is said
                    // up front instead.
                    disabledReason: balance.availableKobo <= 0
                        ? 'Earnings appear here once a trip is settled.'
                        : accounts.isEmpty
                        ? 'Add a payout account to withdraw.'
                        : null,
                    onWithdraw: () => _open(
                      WithdrawScreen(
                        api: widget.api,
                        availableKobo: balance.availableKobo,
                        accounts: accounts,
                      ),
                    ),
                  ),
                  const KarryamSectionTitle('Payout accounts'),
                  if (accounts.isEmpty)
                    KarryamPanel(
                      child: Row(
                        children: [
                          Icon(
                            Icons.account_balance_outlined,
                            color: colors.textMuted,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Add a bank account to withdraw your earnings.',
                              style: TextStyle(color: colors.textMuted),
                            ),
                          ),
                        ],
                      ),
                    ),
                  for (final account in accounts)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: KarryamPanel(
                        padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: colors.primaryTint,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Icon(
                                Icons.account_balance_outlined,
                                size: 19,
                                color: colors.primary,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    account.masked,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    account.accountName,
                                    style: TextStyle(
                                      color: colors.textMuted,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (account.isDefault)
                              const KarryamChip(
                                'Default',
                                tone: KarryamTone.good,
                              ),
                            PopupMenuButton<String>(
                              onSelected: (v) => v == 'default'
                                  ? _makeDefault(account)
                                  : _remove(account),
                              itemBuilder: (_) => [
                                if (!account.isDefault)
                                  const PopupMenuItem(
                                    value: 'default',
                                    child: Text('Make default'),
                                  ),
                                const PopupMenuItem(
                                  value: 'remove',
                                  child: Text('Remove'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () =>
                        _open(AddBankAccountScreen(api: widget.api)),
                    icon: const Icon(Icons.add),
                    label: const Text('Add bank account'),
                  ),
                ],
              ),
            ),
    );
  }
}

/// The wallet's hero card: what the driver has earned, and the one action on
/// it.
///
/// It stays on the brand gradient in both themes. That is deliberate rather
/// than an oversight: it is the one surface on the screen that should read as
/// a balance rather than as another list row, and inverting it in light mode
/// would leave the screen with no focal point. Everything around it is themed.
class _BalanceCard extends StatelessWidget {
  const _BalanceCard({
    required this.availableKobo,
    required this.pendingKobo,
    required this.disabledReason,
    required this.onWithdraw,
  });

  final int availableKobo;
  final int pendingKobo;

  /// Why withdrawing is unavailable, or null when it is available.
  final String? disabledReason;
  final VoidCallback onWithdraw;

  @override
  Widget build(BuildContext context) {
    const faint = Color(0xFFB5B5B5);
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: KarryamColors.of(context).radialBlue,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: KarryamColors.ink.withValues(alpha: .22),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.account_balance_wallet_outlined,
                size: 17,
                color: KarryamColors.teal,
              ),
              const SizedBox(width: 8),
              Text(
                'AVAILABLE TO WITHDRAW',
                style: TextStyle(
                  color: faint,
                  fontSize: 11,
                  letterSpacing: 1.4,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: KarryamCountUp(
              value: availableKobo,
              format: formatNaira,
              duration: const Duration(milliseconds: 1100),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 36,
                fontWeight: FontWeight.w700,
                height: 1.1,
              ),
            ),
          ),
          const SizedBox(height: 14),
          // Pending is always shown, including at zero. Hiding it meant a
          // driver whose fare had not settled yet saw no sign the money
          // existed, which reads as missing earnings rather than as a wait.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: .08),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Row(
              children: [
                const Icon(Icons.schedule_outlined, size: 15, color: faint),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    pendingKobo > 0
                        ? '${formatNaira(pendingKobo)} still settling'
                        : 'Nothing pending',
                    style: const TextStyle(color: faint, fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: disabledReason == null ? onWithdraw : null,
              icon: const Icon(Icons.arrow_outward, size: 18),
              label: const Text('Withdraw'),
              style: FilledButton.styleFrom(
                backgroundColor: KarryamColors.teal,
                foregroundColor: KarryamColors.ink,
                disabledBackgroundColor: Colors.white.withValues(alpha: .14),
                disabledForegroundColor: faint,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                ),
              ),
            ),
          ),
          if (disabledReason != null) ...[
            const SizedBox(height: 10),
            Text(
              disabledReason!,
              style: const TextStyle(color: faint, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}
