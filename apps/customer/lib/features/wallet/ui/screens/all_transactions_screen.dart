import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';

import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../auth/models/customer_auth_models.dart';
import '../../../support/data/support_api.dart';
import '../../models/wallet_models.dart';
import '../widgets/wallet_flow_scaffold.dart';
import '../widgets/wallet_transaction_tile.dart';
import 'transaction_details_screen.dart';

class AllTransactionsScreen extends StatefulWidget {
  const AllTransactionsScreen({
    super.key,
    required this.transactions,
    required this.session,
    required this.supportApi,
  });
  final List<WalletTransaction> transactions;
  final CustomerSession session;
  final SupportApi supportApi;
  @override
  State<AllTransactionsScreen> createState() => _AllTransactionsScreenState();
}

class _AllTransactionsScreenState extends State<AllTransactionsScreen> {
  int _filter = 0;
  @override
  Widget build(BuildContext context) {
    final transactions = widget.transactions
        .where(
          (txn) =>
              _filter == 0 || (_filter == 1 ? txn.isCredit : !txn.isCredit),
        )
        .toList();
    return WalletFlowScaffold(
      title: 'Activity',
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < 3; i++)
                    ChoiceChip(
                      label: Text(['All', 'Money in', 'Money out'][i]),
                      selected: _filter == i,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _filter = i),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: transactions.isEmpty
                ? const _Empty()
                : _GroupedList(
                    transactions: transactions,
                    onTap: (txn) => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => TransactionDetailsScreen(
                          txn: txn,
                          session: widget.session,
                          supportApi: widget.supportApi,
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _GroupedList extends StatelessWidget {
  const _GroupedList({required this.transactions, required this.onTap});
  final List<WalletTransaction> transactions;
  final ValueChanged<WalletTransaction> onTap;

  @override
  Widget build(BuildContext context) {
    final groups = groupTransactionsByDate(transactions);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        for (final group in groups) ...[
          _DateGroupHeader(label: group.label),
          const SizedBox(height: 10),
          ...group.items.map(
            (txn) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: WalletTransactionTile(txn: txn, onTap: () => onTap(txn)),
            ),
          ),
          const SizedBox(height: 20),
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

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    return Center(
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
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
