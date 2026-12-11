import 'widgets/checkout_delivery_summary.dart';
import '../../../shared/design/customer_colors.dart';
import 'food/food_cart_photo.dart';
import '../../../shared/design/customer_journey.dart';
import '../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../../wallet/ui/funding/wallet_funding_flow_screen.dart';
import '../models/checkout.dart';
import '../models/storefront.dart';
import '../state/commerce_controller.dart';
import 'commerce_scope.dart';
import 'order_tracking_screen.dart';
import 'widgets/commerce_widgets.dart';

/// Why a shop cannot deliver, in words a customer understands.
String deliveryReasonText(String code) => switch (code) {
  'NO_PROVIDER_AVAILABLE' =>
    'No riders are available near this shop right now. Try again in a few minutes.',
  'PICKUP_BRANCH_INACTIVE' || 'PICKUP_BRANCH_NOT_ACCEPTING_ORDERS' =>
    'This shop is not taking orders right now.',
  'DELIVERY_ADDRESS_REQUIRED' => 'Add a delivery address.',
  'OUT_OF_SERVICE_AREA' ||
  'ROUTE_DISTANCE_EXCEEDED' => 'Your address is too far from this shop.',
  'WEIGHT_EXCEEDED' ||
  'VOLUME_EXCEEDED' ||
  'PACKAGE_COUNT_EXCEEDED' ||
  'LARGE_LOAD_UNSUPPORTED' ||
  'SINGLE_PACKAGE_WEIGHT_EXCEEDED' ||
  'PACKAGE_DIMENSION_EXCEEDED' =>
    'This order is too large for one delivery. Remove some items and try again.',
  'TEMPERATURE_CONFLICT' || 'SEPARATION_CONFLICT' =>
    'Some items must travel separately. Order them separately.',
  'SLA_NOT_MET' =>
    'It cannot arrive in time with this delivery speed. Try another speed.',
  'LOGISTICS_AUTHORITY_UNAVAILABLE' =>
    'Delivery is temporarily unavailable. Please try again shortly.',
  _ => 'Delivery to this address is not available right now.',
};

class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key, required this.scope, required this.domain});

  final CommerceScope scope;
  final CommerceDomain domain;

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  final _coupon = TextEditingController();
  bool _navigated = false;

  CommerceController get _controller => widget.scope.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChange);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _controller.beginCheckout(widget.domain),
    );
  }

  void _onChange() {
    final checkout = _controller.checkout;
    if (checkout.step == CheckoutStep.placed &&
        checkout.order != null &&
        !_navigated &&
        mounted) {
      _navigated = true;
      final orderId = checkout.order!.id;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) => OrderTrackingScreen(
            scope: widget.scope,
            orderId: orderId,
            justPlaced: true,
          ),
        ),
        (route) => route.isFirst,
      );
    }
  }

  Future<bool> _leave() async {
    final checkout = _controller.checkout;
    if (checkout.step == CheckoutStep.paying) return false;
    if (checkout.step != CheckoutStep.placed) {
      await _controller.abandonCheckout();
    }
    return true;
  }

  Future<void> _topUp() async {
    final token = _controller.accessToken();
    if (token == null) return;
    final funded = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => WalletFundingFlowScreen(
          walletApi: _controller.walletApi,
          accessToken: token,
          customerEmail: _controller.customerEmail,
        ),
      ),
    );
    if (funded == true) await _controller.refreshWalletBalance();
  }

  @override
  void dispose() {
    _controller.removeListener(_onChange);
    _coupon.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _leave() && context.mounted) Navigator.of(context).pop();
      },
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final checkout = _controller.checkout;
          return Scaffold(
            backgroundColor: customerColor(
              context,
              CustomerFigmaColors.surface,
              role: CustomerColorRole.surface,
            ),
            appBar: commerceAppBar(context, 'Checkout'),
            body: switch (checkout.step) {
              CheckoutStep.idle || CheckoutStep.validating => const _Working(
                'Checking prices and stock…',
              ),
              CheckoutStep.planning => const _Working(
                'Planning your delivery…',
              ),
              CheckoutStep.quoting => const _Working(
                'Preparing your order summary…',
              ),
              CheckoutStep.paying ||
              CheckoutStep.placed => const _Working('Placing your order…'),
              CheckoutStep.needsCartChanges => _needsChanges(checkout),
              CheckoutStep.cannotDeliver => _cannotDeliver(checkout),
              CheckoutStep.failed => CommerceMessage(
                icon: Icons.error_outline,
                title: 'Checkout could not continue',
                body: checkout.error,
                actionLabel: 'Try again',
                onAction: () async {
                  await _controller.abandonCheckout();
                  await _controller.beginCheckout(widget.domain);
                },
              ),
              CheckoutStep.review => _review(checkout),
            },
            bottomNavigationBar: checkout.step == CheckoutStep.review
                ? _payBar(checkout)
                : null,
          );
        },
      ),
    );
  }

  Widget _needsChanges(CheckoutState checkout) {
    final session = checkout.session;
    final problems =
        session?.lines
            .where((line) => line.hasProblem || line.priceChanged)
            .toList() ??
        const [];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Some items need your attention',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          switch (session?.failureCode) {
            'STOCK_UNAVAILABLE' || 'RESERVATION_FAILED' =>
              'The shop does not have enough of these. Change the amount in your cart.',
            'LINE_NOT_SELLABLE' => 'Some items are no longer on sale.',
            _ => 'Your cart changed since you added these items.',
          },
          style: TextStyle(
            color: customerColor(
              context,
              CustomerFigmaColors.muted,
              role: CustomerColorRole.foreground,
            ),
          ),
        ),
        const SizedBox(height: 12),
        for (final line in problems)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              line.hasProblem
                  ? Icons.remove_shopping_cart_outlined
                  : Icons.price_change_outlined,
              color: customerColor(
                context,
                line.hasProblem
                    ? const Color(0xFFC62828)
                    : const Color(0xFFB26A00),
                role: CustomerColorRole.foreground,
              ),
            ),
            title: Text(line.displayName),
            subtitle: Text(
              line.hasProblem
                  ? (line.reasonDetail.isEmpty
                        ? 'Not available'
                        : '${line.reasonDetail}. You asked for ${line.quantity}.')
                  : 'Price is now ${money(line.unitPriceMinor)}',
            ),
          ),
        const SizedBox(height: 16),
        FigmaPrimaryButton(
          label: 'Back to cart',
          onPressed: () async {
            if (await _leave() && mounted) Navigator.of(context).pop();
          },
        ),
      ],
    );
  }

  Widget _cannotDeliver(CheckoutState checkout) {
    final groups = checkout.plan?.unserviceable ?? const [];
    final reasons = groups
        .map((group) => deliveryReasonText(group.reasonCode))
        .toSet();
    final muted = customerColor(
      context,
      CustomerFigmaColors.muted,
      role: CustomerColorRole.foreground,
    );
    final others = [
      for (final speed in DeliverySpeed.values)
        if (speed != checkout.speed) speed,
    ];
    // One centred group: what happened, the speeds still worth trying, and a
    // quiet way back. The screen stays balanced instead of top-heavy.
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight - 40),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: customerColor(
                    context,
                    const Color(0xFFEAF3F1),
                    role: CustomerColorRole.surface,
                  ),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.delivery_dining_outlined,
                  size: 34,
                  color: muted,
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'We cannot deliver this order',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              for (final reason
                  in reasons.isEmpty ? {deliveryReasonText('')} : reasons)
                Text(
                  reason,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, height: 1.4, color: muted),
                ),
              if (others.isNotEmpty) ...[
                const SizedBox(height: 28),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Try another delivery speed',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: muted,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                CommerceCard(
                  child: Column(
                    children: [
                      for (var i = 0; i < others.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            others[i].label,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            others[i].detail,
                            style: TextStyle(fontSize: 13, color: muted),
                          ),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: muted,
                          ),
                          onTap: () => _controller.changeSpeed(others[i]),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),
              TextButton(
                onPressed: () async {
                  if (await _leave() && mounted) {
                    Navigator.of(this.context).pop();
                  }
                },
                child: const Text('Back to cart'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _review(CheckoutState checkout) {
    final quote = checkout.quote!;
    final cart = _controller.cart(widget.domain);
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 8, 22, 28),
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const CustomerIcon(CustomerSymbol.pin, size: 24),
          title: const Text('Delivery address', style: TextStyle(fontSize: 13)),
          trailing: TextButton(
            onPressed: () async {
              if (await _leave() && mounted) Navigator.of(context).pop();
            },
            child: const Text('Change address'),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(
              quote.address,
              style: TextStyle(
                fontSize: 16,
                height: 1.4,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Divider(),
        const SizedBox(height: 18),
        const Text(
          'Order summary',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        if (cart != null)
          for (final item in cart.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                children: [
                  ...[
                    FoodCartPhoto(
                      item: item,
                      controller: _controller,
                      domain: widget.domain,
                      size: 58,
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Text(
                      '${item.quantity} × ${item.displayName}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    money(item.estimatedTotalMinor),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
        const Divider(),
        const SizedBox(height: 18),
        CheckoutDeliverySummary(missions: checkout.plan?.missions ?? const []),
        const SizedBox(height: 20),
        const Text(
          'Delivery speed',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final speed in DeliverySpeed.values)
              ChoiceChip(
                label: Text(speed.label),
                selected: checkout.speed == speed,
                onSelected: (_) => _controller.changeSpeed(speed),
                showCheckmark: false,
                labelStyle: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
                selectedColor: scheme.primary.withValues(alpha: .15),
                side: BorderSide(
                  color: checkout.speed == speed
                      ? scheme.primary
                      : Theme.of(context).dividerColor,
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          checkout.plan != null && checkout.plan!.estimatedMinutes > 0
              ? 'About ${checkout.plan!.estimatedMinutes} min · ${checkout.speed.detail}'
              : checkout.speed.detail,
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 22),
        const Divider(),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const CustomerIcon(CustomerSymbol.wallet),
          title: const Text(
            'Karryam wallet',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            checkout.walletBalanceMinor == null
                ? 'Balance unavailable'
                : 'Balance ${money(checkout.walletBalanceMinor!)}',
            style: const TextStyle(fontSize: 13),
          ),
          trailing: TextButton(
            onPressed: _topUp,
            child: const Text('Add money'),
          ),
        ),
        const Divider(),
        const SizedBox(height: 12),
        _row('Items', quote.productSubtotalMinor),
        _row('Delivery', quote.deliverySubtotalMinor),
        if (quote.feeSubtotalMinor > 0)
          _row('Service fee', quote.feeSubtotalMinor),
        if (quote.taxSubtotalMinor > 0) _row('Tax', quote.taxSubtotalMinor),
        if (quote.discountTotalMinor > 0)
          _row('Discount', -quote.discountTotalMinor),
        if (quote.subsidyTotalMinor > 0)
          _row('Delivery discount', -quote.subsidyTotalMinor),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          shape: const Border(),
          collapsedShape: const Border(),
          title: Text(
            checkout.couponCode == null
                ? 'Add a promo code'
                : 'Promo: ${checkout.couponCode}',
            style: const TextStyle(fontSize: 14),
          ),
          children: [
            TextField(
              controller: _coupon,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                hintText: 'Promo code',
                suffixIcon: TextButton(
                  onPressed: () {
                    _controller.applyCoupon(_coupon.text);
                    FocusScope.of(context).unfocus();
                  },
                  child: const Text('Apply'),
                ),
              ),
            ),
            if (checkout.couponCode != null)
              TextButton(
                onPressed: () {
                  _coupon.clear();
                  _controller.applyCoupon(null);
                },
                child: const Text('Remove code'),
              ),
          ],
        ),
        const Divider(),
        _row('Total', quote.finalPayableMinor, bold: true),
        if (quote.mayVary)
          Text(
            'Weighed items can change your total, up to ${money(quote.maxAuthorizedTotalMinor)}.',
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
        const SizedBox(height: 18),
        Text(
          'Your wallet is charged when you place the order. The restaurant confirms next, then a rider is assigned.',
          style: TextStyle(
            fontSize: 12,
            height: 1.6,
            color: scheme.onSurfaceVariant,
          ),
        ),
        if (checkout.walletShort)
          const InlineError(
            'Add money to your wallet to place this order.',
            tone: JourneyTone.warning,
          ),
        if (checkout.error != null) InlineError(checkout.error!),
      ],
    );
  }

  Widget _payBar(CheckoutState checkout) => Container(
    decoration: BoxDecoration(
      color: customerColor(
        context,
        Colors.white,
        role: CustomerColorRole.surface,
      ),
      border: Border(
        top: BorderSide(
          color: customerColor(
            context,
            Color(0xFFE7EDE6),
            role: CustomerColorRole.border,
          ),
        ),
      ),
    ),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Total',
                    style: customerTextStyle(context, journeyBody),
                  ),
                ),
                Text(
                  money(checkout.quote!.finalPayableMinor),
                  style: customerTextStyle(
                    context,
                    journeyTitle,
                  ).copyWith(fontSize: 24),
                ),
              ],
            ),
            const SizedBox(height: 14),
            JourneyButton(
              label: checkout.walletShort
                  ? 'Add money to continue'
                  : 'Place order',
              onPressed: checkout.walletShort ? _topUp : _controller.placeOrder,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _row(String label, int minor, {bool bold = false}) {
    final style = TextStyle(
      fontSize: 16,
      fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(minor < 0 ? '-${money(-minor)}' : money(minor), style: style),
        ],
      ),
    );
  }
}

class _Working extends StatelessWidget {
  const _Working(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircularProgressIndicator(),
        const SizedBox(height: 16),
        Text(
          message,
          style: TextStyle(
            color: customerColor(
              context,
              CustomerFigmaColors.muted,
              role: CustomerColorRole.foreground,
            ),
          ),
        ),
      ],
    ),
  );
}
