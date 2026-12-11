import 'package:flutter/material.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../wallet/data/wallet_api.dart';
import '../../wallet/models/wallet_models.dart';
import '../../wallet/ui/funding/wallet_funding_flow_screen.dart';

class JourneyReviewScreen extends StatefulWidget {
  const JourneyReviewScreen({
    super.key,
    required this.pickup,
    required this.dropoff,
    required this.amount,
    required this.service,
    required this.onBack,
    required this.onConfirm,
    required this.walletApi,
    required this.token,
    required this.email,
    required this.onWalletRefresh,
    this.balance,
    this.busy = false,
    this.error,
    this.reserveBeforeSearch = false,
    this.truck = false,
    this.notes = '',
    this.onNotes,
    this.packageSummary,
  });
  final String pickup, dropoff, service, email, notes;
  final String? token, error, packageSummary;
  final int amount;
  final int? balance;
  final bool busy, reserveBeforeSearch, truck;
  final VoidCallback onBack, onConfirm;
  final WalletApi walletApi;
  final Future<void> Function() onWalletRefresh;
  final ValueChanged<String>? onNotes;
  @override
  State<JourneyReviewScreen> createState() => _JourneyReviewScreenState();
}

class _JourneyReviewScreenState extends State<JourneyReviewScreen> {
  late final _notes = TextEditingController(text: widget.notes);
  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _fund() async {
    final token = widget.token;
    if (token == null) return;
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => WalletFundingFlowScreen(
          walletApi: widget.walletApi,
          accessToken: token,
          customerEmail: widget.email,
        ),
      ),
    );
    if (result == true) await widget.onWalletRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final short = w.balance != null && w.balance! < w.amount;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return JourneyPage(
      title: w.truck
          ? 'Review your move'
          : w.reserveBeforeSearch
          ? 'Review delivery'
          : 'Review ride',
      subtitle: '',
      step: w.truck ? 4 : 3,
      steps: w.truck ? 4 : 3,
      onBack: w.onBack,
      busy: w.busy,
      action: short
          ? 'Add money to continue'
          : '${w.truck
                ? 'Find a truck'
                : w.reserveBeforeSearch
                ? 'Find a rider'
                : 'Request ride'}  ·  ${formatKobo(w.amount)}',
      onAction: short
          ? _fund
          : w.amount > 0
          ? w.onConfirm
          : null,
      children: [
        _section(
          context,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      w.service,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Estimated fare',
                      style: TextStyle(fontSize: 13, color: muted),
                    ),
                  ],
                ),
              ),
              Text(
                formatKobo(w.amount),
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.6,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ],
          ),
        ),
        _section(
          context,
          title: 'Route',
          child: JourneyRoute(pickup: w.pickup, dropoff: w.dropoff),
        ),
        if (w.packageSummary != null)
          _section(
            context,
            title: 'Delivery details',
            child: Text(
              w.packageSummary!,
              style: const TextStyle(fontSize: 15, height: 1.6),
            ),
          ),
        _section(
          context,
          title: 'Pay with',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const CustomerIcon(CustomerSymbol.wallet, size: 24),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Karryam wallet',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          w.balance == null
                              ? 'Balance unavailable'
                              : formatKobo(w.balance!),
                          style: TextStyle(fontSize: 13, color: muted),
                        ),
                      ],
                    ),
                  ),
                  TextButton(onPressed: _fund, child: const Text('Add money')),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                w.reserveBeforeSearch
                    ? 'The fare is held in your wallet while we find a rider.'
                    : 'The fare is held when a driver accepts and charged when the trip is complete.',
                style: TextStyle(fontSize: 12, height: 1.5, color: muted),
              ),
            ],
          ),
        ),
        if (short)
          const JourneyNotice(
            'Add money to cover this booking.',
            tone: JourneyTone.warning,
          ),
        if (w.onNotes != null) ...[
          const SizedBox(height: 22),
          JourneyField(
            label: 'Driver note (optional)',
            controller: _notes,
            hint: 'For example, use the side entrance',
            maxLines: 2,
            onChanged: w.onNotes,
          ),
        ],
        if (w.error != null)
          JourneyNotice(
            w.error!,
            tone: JourneyTone.error,
            title: 'Booking could not continue',
          ),
      ],
    );
  }

  Widget _section(
    BuildContext context, {
    String? title,
    required Widget child,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[
            Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                letterSpacing: .3,
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
          ],
          child,
        ],
      ),
    );
  }
}
