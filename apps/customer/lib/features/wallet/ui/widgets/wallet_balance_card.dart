import 'package:flutter/material.dart';
import '../../models/wallet_models.dart';

class WalletBalanceCard extends StatefulWidget {
  const WalletBalanceCard({
    super.key,
    required this.wallet,
    required this.onWithdraw,
  });
  final WalletSummary? wallet;
  final VoidCallback onWithdraw;
  @override
  State<WalletBalanceCard> createState() => _WalletBalanceCardState();
}

class _WalletBalanceCardState extends State<WalletBalanceCard> {
  bool _hidden = false;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? scheme.onSurface : const Color(0xFF092339);
    final muted = dark ? const Color(0xFFC4D9D6) : const Color(0xFF315C59);
    final showReserved =
        (widget.wallet?.escrowKobo ?? 0) > 0 ||
        (widget.wallet?.pendingKobo ?? 0) > 0;
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF164D46), Color(0xFF123C38)]
              : const [Color(0xFFB4EAE0), Color(0xFFD9F3E9)],
        ),
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Available balance',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: muted,
                  ),
                ),
              ),
              IconButton(
                tooltip: _hidden ? 'Show balance' : 'Hide balance',
                onPressed: () => setState(() => _hidden = !_hidden),
                icon: Icon(
                  _hidden
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 21,
                  color: ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _hidden
                ? '\u2022\u2022\u2022\u2022\u2022\u2022'
                : widget.wallet?.formattedBalance ?? '\u20a60.00',
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 38,
              height: 1.2,
              fontWeight: FontWeight.w600,
              letterSpacing: -1.5,
              color: ink,
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Icon(
                Icons.account_balance_wallet_outlined,
                size: 17,
                color: muted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Karryam wallet',
                  style: TextStyle(fontSize: 13, color: muted),
                ),
              ),
              Text(
                widget.wallet?.currency ?? 'NGN',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: muted,
                ),
              ),
            ],
          ),
          if (showReserved) ...[
            const SizedBox(height: 20),
            Divider(height: 1, color: ink.withValues(alpha: .15)),
            const SizedBox(height: 18),
            Wrap(
              spacing: 28,
              runSpacing: 16,
              children: [
                for (final entry in {
                  'On hold': widget.wallet?.formattedEscrow ?? '\u20a60.00',
                  'Pending': widget.wallet?.formattedPending ?? '\u20a60.00',
                }.entries)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.key,
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _hidden ? '\u2022\u2022\u2022\u2022' : entry.value,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: ink,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
