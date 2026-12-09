import '../../../shared/design/customer_colors.dart';
import '../../../shared/design/customer_journey.dart';
import '../../../shared/design/customer_icons.dart';
import 'food/food_design.dart';
import 'food/food_cart_photo.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../../../core/config/customer_app_config.dart';
import '../models/orders.dart';
import 'commerce_delivery_code_card.dart';
import '../models/storefront.dart';
import '../state/commerce_order_controller.dart';
import '../../chat/ui/order_chat_actions.dart';
import 'cart_screen.dart';
import 'commerce_scope.dart';
import 'delivery_change_sheet.dart';
import 'report_problem_screen.dart';
import 'widgets/commerce_widgets.dart';

class OrderTrackingScreen extends StatefulWidget {
  const OrderTrackingScreen({
    super.key,
    required this.scope,
    required this.orderId,
    this.justPlaced = false,
  });

  final CommerceScope scope;
  final String orderId;
  final bool justPlaced;

  @override
  State<OrderTrackingScreen> createState() => _OrderTrackingScreenState();
}

class _OrderTrackingScreenState extends State<OrderTrackingScreen> {
  late final _order = CommerceOrderController(
    commerce: widget.scope.controller,
    orderId: widget.orderId,
  )..start();

  String _storeName(VendorOrder vendorOrder) {
    for (final domain in CommerceDomain.values) {
      for (final storefront
          in widget.scope.controller.storefronts(domain).storefronts) {
        if (storefront.branchId == vendorOrder.branchId) {
          return storefront.displayName;
        }
      }
    }
    return 'Shop';
  }

  Future<void> _cancel(VendorOrder vendorOrder) async {
    if (_order.acting) return;
    final confirm = await showJourneyConfirm(
      context,
      title: 'Cancel this order?',
      message: 'Cancel your order from ${_storeName(vendorOrder)}?',
      action: 'Cancel order',
      destructive: true,
    );
    if (!confirm || !mounted) return;
    final accepted = await _order.cancelVendorOrder(vendorOrder);
    if (!mounted) return;
    final current = _order.order?.vendorOrders
        .where((o) => o.id == vendorOrder.id)
        .firstOrNull;
    final cancelled = accepted && current?.status == 'CANCELLED';
    await showJourneyResponse(
      context,
      title: cancelled
          ? 'Order cancelled'
          : accepted
          ? 'Cancellation requested'
          : 'Could not cancel order',
      message: cancelled
          ? 'Your order from ${_storeName(vendorOrder)} has been cancelled. Check the payment section for any refund updates.'
          : accepted
          ? 'Your request was sent. Refresh the order to check its status.'
          : _order.error ?? 'Please try again.',
      error: !accepted,
    );
  }

  Future<void> _decideReplacement(
    SubstitutionCase item, {
    required bool accept,
  }) async {
    if (_order.acting) return;
    final saved = await _order.decideCase(item, accept: accept);
    if (!mounted) return;
    await showJourneyResponse(
      context,
      title: saved
          ? (accept ? 'Replacement accepted' : 'Refund preference saved')
          : 'Could not save your choice',
      message: saved
          ? (accept
                ? 'Your choice has been sent to the shop.'
                : 'Your choice has been recorded. Check the order for refund updates.')
          : _order.error ?? 'Please try again.',
      error: !saved,
    );
  }

  Future<void> _decideProposal(
    SubstitutionProposal proposal, {
    required bool approve,
  }) async {
    final saved = await _order.decideReplacement(proposal, approve: approve);
    if (!mounted) return;
    if (!saved && _order.change != null) return; // shown as a price card
    await showJourneyResponse(
      context,
      title: saved
          ? (approve ? 'Replacement approved' : 'Replacement declined')
          : 'Could not save your choice',
      message: saved
          ? 'Your choice has been sent to the shop.'
          : _order.error ?? 'Please try again.',
      error: !saved,
    );
  }

  Future<void> _decideChange({required bool approve}) async {
    final ok = await _order.decideChange(approve: approve);
    if (!mounted) return;
    await showJourneyResponse(
      context,
      title: ok
          ? (approve ? 'Change approved' : 'Order kept as it was')
          : 'Could not save your choice',
      message: ok
          ? (approve
                ? 'Your order has been updated. Any price difference is settled in your wallet.'
                : 'Nothing about your order has changed.')
          : _order.error ?? 'Please try again.',
      error: !ok,
    );
  }

  Future<void> _orderAgain(ParentOrder order) async {
    final skipped = await widget.scope.controller.orderAgain(order);
    if (!mounted) return;
    final domain = order.domain == CommerceDomain.shop.wire
        ? CommerceDomain.shop
        : CommerceDomain.food;
    if (skipped > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$skipped item${skipped == 1 ? ' is' : 's are'} no longer available and were left out.',
          ),
        ),
      );
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CartScreen(scope: widget.scope, domain: domain),
      ),
    );
  }

  @override
  void dispose() {
    _order.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _order,
      builder: (context, _) {
        final order = _order.order;
        return Scaffold(
          backgroundColor: customerColor(
            context,
            CustomerFigmaColors.surface,
            role: CustomerColorRole.surface,
          ),
          appBar: commerceAppBar(context, 'Your order'),
          body: order == null
              ? (_order.error != null
                    ? CommerceMessage(
                        icon: Icons.error_outline,
                        title: 'Could not load your order',
                        body: _order.error,
                        actionLabel: 'Try again',
                        onAction: _order.refresh,
                      )
                    : const CommerceMessage.loading())
              : RefreshIndicator(
                  onRefresh: _order.refresh,
                  child: _body(order),
                ),
        );
      },
    );
  }

  Widget _body(ParentOrder order) {
    final eta = _order.eta;
    final cases = _order.openCases;
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
      children: [
        _Banner(
          icon: order.anyNoRider
              ? Icons.info_outline
              : Icons.local_shipping_outlined,
          tone:
              order.anyNoRider ||
                  order.deliveryFailed ||
                  order.hasReturningDelivery ||
                  order.hasReturnedDelivery
              ? PillTone.warning
              : order.isTerminal
              ? PillTone.good
              : PillTone.neutral,
          title: order.deliveryProgressTitle,
          body: order.deliveryProgressMessage,
          action: order.anyNoRider
              ? FigmaPrimaryButton(
                  label: 'Order again',
                  onPressed: () => _orderAgain(order),
                )
              : null,
        ),
        if (order.activeRider case final rider?)
          _riderCard(rider, order.activeDelivery?.chatReference),
        ..._deliveryCodeCards(order),
        if (eta != null && eta.available && !order.isTerminal)
          _Banner(
            icon: Icons.schedule,
            tone: eta.delayed ? PillTone.warning : PillTone.neutral,
            title: 'Arriving ${_window(eta)}',
            body: eta.delayed ? 'Running a little late.' : null,
          ),
        if (_order.error != null) InlineError(_order.error!),
        if (_order.change case final change?)
          if (change.awaitingApproval)
            CommercialChangeCard(
              change: change,
              busy: _order.changing,
              onDecide: (approve) => _decideChange(approve: approve),
            ),
        for (final substitutionCase in cases) _caseCard(substitutionCase),
        for (final vendorOrder in order.vendorOrders)
          _vendorOrderCard(vendorOrder),
        const CommerceSectionTitle('Delivery details'),
        CommerceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(order.address),
              if (order.receiverName.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'Receiver: ${order.receiverName} (${order.receiverPhone})',
                  style: TextStyle(
                    color: customerColor(
                      context,
                      CustomerFigmaColors.muted,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
              ],
              if (order.deliveryChangeable && _order.change == null) ...[
                const SizedBox(height: 12),
                FigmaSecondaryButton(
                  label: 'Change delivery',
                  onPressed: () => showDeliveryChangeSheet(
                    context,
                    order: _order,
                    savedLocations: widget.scope.controller.loadSavedLocations,
                  ),
                ),
              ],
            ],
          ),
        ),
        const CommerceSectionTitle('Payment'),
        CommerceCard(
          child: Column(
            children: [
              _row('Items', order.productSubtotalMinor),
              _row('Delivery', order.deliverySubtotalMinor),
              if (order.feeSubtotalMinor > 0)
                _row('Service fee', order.feeSubtotalMinor),
              if (order.discountTotalMinor > 0)
                _row('Discount', -order.discountTotalMinor),
              const Divider(),
              _row('Order total', order.approvedTotalMinor, bold: true),
              for (final vendorOrder in order.vendorOrders)
                if (vendorOrder.refundAllocatedMinor > 0 &&
                    (vendorOrder.status == 'CANCELLED' ||
                        vendorOrder.status == 'REJECTED' ||
                        vendorOrder.status.contains('REFUND')))
                  _row(
                    'Refund (${_storeName(vendorOrder)})',
                    vendorOrder.refundAllocatedMinor,
                  ),
            ],
          ),
        ),
        const CommerceSectionTitle('Need help?'),
        if (_order.problems.isNotEmpty)
          for (final problem in _order.problems)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: CommerceCard(
                child: Row(
                  children: [
                    Expanded(child: Text(problem.categoryLabel)),
                    StatusPill(
                      problem.status.isEmpty ? 'Open' : problem.status,
                      tone: problem.status == 'resolved'
                          ? PillTone.good
                          : PillTone.neutral,
                    ),
                  ],
                ),
              ),
            ),
        FigmaSecondaryButton(
          label: 'Report a problem',
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ReportProblemScreen(
                orderController: _order,
                storeName: _storeName,
              ),
            ),
          ),
        ),
        if (order.isTerminal) ...[
          const SizedBox(height: 12),
          FigmaPrimaryButton(
            label: 'Order again',
            onPressed: () => _orderAgain(order),
          ),
        ],
      ],
    );
  }

  List<Widget> _deliveryCodeCards(ParentOrder order) {
    final seenMissions = <String>{};
    return [
      for (final vendorOrder in order.vendorOrders)
        if (vendorOrder.delivery case final delivery?
            when delivery.canShowDeliveryCode &&
                seenMissions.add(delivery.missionRef) &&
                (delivery.deliveryType == OrderDelivery.platformDelivery ||
                    delivery.deliveryType == OrderDelivery.vendorOwnedDelivery))
          CommerceDeliveryCodeCard(
            key: ValueKey(delivery.missionRef),
            missionRef: delivery.missionRef,
            accessToken: widget.scope.controller.accessToken,
            apiBaseUrl: CustomerAppConfig.fromEnvironment().dispatchApiBaseUrl,
            vendorOwned:
                delivery.deliveryType == OrderDelivery.vendorOwnedDelivery,
          ),
    ];
  }

  Widget _vendorOrderCard(VendorOrder vendorOrder) {
    final tone = switch (vendorOrder.status) {
      'CANCELLED' || 'REJECTED' => PillTone.bad,
      'DELIVERED' || 'COMPLETED' => PillTone.good,
      'SUBSTITUTION_REQUIRED' || 'AWAITING_CUSTOMER' => PillTone.warning,
      _ => PillTone.neutral,
    };
    final cancelled =
        vendorOrder.status == 'CANCELLED' || vendorOrder.status == 'REJECTED';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: CommerceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _storeName(vendorOrder),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 20,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: StatusPill(vendorOrder.statusLabel, tone: tone),
                ),
              ],
            ),
            if (!cancelled && vendorOrder.delivery?.isReturn != true) ...[
              const SizedBox(height: 12),
              _Progress(
                step: vendorOrder.progressStep,
                status: vendorOrder.status,
              ),
            ],
            const SizedBox(height: 12),
            for (final line in vendorOrder.lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    ...[
                      FoodOrderPhoto(
                        branchId: vendorOrder.branchId,
                        itemRef: line.itemRef,
                        label: line.name,
                        controller: widget.scope.controller,
                        domain: _order.order?.domain == 'FOOD'
                            ? CommerceDomain.food
                            : CommerceDomain.shop,
                        size: 48,
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(child: Text('${line.quantity} × ${line.name}')),
                    Text(
                      money(line.quotedTotalMinor),
                      style: customerTextStyle(context, journeyBody).copyWith(
                        color: customerColor(
                          context,
                          journeyInk,
                          role: CustomerColorRole.foreground,
                        ),
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            OrderChatActions(
              reference: vendorOrder.id,
              kind: 'CUSTOMER_VENDOR',
              label: 'Message ${_storeName(vendorOrder)}',
            ),
            if (vendorOrder.customerCancellable)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _order.acting ? null : () => _cancel(vendorOrder),
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  child: const Text('Cancel this order'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _riderCard(OrderRider rider, String? chatReference) {
    final muted = TextStyle(
      color: customerColor(
        context,
        CustomerFigmaColors.muted,
        role: CustomerColorRole.foreground,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: CommerceCard(
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: customerColor(
                context,
                CustomerFigmaColors.primaryPale,
                role: CustomerColorRole.surface,
              ),
              child: Icon(
                Icons.two_wheeler_rounded,
                color: customerColor(
                  context,
                  CustomerFigmaColors.darkGreenAlt,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    rider.displayName,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (rider.vehicle case final vehicle?)
                    Text(vehicle, style: muted),
                  if (rider.vehicle == null &&
                      !rider.displayName.toLowerCase().contains('rider'))
                    Text('Your rider', style: muted),
                ],
              ),
            ),
            if (chatReference != null)
              OrderChatActions(
                reference: chatReference,
                kind: 'CUSTOMER_RIDER',
              ),
          ],
        ),
      ),
    );
  }

  Widget _caseCard(SubstitutionCase substitutionCase) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: CommerceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.swap_horiz_rounded,
                  color: customerColor(
                    context,
                    Color(0xFFB26A00),
                    role: CustomerColorRole.foreground,
                  ),
                ),
                SizedBox(width: 8),
                Text(
                  'An item is short',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${_order.lineName(substitutionCase.orderLineId)}: '
              '${substitutionCase.unavailableQuantity} not available.',
            ),
            if (substitutionCase.reason.isNotEmpty)
              Text(
                substitutionCase.reason,
                style: TextStyle(
                  color: customerColor(
                    context,
                    CustomerFigmaColors.muted,
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
            if (substitutionCase.deadlineAt != null)
              Text(
                'Decide by ${_time(substitutionCase.deadlineAt!)}, or we apply your saved preference.',
                style: TextStyle(
                  color: customerColor(
                    context,
                    CustomerFigmaColors.muted,
                    role: CustomerColorRole.foreground,
                  ),
                  fontSize: 12,
                ),
              ),
            for (final proposal in _order.proposalsFor(substitutionCase))
              _proposalTile(proposal),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FigmaSecondaryButton(
                    label: 'Refund me',
                    onPressed: () =>
                        _decideReplacement(substitutionCase, accept: false),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FigmaPrimaryButton(
                    label: 'Accept replacement',
                    isLoading: _order.acting,
                    onPressed: _order.acting
                        ? null
                        : () => _decideReplacement(
                            substitutionCase,
                            accept: true,
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _proposalTile(SubstitutionProposal proposal) {
    final difference = proposal.priceDifferenceMinor;
    final muted = TextStyle(
      fontSize: 13,
      color: customerColor(
        context,
        CustomerFigmaColors.muted,
        role: CustomerColorRole.foreground,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: customerColor(
            context,
            const Color(0xFFF6F8F4),
            role: CustomerColorRole.surface,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Offered: ${proposal.proposedQuantity} × '
              '${proposal.replacementName.isEmpty ? 'a replacement' : proposal.replacementName}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              '${money(proposal.proposedPriceMinor)} · '
              '${difference == 0
                  ? 'same price'
                  : difference > 0
                  ? '${money(difference)} more'
                  : '${money(-difference)} less'}',
              style: muted,
            ),
            if (proposal.expiresAt != null)
              Text('Offer ends ${_time(proposal.expiresAt!)}', style: muted),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FigmaSecondaryButton(
                    label: 'Reject',
                    onPressed: () {
                      if (!_order.acting) {
                        _decideProposal(proposal, approve: false);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FigmaPrimaryButton(
                    label: 'Approve',
                    isLoading: _order.acting,
                    onPressed: _order.acting
                        ? null
                        : () => _decideProposal(proposal, approve: true),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, int minor, {bool bold = false}) {
    final style = TextStyle(
      fontSize: 16,
      fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(minor < 0 ? '-${money(-minor)}' : money(minor), style: style),
        ],
      ),
    );
  }

  String _window(OrderEta eta) {
    final latest = _time(eta.latest!);
    if (eta.earliest == null) return 'by $latest';
    return 'between ${_time(eta.earliest!)} and $latest';
  }

  String _time(DateTime time) => TimeOfDay.fromDateTime(time).format(context);
}

class _Progress extends StatelessWidget {
  const _Progress({required this.step, this.status = ''});
  final int step;
  final String status;
  @override
  Widget build(BuildContext context) {
    const labels = [
      'Placed',
      'Accepted by the shop',
      'Being prepared',
      'Ready for pickup',
      'With your rider',
      'Delivered',
    ];
    final current = switch (status) {
      'DELIVERED' || 'COMPLETED' => 5,
      'HANDED_OVER' || 'PICKED_UP' || 'DELIVERING' => 4,
      'READY' || 'READY_FOR_PICKUP' => 3,
      _ => step.clamp(0, 2),
    };
    return Column(
      children: [
        for (var i = 0; i < labels.length; i++)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 30,
                child: Column(
                  children: [
                    Container(
                      width: 21,
                      height: 21,
                      decoration: BoxDecoration(
                        color: customerColor(
                          context,
                          i < current
                              ? const Color(0xFFE2F1E6)
                              : i == current
                              ? foodGreen
                              : const Color(0xFFF1F4F0),
                          role: CustomerColorRole.surface,
                        ),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: customerColor(
                            context,
                            i <= current
                                ? const Color(0xFF6B9A82)
                                : const Color(0xFFDDE5DB),
                            role: CustomerColorRole.border,
                          ),
                        ),
                      ),
                      child: i < current
                          ? CustomerIcon(
                              CustomerSymbol.check,
                              size: 15,
                              color: customerColor(
                                context,
                                foodGreen,
                                role: CustomerColorRole.foreground,
                              ),
                            )
                          : i == current
                          ? Center(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: customerColor(
                                    context,
                                    Colors.white,
                                    role: CustomerColorRole.surface,
                                  ),
                                  shape: BoxShape.circle,
                                ),
                                child: SizedBox(width: 6, height: 6),
                              ),
                            )
                          : null,
                    ),
                    if (i < labels.length - 1)
                      Container(
                        width: 1,
                        height: 20,
                        color: customerColor(
                          context,
                          const Color(0xFFDDE5DB),
                          role: CustomerColorRole.surface,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 1, bottom: 18),
                  child: Text(
                    labels[i],
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: i == current
                          ? FontWeight.w700
                          : FontWeight.w400,
                      color: customerColor(
                        context,
                        i <= current ? journeyInk : journeyMuted,
                        role: CustomerColorRole.foreground,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.icon,
    required this.tone,
    required this.title,
    this.body,
    this.action,
  });

  final IconData icon;
  final PillTone tone;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final warning = tone == PillTone.warning || tone == PillTone.bad;
    final compact = icon == Icons.schedule;
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!compact) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: customerColor(
                  context,
                  warning ? const Color(0xFFFCF2E8) : const Color(0xFFEDF4EC),
                  role: CustomerColorRole.surface,
                ),
                borderRadius: BorderRadius.circular(18),
              ),
              child: warning
                  ? CustomerIcon(
                      CustomerSymbol.alert,
                      size: 28,
                      color: customerColor(
                        context,
                        Color(0xFF91652B),
                        role: CustomerColorRole.foreground,
                      ),
                    )
                  : const FoodSymbol('receipt', size: 28),
            ),
            const SizedBox(height: 18),
          ],
          Text(
            title,
            style: customerTextStyle(
              context,
              journeyTitle,
            ).copyWith(fontSize: compact ? 21 : 30),
          ),
          if (body != null) ...[
            const SizedBox(height: 11),
            Text(body!, style: customerTextStyle(context, journeyBody)),
          ],
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    );
  }
}
