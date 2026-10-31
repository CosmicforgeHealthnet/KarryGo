import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/wallet_models.dart';

/// Amount entry shared by funding and withdrawals. Uses the native keyboard.
class WalletMoneyField extends StatelessWidget {
  const WalletMoneyField({
    super.key,
    required this.controller,
    required this.onChanged,
    this.enabled = true,
    this.caption,
  });
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final bool enabled;
  final String? caption;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Amount',
          style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          enabled: enabled,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: TextInputAction.done,
          inputFormatters: [
            TextInputFormatter.withFunction(
              (oldValue, newValue) =>
                  RegExp(r'^\d{0,9}(\.\d{0,2})?$').hasMatch(newValue.text)
                  ? newValue
                  : oldValue,
            ),
          ],
          onChanged: onChanged,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 40,
            fontWeight: FontWeight.w600,
            letterSpacing: -1.5,
            color: scheme.onSurface,
          ),
          decoration: InputDecoration(
            hintText: '0.00',
            prefixText: '\u20a6 ',
            prefixStyle: TextStyle(
              fontSize: 30,
              color: scheme.onSurfaceVariant,
            ),
            filled: false,
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            border: UnderlineInputBorder(
              borderSide: BorderSide(color: scheme.outlineVariant),
            ),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: scheme.outlineVariant),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: scheme.primary, width: 2),
            ),
          ),
        ),
        if (caption != null) ...[
          const SizedBox(height: 12),
          Text(
            caption!,
            style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

class WalletPresets extends StatelessWidget {
  const WalletPresets({
    super.key,
    required this.onSelected,
    required this.amountKobo,
    this.enabled = true,
  });
  final ValueChanged<int> onSelected;
  final int amountKobo;
  final bool enabled;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final amount in [1000, 2000, 5000, 10000])
        ChoiceChip(
          label: Text(formatKobo(amount * 100).replaceFirst('.00', '')),
          selected: amountKobo == amount * 100,
          showCheckmark: false,
          onSelected: enabled ? (_) => onSelected(amount) : null,
        ),
    ],
  );
}

class WalletBankTile extends StatelessWidget {
  const WalletBankTile({
    super.key,
    required this.account,
    this.onTap,
    this.selected = false,
  });
  final BankAccount account;
  final VoidCallback? onTap;
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      leading: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(
          Icons.account_balance_outlined,
          color: scheme.onSurface,
          size: 23,
        ),
      ),
      title: Text(
        account.bankName,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${account.accountName}\n${account.maskedNumber}',
        style: TextStyle(
          fontSize: 13,
          height: 1.6,
          color: scheme.onSurfaceVariant,
        ),
      ),
      isThreeLine: true,
      trailing: Icon(
        selected ? Icons.check_circle_rounded : Icons.chevron_right_rounded,
        color: selected ? scheme.primary : scheme.onSurfaceVariant,
      ),
      onTap: onTap,
    );
  }
}

class WalletReceiptRow extends StatelessWidget {
  const WalletReceiptRow(this.label, this.value, {super.key});
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 20),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(
              fontSize: 14,
              height: 1.4,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}
