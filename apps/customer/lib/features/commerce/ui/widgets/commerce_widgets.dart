import '../../data/commerce_media.dart';
import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';

import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../../../wallet/models/wallet_models.dart';
import '../../models/storefront.dart';

/// ₦3,600, or ₦1,250.50 when there are kobo.
String money(int minor) => formatKobo(minor).replaceFirst(RegExp(r'\.00$'), '');

const _titleStyle = TextStyle(
  color: CustomerFigmaColors.text,
  fontWeight: FontWeight.w700,
  fontSize: 18,
);

/// Plain white app bar used across the commerce screens.
PreferredSizeWidget commerceAppBar(
  BuildContext context,
  String title, {
  List<Widget>? actions,
}) {
  return customerAppBar(context, title, actions: actions);
}

class CommerceSectionTitle extends StatelessWidget {
  const CommerceSectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(text, style: customerTextStyle(context, _titleStyle)),
  );
}

class CommerceCard extends StatelessWidget {
  const CommerceCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Material(
    color: customerColor(
      context,
      Colors.white,
      role: CustomerColorRole.surface,
    ),
    borderRadius: BorderRadius.circular(16),
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: customerColor(
              context,
              CustomerFigmaColors.border,
              role: CustomerColorRole.border,
            ),
          ),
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
      PillTone.good => (
        CustomerFigmaColors.successSoft,
        CustomerFigmaColors.success,
      ),
      PillTone.warning => (const Color(0xFFFFF4E0), const Color(0xFFB26A00)),
      PillTone.bad => (const Color(0xFFFDECEC), const Color(0xFFC62828)),
      PillTone.neutral => (
        CustomerFigmaColors.primaryPale,
        const Color(0xFF009595),
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: customerColor(
          context,
          background,
          role: CustomerColorRole.surface,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: customerColor(
            context,
            foreground,
            role: CustomerColorRole.foreground,
          ),
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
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
            CustomerIcon(
              onAction != null ? CustomerSymbol.alert : CustomerSymbol.shop,
              size: 64,
              color: customerColor(
                context,
                onAction != null ? const Color(0xFF9D352F) : journeyInk,
                role: CustomerColorRole.foreground,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: customerTextStyle(context, _titleStyle),
            ),
            if (body != null) ...[
              const SizedBox(height: 6),
              Text(
                body!,
                textAlign: TextAlign.center,
                style: customerTextStyle(context, journeyBody),
              ),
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

/// Inline notice for commerce screens. Defaults to the error tone; pass
/// [tone] for guidance ([JourneyTone.info]), something that needs attention
/// ([JourneyTone.warning]) or a confirmation ([JourneyTone.success]).
class InlineError extends StatelessWidget {
  const InlineError(this.message, {super.key, this.tone = JourneyTone.error});

  final String message;
  final JourneyTone tone;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: JourneyNotice(message, tone: tone),
  );
}

/// Bottom bar that opens the cart; hidden when the cart is empty.
class CartBar extends StatelessWidget {
  const CartBar({
    super.key,
    required this.itemCount,
    required this.totalMinor,
    required this.onTap,
  });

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
          color: customerColor(
            context,
            CustomerFigmaColors.primary,
            role: CustomerColorRole.surface,
          ),
          borderRadius: BorderRadius.circular(28),
          child: InkWell(
            borderRadius: BorderRadius.circular(28),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Row(
                children: [
                  Text(
                    '$itemCount item${itemCount == 1 ? '' : 's'}',
                    style: TextStyle(
                      color: customerColor(
                        context,
                        CustomerFigmaColors.text,
                        role: CustomerColorRole.button,
                      ),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    'View cart  ${money(totalMinor)}',
                    style: TextStyle(
                      color: customerColor(
                        context,
                        CustomerFigmaColors.text,
                        role: CustomerColorRole.button,
                      ),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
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
  const CommerceImage({
    super.key,
    required this.refs,
    this.size = 64,
    this.icon = Icons.storefront_rounded,
  });

  final List<String> refs;
  final double size;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final url = CommerceMedia.firstLoadable(refs);
    final placeholder = Container(
      width: size,
      height: size,
      color: customerColor(
        context,
        CustomerFigmaColors.primaryPale,
        role: CustomerColorRole.surface,
      ),
      child: CustomerIcon(
        icon == Icons.restaurant_rounded
            ? CustomerSymbol.food
            : CustomerSymbol.shop,
        size: size * 0.45,
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: url == null
          ? placeholder
          : CommerceMedia.image(
              url,
              width: size,
              height: size,
              fallback: placeholder,
            ),
    );
  }
}

class StorefrontCard extends StatelessWidget {
  const StorefrontCard({
    super.key,
    required this.storefront,
    required this.onTap,
  });

  final Storefront storefront;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = storefront;
    final food = s.capabilities.any(
      (c) => c == 'RESTAURANT' || c == 'FAST_FOOD',
    );
    final image = CommerceMedia.firstLoadable(s.mediaRefs);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
        color: customerColor(
          context,
          Colors.white,
          role: CustomerColorRole.surface,
        ),
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 110,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: image == null
                          ? DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: food
                                      ? [
                                          const Color(0xFFF5E7CE),
                                          const Color(0xFFE6EDD8),
                                        ]
                                      : [
                                          const Color(0xFFDDEDED),
                                          const Color(0xFFE8E3F3),
                                        ],
                                ),
                              ),
                              child: Center(
                                child: CustomerIcon(
                                  food
                                      ? CustomerSymbol.food
                                      : CustomerSymbol.shop,
                                  size: 58,
                                ),
                              ),
                            )
                          : CommerceMedia.image(
                              image,
                              fallback: Center(
                                child: CustomerIcon(
                                  food
                                      ? CustomerSymbol.food
                                      : CustomerSymbol.shop,
                                  size: 58,
                                ),
                              ),
                            ),
                    ),
                    Positioned(
                      left: 14,
                      top: 14,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: customerColor(
                            context,
                            Colors.white,
                            role: CustomerColorRole.surface,
                          ),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          s.canOrder
                              ? 'Open now'
                              : s.isOpen
                              ? 'Orders paused'
                              : 'Closed now',
                          style: TextStyle(
                            color: customerColor(
                              context,
                              s.canOrder
                                  ? const Color(0xFF009595)
                                  : const Color(0xFF9E4C22),
                              role: CustomerColorRole.foreground,
                            ),
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(17),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.displayName,
                            style: TextStyle(
                              color: customerColor(
                                context,
                                CustomerFigmaColors.text,
                                role: CustomerColorRole.foreground,
                              ),
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.4,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            s.description.isEmpty
                                ? '${s.addressLine1}, ${s.city}'
                                : s.description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: customerColor(
                                context,
                                CustomerFigmaColors.muted,
                                role: CustomerColorRole.foreground,
                              ),
                              fontSize: 12,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 11),
                          Row(
                            children: [
                              const CustomerIcon(CustomerSymbol.pin, size: 14),
                              const SizedBox(width: 5),
                              Text(
                                s.distanceLabel,
                                style: TextStyle(
                                  color: customerColor(
                                    context,
                                    CustomerFigmaColors.muted,
                                    role: CustomerColorRole.foreground,
                                  ),
                                  fontSize: 11,
                                ),
                              ),
                              if (s.verifiedBrand) ...[
                                const SizedBox(width: 14),
                                const CustomerIcon(
                                  CustomerSymbol.shield,
                                  size: 14,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'Verified',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: customerColor(
                                      context,
                                      CustomerFigmaColors.muted,
                                      role: CustomerColorRole.foreground,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    const CustomerIcon(CustomerSymbol.arrow, size: 21),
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
    Widget button(IconData icon, int next, bool enabled) => IconButton(
      tooltip: next < value ? 'Decrease quantity' : 'Increase quantity',
      style: IconButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.onSurface,
        backgroundColor: customerColor(
          context,
          const Color(0xFFEDF2F2),
          role: CustomerColorRole.surface,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      onPressed: enabled && onChanged != null ? () => onChanged!(next) : null,
      icon: Icon(icon, size: 18),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(Icons.remove, value - step, value - step >= min),
        SizedBox(
          width: 26,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: customerTextStyle(context, _titleStyle),
          ),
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
