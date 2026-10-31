import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';

import '../../models/wallet_models.dart';

/// Small pill showing a transaction's status, matching the mockup's
/// pending / success / failed chips.
class WalletStatusChip extends StatelessWidget {
  const WalletStatusChip({super.key, required this.status});

  final WalletTxnStatus status;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (status) {
      WalletTxnStatus.pending => (
        const Color(0xFFFCF3D9),
        const Color(0xFF8C651D),
      ),
      WalletTxnStatus.success => (
        const Color(0xFFEDF5EF),
        const Color(0xFF397660),
      ),
      WalletTxnStatus.failed => (
        const Color(0xFFF7E4E4),
        const Color(0xFFA34B51),
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: customerColor(context, bg, role: CustomerColorRole.surface),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: customerColor(
                context,
                fg,
                role: CustomerColorRole.surface,
              ),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            status.label,
            style: TextStyle(
              color: customerColor(
                context,
                fg,
                role: CustomerColorRole.foreground,
              ),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
