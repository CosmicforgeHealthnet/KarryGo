import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/wallet_models.dart';

/// Adds thousands commas to a raw amount like "50000.5" -> "50,000.5".
String formatAmountInput(String raw) {
  final clean = raw.replaceAll(',', '');
  if (clean.isEmpty) return '';
  final dot = clean.indexOf('.');
  final whole = dot == -1 ? clean : clean.substring(0, dot);
  final rest = dot == -1 ? '' : clean.substring(dot);
  final grouped = whole.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return '$grouped$rest';
}

/// Keeps digits and one dot (two decimals at most) and shows commas.
class _AmountFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var raw = newValue.text.replaceAll(',', '');
    if (!RegExp(r'^\d{0,9}(\.\d{0,2})?$').hasMatch(raw)) return oldValue;
    if (raw.startsWith('.')) raw = '0$raw';
    raw = raw.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    final text = formatAmountInput(raw);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// Amount entry shared by funding and withdrawals: a large centred number
/// with the naira sign beside it and commas as you type. [onChanged] gets the
/// plain number (no commas).
class WalletMoneyField extends StatelessWidget {
  const WalletMoneyField({
    super.key,
    required this.controller,
    required this.onChanged,
    this.enabled = true,
    this.caption,
    this.error,
  });
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final bool enabled;
  final String? caption;

  /// Shown in red in place of the caption.
  final String? error;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const size = 36.0;
    TextStyle big(Color color) => TextStyle(
      fontFamily: 'Inter',
      fontSize: size,
      fontWeight: FontWeight.w700,
      letterSpacing: -.9,
      color: color,
    );
    final empty = controller.text.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Amount',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              '₦',
              style: big(empty ? scheme.onSurfaceVariant : scheme.onSurface),
            ),
            const SizedBox(width: 4),
            Flexible(
              child: IntrinsicWidth(
                child: TextField(
                  controller: controller,
                  enabled: enabled,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  textInputAction: TextInputAction.done,
                  inputFormatters: [_AmountFormatter()],
                  onChanged: (v) => onChanged(v.replaceAll(',', '')),
                  cursorColor: scheme.primary,
                  style: big(scheme.onSurface),
                  decoration: InputDecoration(
                    isCollapsed: true,
                    filled: false,
                    contentPadding: EdgeInsets.zero,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    errorBorder: InputBorder.none,
                    focusedErrorBorder: InputBorder.none,
                    hintText: '0',
                    hintStyle: big(scheme.onSurfaceVariant),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (error != null || caption != null) ...[
          const SizedBox(height: 10),
          Text(
            error ?? caption!,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: error != null ? scheme.error : scheme.onSurfaceVariant,
            ),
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
    alignment: WrapAlignment.center,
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
