import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../../../auth/models/customer_auth_models.dart';
import '../../../support/data/support_api.dart';
import '../../models/wallet_models.dart';
import '../widgets/wallet_flow_scaffold.dart';
import '../widgets/wallet_transaction_tile.dart';
import '../widgets/wallet_success_view.dart';
import '../../../../shared/design/customer_journey.dart';

/// Log Disputes flow for a wallet transaction (mockup #3-#5).
///
/// Entered from a transaction, so the transaction is already selected. The user
/// picks a dispute type and a note, then we file a complaint via the existing
/// support/disputes service (`serviceType: 'wallet'`,
/// `bookingReference: <txn reference>`).
class WalletDisputeFlowScreen extends StatefulWidget {
  const WalletDisputeFlowScreen({
    super.key,
    required this.session,
    required this.supportApi,
    required this.transaction,
  });

  final CustomerSession session;
  final SupportApi supportApi;
  final WalletTransaction transaction;

  @override
  State<WalletDisputeFlowScreen> createState() =>
      _WalletDisputeFlowScreenState();
}

class _WalletDisputeFlowScreenState extends State<WalletDisputeFlowScreen> {
  static const _disputeTypes = [
    'Withdrawal not received',
    'Cancelled trip',
    'Incorrect amount charged',
    'Pending transaction',
    'Failed transaction',
  ];

  String? _selectedType;
  final _notesCtrl = TextEditingController();
  bool _submitting = false;
  ApiException? _error;

  @override
  void dispose() {
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final type = _selectedType;
    if (type == null) {
      setState(() {
        _error = const ApiException(
          code: ApiErrorCode.validationFailed,
          message: 'Please select a dispute type.',
          fields: [],
        );
      });
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await widget.supportApi.createComplaint(
        accessToken: widget.session.accessToken,
        serviceType: 'wallet',
        subject: type,
        description: _notesCtrl.text.trim().isEmpty
            ? 'Dispute for transaction ${widget.transaction.reference}: $type'
            : _notesCtrl.text.trim(),
        bookingReference: widget.transaction.reference,
      );
      if (mounted) {
        _showSuccess();
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _submitting = false;
      });
    }
  }

  void _showSuccess() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (context) => WalletSuccessView(
          title: 'Report sent',
          message:
              'Our support team will review this transaction. You can follow up through Support.',
          primaryLabel: 'Back to wallet',
          onPrimary: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return WalletFlowScaffold(
      title: 'Report a payment issue',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          Text('Let us help', style: customerTextStyle(context, journeyTitle)),
          const SizedBox(height: 10),
          Text(
            'Tell us what went wrong with this transaction.',
            style: customerTextStyle(context, journeyBody),
          ),
          const SizedBox(height: 26),
          const WalletSectionLabel('Selected transaction'),
          const SizedBox(height: 12),
          WalletTransactionTile(txn: widget.transaction),
          const SizedBox(height: 20),
          const WalletSectionLabel('What happened?'),
          const SizedBox(height: 12),
          ..._disputeTypes.map(
            (type) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _DisputeTypeTile(
                label: type,
                selected: _selectedType == type,
                onTap: () {
                  if (!_submitting) setState(() => _selectedType = type);
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
          _NotesField(controller: _notesCtrl),
          if (_error != null) ...[
            const SizedBox(height: 16),
            _ErrorBanner(message: _error!.message),
          ],
        ],
      ),
      bottom: FigmaPrimaryButton(
        label: 'Send report',
        isLoading: _submitting,
        onPressed: _submitting || _selectedType == null ? null : _submit,
      ),
    );
  }
}

class _DisputeTypeTile extends StatelessWidget {
  const _DisputeTypeTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: customerColor(
            context,
            Colors.white,
            role: CustomerColorRole.surface,
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: customerColor(
              context,
              selected
                  ? CustomerFigmaColors.primary
                  : CustomerFigmaColors.border,
              role: CustomerColorRole.border,
            ),
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: customerColor(
                    context,
                    CustomerFigmaColors.text,
                    role: CustomerColorRole.foreground,
                  ),
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: customerColor(
                  context,
                  selected ? const Color(0xFFE7F3EC) : Colors.white,
                  role: CustomerColorRole.surface,
                ),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: customerColor(
                    context,
                    selected
                        ? const Color(0xFF91BCA6)
                        : const Color(0xFFDCE5DF),
                    role: CustomerColorRole.border,
                  ),
                ),
              ),
              child: selected
                  ? Center(
                      child: CustomerIcon(
                        CustomerSymbol.check,
                        size: 18,
                        color: customerColor(
                          context,
                          Color(0xFF397660),
                          role: CustomerColorRole.foreground,
                        ),
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _NotesField extends StatelessWidget {
  const _NotesField({required this.controller});
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Additional details (optional)',
          style: TextStyle(
            color: customerColor(
              context,
              CustomerFigmaColors.text,
              role: CustomerColorRole.foreground,
            ),
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          maxLines: 4,
          decoration: InputDecoration(
            hintText: 'Tell us more about the issue…',
            filled: true,
            fillColor: customerColor(
              context,
              CustomerFigmaColors.field,
              role: CustomerColorRole.surface,
            ),
            contentPadding: const EdgeInsets.all(16),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(
                color: customerColor(
                  context,
                  CustomerFigmaColors.primary,
                  role: CustomerColorRole.border,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});
  final String message;
  @override
  Widget build(BuildContext context) =>
      JourneyNotice(message, title: 'Report not sent', tone: JourneyTone.error);
}
