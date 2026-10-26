import 'package:flutter/material.dart';

import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../../../wallet/models/wallet_models.dart';
import '../../models/storefront.dart';

String money(int minor) => formatKobo(minor);

const _titleStyle = TextStyle(color: CustomerFigmaColors.text, fontWeight: FontWeight.w700, fontSize: 16);

/// Plain white app bar used across the commerce screens.
PreferredSizeWidget commerceAppBar(BuildContext context, String title, {List<Widget>? actions}) {
  return AppBar(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.white,
    elevation: 0,
    leading: IconButton(
      icon: const Icon(Icons.arrow_back, color: CustomerFigmaColors.text),
      onPressed: () => Navigator.of(context).maybePop(),
    ),
    title: Text(title, style: _titleStyle),
    centerTitle: true,
    actions: actions,
  );
}

class CommerceSectionTitle extends StatelessWidget {
  const CommerceSectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(text, style: _titleStyle),
  );
}

class CommerceCard extends StatelessWidget {
  const CommerceCard({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.all(16)});

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(16),
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: CustomerFigmaColors.border),
        ),
        child: child,
      ),
    ),
  );
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, this.tone = PillTone.neutral});

  final String label;
  final PillTone tone;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (tone) {
      PillTone.good => (CustomerFigmaColors.successSoft, CustomerFigmaColors.success),
      PillTone.warning => (const Color(0xFFFFF4E0), const Color(0xFFB26A00)),
      PillTone.bad => (const Color(0xFFFDECEC), const Color(0xFFC62828)),
      PillTone.neutral => (CustomerFigmaColors.primaryPale, CustomerFigmaColors.primary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(20)),
      child: Text(label, style: TextStyle(color: foreground, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

enum PillTone { neutral, good, warning, bad }

/// Loading, empty and error placeholder with an optional retry.
class CommerceMessage extends StatelessWidget {
  const CommerceMessage({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.actionLabel,
    this.onAction,
  });

  const CommerceMessage.loading({super.key})
    : icon = null,
      title = '',
      body = null,
      actionLabel = null,
      onAction = null;

  final IconData? icon;
  final String title;
  final String? body;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    if (icon == null) return const Center(child: CircularProgressIndicator());
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: CustomerFigmaColors.muted),
            const SizedBox(height: 12),
            Text(title, textAlign: TextAlign.center, style: _titleStyle),
            if (body != null) ...[
              const SizedBox(height: 6),
              Text(body!, textAlign: TextAlign.center, style: const TextStyle(color: CustomerFigmaColors.muted)),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              FigmaSecondaryButton(label: actionLabel!, onPressed: onAction!),
            ],
          ],
        ),
      ),
    );
  }
}

class InlineError extends StatelessWidget {
  const InlineError(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFFFDECEC),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(message, style: const TextStyle(color: Color(0xFFC62828))),
  );
}

/// Bottom bar that opens the cart; hidden when the cart is empty.
class CartBar extends StatelessWidget {
  const CartBar({super.key, required this.itemCount, required this.totalMinor, required this.onTap});

  final int itemCount;
  final int totalMinor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (itemCount == 0) return const SizedBox.shrink();
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Material(
          color: CustomerFigmaColors.primary,
          borderRadius: BorderRadius.circular(28),
          child: InkWell(
            borderRadius: BorderRadius.circular(28),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Row(
                children: [
                  Text('$itemCount item${itemCount == 1 ? '' : 's'}',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  Text('View cart  ${money(totalMinor)}',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Media refs may be full URLs; anything else shows a neutral placeholder.
class CommerceImage extends StatelessWidget {
  const CommerceImage({super.key, required this.refs, this.size = 64, this.icon = Icons.storefront_rounded});

  final List<String> refs;
  final double size;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final url = refs.where((ref) => ref.startsWith('http')).firstOrNull;
    final placeholder = Container(
      width: size,
      height: size,
      color: CustomerFigmaColors.primaryPale,
      child: Icon(icon, color: CustomerFigmaColors.primary, size: size * 0.45),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: url == null
          ? placeholder
          : Image.network(url, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, _, _) => placeholder),
    );
  }
}

class StorefrontCard extends StatelessWidget {
  const StorefrontCard({super.key, required this.storefront, required this.onTap});

  final Storefront storefront;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = storefront;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: CommerceCard(
        onTap: onTap,
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            CommerceImage(refs: s.mediaRefs),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(s.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: _titleStyle),
                      ),
                      if (s.verifiedBrand) ...[
                        const SizedBox(width: 4),
                        const Icon(Icons.verified_rounded, size: 16, color: CustomerFigmaColors.success),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text('${s.addressLine1}, ${s.city}',
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: CustomerFigmaColors.muted, fontSize: 13)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      StatusPill(
                        s.canOrder ? 'Open' : (s.isOpen ? 'Not taking orders' : 'Closed'),
                        tone: s.canOrder ? PillTone.good : PillTone.bad,
                      ),
                      const SizedBox(width: 8),
                      Text(s.distanceLabel, style: const TextStyle(color: CustomerFigmaColors.muted, fontSize: 12)),
                    ],
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: CustomerFigmaColors.muted),
          ],
        ),
      ),
    );
  }
}

/// Quantity stepper used by item sheets and the cart.
class QuantityStepper extends StatelessWidget {
  const QuantityStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 1,
    this.max = 100,
    this.step = 1,
  });

  final int value;
  final ValueChanged<int>? onChanged;
  final int min;
  final int max;
  final int step;

  @override
  Widget build(BuildContext context) {
    Widget button(IconData icon, int next, bool enabled) => IconButton.filledTonal(
      onPressed: enabled && onChanged != null ? () => onChanged!(next) : null,
      icon: Icon(icon, size: 18),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(Icons.remove, value - step, value - step >= min),
        SizedBox(
          width: 36,
          child: Text('$value', textAlign: TextAlign.center, style: _titleStyle),
        ),
        button(Icons.add, value + step, value + step <= max),
      ],
    );
  }
}

/// One choice out of a list of options, laid out as radio rows.
class ChoiceList<T> extends StatelessWidget {
  const ChoiceList({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final List<T> options;
  final T? selected;
  final ValueChanged<T> onChanged;
  final String Function(T option) title;
  final String Function(T option)? subtitle;
  final Widget? Function(T option)? trailing;

  @override
  Widget build(BuildContext context) {
    return RadioGroup<T>(
      groupValue: selected,
      onChanged: (value) {
        if (value != null) onChanged(value);
      },
      child: Column(
        children: [
          for (final option in options)
            RadioListTile<T>(
              contentPadding: EdgeInsets.zero,
              value: option,
              title: Text(title(option)),
              subtitle: subtitle == null ? null : Text(subtitle!(option)),
              secondary: trailing?.call(option),
            ),
        ],
      ),
    );
  }
}
