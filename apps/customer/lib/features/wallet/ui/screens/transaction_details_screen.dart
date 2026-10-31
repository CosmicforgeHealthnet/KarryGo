import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../shared/design/customer_journey.dart';
import '../../../auth/models/customer_auth_models.dart';
import '../../../support/data/support_api.dart';
import '../../../support/ui/support_chat_screen.dart';
import '../../models/wallet_models.dart';
import '../widgets/wallet_flow_scaffold.dart';
import '../widgets/wallet_status_chip.dart';
import '../widgets/wallet_transaction_tile.dart';

class TransactionDetailsScreen extends StatelessWidget {
  const TransactionDetailsScreen({
    super.key,
    required this.txn,
    required this.session,
    required this.supportApi,
  });
  final WalletTransaction txn;
  final CustomerSession session;
  final SupportApi supportApi;

  @override
  Widget build(BuildContext context) => WalletFlowScaffold(
    title: 'Receipt',
    actions: [
      if (txn.reference.isNotEmpty)
        IconButton(
          tooltip: 'Copy reference',
          icon: const Icon(Icons.copy_rounded, size: 21),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: txn.reference));
            if (context.mounted) showJourneyToast(context, 'Reference copied');
          },
        ),
    ],
    body: ListView(
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 28),
      children: [
        JourneyCard(
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: customerColor(
                    context,
                    const Color(0xFFEDF5EF),
                    role: CustomerColorRole.surface,
                  ),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Icon(
                  txn.isCredit
                      ? Icons.south_west_rounded
                      : Icons.north_east_rounded,
                  size: 30,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                txn.title,
                textAlign: TextAlign.center,
                style: customerTextStyle(context, journeyBody),
              ),
              const SizedBox(height: 10),
              Text(
                txn.formattedAmount,
                textAlign: TextAlign.center,
                style: customerTextStyle(context, journeyTitle).copyWith(
                  fontSize: 34,
                  color: customerColor(
                    context,
                    txn.isCredit ? const Color(0xFF397660) : journeyInk,
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              WalletStatusChip(status: txn.status),
            ],
          ),
        ),
        const SizedBox(height: 20),
        JourneyCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Payment information',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: customerColor(
                    context,
                    journeyInk,
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _DetailRow(
                label: 'Date and time',
                value: formatTxnDateTime(txn.createdAt.toLocal()),
              ),
              Divider(
                height: 1,
                color: customerColor(
                  context,
                  Color(0xFFE4EAE6),
                  role: CustomerColorRole.border,
                ),
              ),
              _DetailRow(
                label: 'Reference',
                value: txn.reference.isEmpty ? 'Not provided' : txn.reference,
              ),
              Divider(
                height: 1,
                color: customerColor(
                  context,
                  Color(0xFFE4EAE6),
                  role: CustomerColorRole.border,
                ),
              ),
              _DetailRow(label: 'Currency', value: txn.currency),
              if (txn.description.isNotEmpty) ...[
                Divider(
                  height: 1,
                  color: customerColor(
                    context,
                    Color(0xFFE4EAE6),
                    role: CustomerColorRole.border,
                  ),
                ),
                _DetailRow(label: 'Description', value: txn.description),
              ],
            ],
          ),
        ),
        const SizedBox(height: 24),
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  SupportChatScreen(session: session, supportApi: supportApi),
            ),
          ),
          icon: const Icon(Icons.help_outline_rounded, size: 21),
          label: const Text('Get help with this transaction'),
          style: OutlinedButton.styleFrom(
            foregroundColor: customerColor(
              context,
              journeyInk,
              role: CustomerColorRole.foreground,
            ),
            padding: const EdgeInsets.symmetric(vertical: 17),
            side: BorderSide(
              color: customerColor(
                context,
                Color(0xFFD6E1DA),
                role: CustomerColorRole.border,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: customerColor(
              context,
              journeyMuted,
              role: CustomerColorRole.foreground,
            ),
          ),
        ),
        const SizedBox(height: 6),
        SelectableText(
          value,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 15,
            height: 1.5,
            fontWeight: FontWeight.w500,
            color: customerColor(
              context,
              journeyInk,
              role: CustomerColorRole.foreground,
            ),
          ),
        ),
      ],
    ),
  );
}
