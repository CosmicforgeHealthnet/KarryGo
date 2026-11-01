import '../../../shared/design/customer_colors.dart';
import '../../../shared/design/customer_tab_header.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../../../shared/design/customer_icons.dart';
import '../../../shared/design/customer_journey.dart';
import '../../auth/data/customer_auth_api.dart';
import '../../auth/models/customer_auth_models.dart';
import '../../profile/ui/customer_email_link_screen.dart';
import '../../support/data/support_api.dart';
import '../data/wallet_api.dart';
import '../models/wallet_models.dart';
import 'disputes/wallet_dispute_flow_screen.dart';
import 'funding/wallet_funding_flow_screen.dart';
import 'screens/all_transactions_screen.dart';
import 'screens/transaction_details_screen.dart';
import 'widgets/wallet_balance_card.dart';
import 'widgets/wallet_flow_scaffold.dart';
import 'widgets/wallet_transaction_tile.dart';
import 'withdrawal/wallet_withdrawal_flow_screen.dart';

class CustomerWalletScreen extends StatefulWidget {
  const CustomerWalletScreen({
    super.key,
    required this.session,
    required this.walletApi,
    required this.supportApi,
    this.authApi,
    this.onCustomerUpdated,
    this.embedded = false,
  });

  final CustomerSession session;
  final WalletApi walletApi;
  final SupportApi supportApi;

  /// When set, a customer without an email is offered the add-email flow
  /// before a card top-up instead of being sent to a checkout that fails.
  final CustomerAuthApi? authApi;

  /// Receives the customer once an email is verified, so the session updates.
  final ValueChanged<CustomerProfile>? onCustomerUpdated;
  final bool embedded;

  @override
  State<CustomerWalletScreen> createState() => _CustomerWalletScreenState();
}

class _CustomerWalletScreenState extends State<CustomerWalletScreen> {
  WalletSummary? _wallet;
  List<WalletTransaction> _transactions = [];
  bool _loading = true;
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final wallet = await widget.walletApi.getWallet(
        accessToken: widget.session.accessToken,
      );
      final txns = await widget.walletApi.getTransactions(
        accessToken: widget.session.accessToken,
      );
      if (!mounted) return;
      setState(() {
        _wallet = wallet;
        _transactions = txns;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  /// An email verified from this screen, used until the session catches up.
  String? _linkedEmail;

  Future<void> _openFunding() async {
    var email = _linkedEmail ?? widget.session.customer.email;
    final authApi = widget.authApi;
    if (email.trim().isEmpty && authApi != null) {
      if (!await showAddEmailForCardSheet(context) || !mounted) return;
      final updated = await openEmailLinkFlow(
        context,
        api: authApi,
        accessToken: widget.session.accessToken,
      );
      if (updated == null || updated.email.isEmpty || !mounted) return;
      widget.onCustomerUpdated?.call(updated);
      setState(() => _linkedEmail = updated.email);
      email = updated.email;
    }
    if (!mounted) return;
    final funded = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => WalletFundingFlowScreen(
          walletApi: widget.walletApi,
          accessToken: widget.session.accessToken,
          customerEmail: email,
        ),
      ),
    );
    if (funded == true && mounted) _load();
  }

  Future<void> _openWithdrawal() async {
    final submitted = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => WalletWithdrawalFlowScreen(
          availableKobo: _wallet?.availableKobo ?? 0,
          pendingKobo: _wallet?.pendingKobo ?? 0,
          walletApi: widget.walletApi,
          accessToken: widget.session.accessToken,
        ),
      ),
    );
    if (submitted == true && mounted) _load();
  }

  void _openDispute() {
    if (_transactions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No transactions to dispute.')),
      );
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .7,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(22, 4, 22, 18),
                child: Text(
                  'Which transaction do you need help with?',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: customerColor(
                      context,
                      journeyInk,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
                  itemCount: _transactions.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, index) => WalletTransactionTile(
                    txn: _transactions[index],
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => WalletDisputeFlowScreen(
                            session: widget.session,
                            supportApi: widget.supportApi,
                            transaction: _transactions[index],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openAllTransactions() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AllTransactionsScreen(
          transactions: _transactions,
          session: widget.session,
          supportApi: widget.supportApi,
        ),
      ),
    );
  }

  void _openTransaction(WalletTransaction txn) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TransactionDetailsScreen(
          txn: txn,
          session: widget.session,
          supportApi: widget.supportApi,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: customerColor(
        context,
        CustomerFigmaColors.surface,
        role: CustomerColorRole.surface,
      ),
      appBar: widget.embedded
          ? null
          : AppBar(
              backgroundColor: customerColor(
                context,
                CustomerFigmaColors.surface,
                role: CustomerColorRole.surface,
              ),
              elevation: 0,
              scrolledUnderElevation: 0,
              leading: CustomerBackButton(
                onPressed: () => Navigator.of(context).pop(),
              ),
              title: Text(
                'Wallet',
                style: TextStyle(
                  color: customerColor(
                    context,
                    CustomerFigmaColors.text,
                    role: CustomerColorRole.foreground,
                  ),
                  fontWeight: FontWeight.w800,
                  fontSize: 18,
                ),
              ),
            ),
      body: SafeArea(
        top: widget.embedded,
        bottom: false,
        child: Column(
          children: [
            if (widget.embedded)
              const CustomerTabHeader(
                key: ValueKey('wallet-fixed-header'),
                title: 'Wallet',
                subtitle: 'Balance and activity',
              ),
            Expanded(
              child: _loading
                  ? Center(
                      child: CircularProgressIndicator(
                        color: customerColor(
                          context,
                          CustomerFigmaColors.primary,
                          role: CustomerColorRole.surface,
                        ),
                      ),
                    )
                  : _error != null
                  ? _ErrorView(error: _error!, onRetry: _load)
                  : RefreshIndicator(
                      color: customerColor(
                        context,
                        CustomerFigmaColors.primary,
                        role: CustomerColorRole.surface,
                      ),
                      onRefresh: _load,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(22, 20, 22, 32),
                        children: [
                          WalletBalanceCard(
                            wallet: _wallet,
                            onWithdraw: _openWithdrawal,
                          ),
                          const SizedBox(height: 24),
                          _QuickActions(
                            onFund: _openFunding,
                            onWithdraw: _openWithdrawal,
                            onDispute: _openDispute,
                          ),
                          const SizedBox(height: 28),
                          WalletSectionLabel(
                            'Recent activity',
                            trailing: _transactions.isEmpty
                                ? null
                                : GestureDetector(
                                    onTap: _openAllTransactions,
                                    child: Text(
                                      'See all',
                                      style: TextStyle(
                                        color: customerColor(
                                          context,
                                          const Color(0xFF006E64),
                                          role: CustomerColorRole.foreground,
                                        ),
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                          ),
                          const SizedBox(height: 16),
                          if (_transactions.isEmpty)
                            const _EmptyTransactions()
                          else
                            _GroupedTransactionList(
                              transactions: _transactions.take(10).toList(),
                              onTap: _openTransaction,
                            ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({
    required this.onFund,
    required this.onWithdraw,
    required this.onDispute,
  });
  final VoidCallback onFund, onWithdraw, onDispute;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: _ActionIcon(
          icon: Icons.add_rounded,
          label: 'Add money',
          onTap: onFund,
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: _ActionIcon(
          icon: Icons.arrow_outward_rounded,
          label: 'Withdraw',
          onTap: onWithdraw,
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: _ActionIcon(
          icon: Icons.help_outline_rounded,
          label: 'Get help',
          onTap: onDispute,
        ),
      ),
    ],
  );
}

class _ActionIcon extends StatelessWidget {
  const _ActionIcon({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: customerColor(
      context,
      Colors.transparent,
      role: CustomerColorRole.surface,
    ),
    borderRadius: BorderRadius.circular(20),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 4),
        child: Column(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: Theme.of(
                  context,
                ).colorScheme.primary.withValues(alpha: .12),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 25,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Inter',
                color: customerColor(
                  context,
                  journeyInk,
                  role: CustomerColorRole.foreground,
                ),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _GroupedTransactionList extends StatelessWidget {
  const _GroupedTransactionList({
    required this.transactions,
    required this.onTap,
  });

  final List<WalletTransaction> transactions;
  final ValueChanged<WalletTransaction> onTap;

  @override
  Widget build(BuildContext context) {
    final groups = groupTransactionsByDate(transactions);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final group in groups) ...[
          _DateGroupHeader(label: group.label),
          const SizedBox(height: 8),
          ...group.items.map(
            (txn) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: WalletTransactionTile(txn: txn, onTap: () => onTap(txn)),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ],
    );
  }
}

class _DateGroupHeader extends StatelessWidget {
  const _DateGroupHeader({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          label,
          style: TextStyle(
            color: customerColor(
              context,
              CustomerFigmaColors.text,
              role: CustomerColorRole.foreground,
            ),
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}

class _EmptyTransactions extends StatelessWidget {
  const _EmptyTransactions();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 40),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CustomerIcon(CustomerSymbol.wallet, size: 42),
          SizedBox(height: 12),
          Text(
            'No transactions yet',
            style: TextStyle(
              color: customerColor(
                context,
                CustomerFigmaColors.text,
                role: CustomerColorRole.foreground,
              ),
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(height: 6),
          Text(
            'Fund your wallet to get started.',
            style: TextStyle(
              color: customerColor(
                context,
                CustomerFigmaColors.muted,
                role: CustomerColorRole.foreground,
              ),
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.error, required this.onRetry});
  final ApiException error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CustomerIcon(
              CustomerSymbol.alert,
              color: customerColor(
                context,
                Color(0xFFA34B51),
                role: CustomerColorRole.foreground,
              ),
              size: 40,
            ),
            const SizedBox(height: 16),
            Text(
              error.message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: customerColor(
                  context,
                  CustomerFigmaColors.text,
                  role: CustomerColorRole.foreground,
                ),
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 20),
            FigmaPrimaryButton(label: 'Try again', onPressed: onRetry),
          ],
        ),
      ),
    );
  }
}
