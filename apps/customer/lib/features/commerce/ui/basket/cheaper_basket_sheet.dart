import 'package:flutter/material.dart';

import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../../models/basket.dart';
import '../../models/cart.dart';
import '../../state/commerce_controller.dart';
import '../widgets/commerce_widgets.dart';

/// Looks for a cheaper way to buy the shop cart and lets the customer swap
/// to it. Returns true when the cart was replaced.
Future<bool> showCheaperBasketSheet(
  BuildContext context, {
  required CommerceController controller,
  required Cart cart,
}) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: customerColor(
        context,
        Colors.white,
        role: CustomerColorRole.surface,
      ),
      builder: (_) => _CheaperBasketSheet(controller: controller, cart: cart),
    ) ??
    false;

class _CheaperBasketSheet extends StatefulWidget {
  const _CheaperBasketSheet({required this.controller, required this.cart});

  final CommerceController controller;
  final Cart cart;

  @override
  State<_CheaperBasketSheet> createState() => _CheaperBasketSheetState();
}

class _CheaperBasketSheetState extends State<_CheaperBasketSheet> {
  late final Future<BasketOptimization> _result = widget.controller
      .optimizeShopCart();
  BasketVariant? _selected;
  bool _accepting = false;

  Future<void> _accept() async {
    final variant = _selected;
    if (variant == null || _accepting) return;
    setState(() => _accepting = true);
    final ok = await widget.controller.acceptBasket(variant.proposalId);
    if (!mounted) return;
    setState(() => _accepting = false);
    if (ok) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.cart.estimatedSubtotalMinor;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: FutureBuilder<BasketOptimization>(
          future: _result,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const SizedBox(
                height: 220,
                child: CommerceMessage.loading(),
              );
            }
            if (snapshot.hasError) {
              return _message(
                'Could not compare prices',
                CommerceController.errorMessage(snapshot.error!),
              );
            }
            final cheaper = snapshot.data!.cheaperThan(current);
            if (cheaper.isEmpty) {
              return _message(
                'You already have the best price',
                'We could not find a cheaper way to buy these items right now.',
              );
            }
            _selected ??= cheaper.first;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'A cheaper basket',
                  style: customerTextStyle(context, journeyTitle),
                ),
                const SizedBox(height: 6),
                Text(
                  'Same quantities. Delivery is confirmed at checkout.',
                  style: customerTextStyle(context, journeyBody),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final variant in cheaper)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _VariantCard(
                            variant: variant,
                            savingMinor:
                                current - variant.merchandiseTotalMinor,
                            selected: identical(variant, _selected),
                            onTap: () => setState(() => _selected = variant),
                          ),
                        ),
                    ],
                  ),
                ),
                if (widget.controller.cartError != null)
                  InlineError(widget.controller.cartError!),
                const SizedBox(height: 8),
                FigmaPrimaryButton(
                  label: 'Use this basket',
                  isLoading: _accepting,
                  onPressed: _accepting ? null : _accept,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _message(String title, String body) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: customerTextStyle(context, journeyTitle)),
      const SizedBox(height: 8),
      Text(body, style: customerTextStyle(context, journeyBody)),
      const SizedBox(height: 16),
      FigmaSecondaryButton(
        label: 'Close',
        onPressed: () => Navigator.pop(context, false),
      ),
    ],
  );
}

class _VariantCard extends StatelessWidget {
  const _VariantCard({
    required this.variant,
    required this.savingMinor,
    required this.selected,
    required this.onTap,
  });

  final BasketVariant variant;
  final int savingMinor;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CommerceCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  variant.objectiveLabel,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              StatusPill('Save ${money(savingMinor)}', tone: PillTone.good),
              const SizedBox(width: 8),
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: customerColor(
                  context,
                  selected ? CustomerFigmaColors.primary : journeyMuted,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Items ${money(variant.merchandiseTotalMinor)} from '
            '${variant.vendorCount} shop${variant.vendorCount == 1 ? '' : 's'}',
            style: customerTextStyle(context, journeyBody),
          ),
          for (final swap in variant.swaps.take(4))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${swap.fromName.isEmpty ? 'An item' : swap.fromName} '
                '→ ${swap.toName}',
                style: customerTextStyle(
                  context,
                  journeyBody,
                ).copyWith(fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }
}
