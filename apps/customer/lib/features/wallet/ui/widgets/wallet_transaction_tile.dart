import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../models/wallet_models.dart';
import 'wallet_status_chip.dart';

class WalletTransactionTile extends StatelessWidget {
  const WalletTransactionTile({
    super.key,
    required this.txn,
    this.onTap,
    this.onGoToTrips,
  });
  final WalletTransaction txn;
  final VoidCallback? onTap, onGoToTrips;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = customerColor(
      context,
      txn.isCredit ? const Color(0xFF28735E) : journeyInk,
      role: CustomerColorRole.foreground,
    );
    return Material(
      color: scheme.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: .10),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  txn.isCredit
                      ? Icons.south_west_rounded
                      : Icons.north_east_rounded,
                  size: 22,
                  color: accent,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final wide =
                            constraints.maxWidth > 270 &&
                            MediaQuery.textScalerOf(context).scale(1) < 1.3;
                        final title = Text(
                          txn.title,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        );
                        final amount = Text(
                          txn.formattedAmount,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: accent,
                          ),
                        );
                        return wide
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: title),
                                  const SizedBox(width: 12),
                                  amount,
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  title,
                                  const SizedBox(height: 6),
                                  amount,
                                ],
                              );
                      },
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          formatTxnDate(txn.createdAt.toLocal()),
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        WalletStatusChip(status: txn.status),
                      ],
                    ),
                    if (onGoToTrips != null)
                      TextButton(
                        onPressed: onGoToTrips,
                        child: const Text('View trip'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _ordinal(int day) {
  if (day >= 11 && day <= 13) return '${day}th';
  return switch (day % 10) {
    1 => '${day}st',
    2 => '${day}nd',
    3 => '${day}rd',
    _ => '${day}th',
  };
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _formatDate(DateTime dt) {
  final h = dt.hour.toString().padLeft(2, '0');
  final m = dt.minute.toString().padLeft(2, '0');
  final s = dt.second.toString().padLeft(2, '0');
  return '${_ordinal(dt.day)} ${_months[dt.month - 1]} ${dt.year}, $h:$m:$s';
}

String formatTxnDate(DateTime dt) =>
    '${_months[dt.month - 1]} ${dt.day}, ${dt.year}';

String formatTxnDateTime(DateTime dt) => _formatDate(dt);

enum _DateGroup { today, yesterday, lastWeek, earlier }

_DateGroup _dateGroup(DateTime dt) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final txnDay = DateTime(dt.year, dt.month, dt.day);
  final diff = today.difference(txnDay).inDays;
  if (diff == 0) return _DateGroup.today;
  if (diff == 1) return _DateGroup.yesterday;
  if (diff <= 7) return _DateGroup.lastWeek;
  return _DateGroup.earlier;
}

String _dateGroupLabel(_DateGroup g) => switch (g) {
  _DateGroup.today => 'Today',
  _DateGroup.yesterday => 'Yesterday',
  _DateGroup.lastWeek => 'Last Week',
  _DateGroup.earlier => 'Earlier',
};

typedef TransactionGroup = ({String label, List<WalletTransaction> items});

List<TransactionGroup> groupTransactionsByDate(List<WalletTransaction> txns) {
  final map = <_DateGroup, List<WalletTransaction>>{};
  for (final txn in txns) {
    final g = _dateGroup(txn.createdAt.toLocal());
    (map[g] ??= []).add(txn);
  }
  final order = [
    _DateGroup.today,
    _DateGroup.yesterday,
    _DateGroup.lastWeek,
    _DateGroup.earlier,
  ];
  return [
    for (final g in order)
      if (map.containsKey(g)) (label: _dateGroupLabel(g), items: map[g]!),
  ];
}
