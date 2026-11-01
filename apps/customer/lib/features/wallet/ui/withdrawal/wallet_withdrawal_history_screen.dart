import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../data/wallet_withdrawal_gateway.dart';
import '../../models/wallet_models.dart';
import '../widgets/wallet_flow_scaffold.dart';
import '../widgets/wallet_status_chip.dart';

/// Withdrawal history (`GET /withdrawals?limit=50`) with live statuses.
class WalletWithdrawalHistoryScreen extends StatefulWidget {
  const WalletWithdrawalHistoryScreen({super.key, required this.gateway});
  final WalletWithdrawalGateway gateway;

  @override
  State<WalletWithdrawalHistoryScreen> createState() =>
      _WalletWithdrawalHistoryScreenState();
}

class _WalletWithdrawalHistoryScreenState
    extends State<WalletWithdrawalHistoryScreen> {
  List<CustomerWithdrawal> _items = const [];
  Map<String, BankAccount> _accounts = const {};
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
      final items = await widget.gateway.listWithdrawals();
      var accounts = _accounts;
      try {
        accounts = {
          for (final a in await widget.gateway.listBankAccounts()) a.id: a,
        };
      } on ApiException {
        // Account names are decoration; history still renders without them.
      }
      if (!mounted) return;
      setState(() {
        _items = items;
        _accounts = accounts;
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

  String _date(DateTime? d) {
    if (d == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return WalletFlowScaffold(
      title: 'Withdrawals',
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
          children: [
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error case final e?)
              JourneyNotice(e.message, tone: JourneyTone.error)
            else if (_items.isEmpty)
              const JourneyNotice('You have not made any withdrawals yet.')
            else
              for (final w in _items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: JourneyCard(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                formatKobo(w.amountKobo),
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                [
                                  if (_accounts[w.bankAccountId] case final a?)
                                    '${a.bankName} ${a.maskedNumber}',
                                  _date(w.createdAt),
                                ].where((s) => s.isNotEmpty).join('\n'),
                                style: customerTextStyle(
                                  context,
                                  journeyBody,
                                ).copyWith(fontSize: 13),
                              ),
                              if (w.failureReason case final r?) ...[
                                const SizedBox(height: 4),
                                Text(
                                  r,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            WalletStatusChip(status: w.status.chip),
                            const SizedBox(height: 4),
                            Text(
                              w.status.label,
                              style: customerTextStyle(
                                context,
                                journeyBody,
                              ).copyWith(fontSize: 12),
                            ),
                          ],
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
