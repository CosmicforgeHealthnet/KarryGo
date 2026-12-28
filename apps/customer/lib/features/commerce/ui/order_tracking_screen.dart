import 'food_live_map.dart';
import 'own_rider_live_map.dart';
import '../../../shared/trip/tracking_layout.dart';
import 'checkout_schedule.dart';
import '../../../shared/design/customer_colors.dart';
import '../../../shared/design/customer_journey.dart';
import '../../../shared/design/customer_icons.dart';
import 'food/food_design.dart';
import 'food/food_cart_photo.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../../../core/config/customer_app_config.dart';
import '../data/commerce_delivery_handover_api.dart';
import 'order_rating.dart';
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
        final delivery = order == null ? null : _liveDelivery(order);
        if (order != null && delivery != null) {
          return TrackingScaffold(
            map: delivery.ownRiderOnMap
                ? OwnRiderLiveMap(delivery: delivery)
                : FoodLiveMap(
                    key: ValueKey('map-${delivery.missionRef}'),
                    missionRef: delivery.missionRef,
                    accessToken: widget.scope.controller.accessToken,
                    storeName: order.vendorOrders.isEmpty
                        ? null
                        : _storeName(order.vendorOrders.first),
                    shop: order.domain == CommerceDomain.shop.wire,
                    fill: true,
                  ),
            menu: [
              TrackingMenuItem(
                Icons.help_outline_rounded,
                'Get help',
                _openHelp,
              ),
            ],
            children: _content(order, sheet: true),
          );
        }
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
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
                    children: _content(order, sheet: false),
                  ),
                ),
        );
      },
    );
  }

  /// The delivery being tracked live on the map, while it is under way.
  OrderDelivery? _liveDelivery(ParentOrder order) {
    final delivery = order.activeDelivery;
    if (delivery != null && delivery.ownRiderOnMap && !order.isTerminal) {
      return delivery;
    }
    if (delivery == null ||
        !delivery.isPlatform ||
        delivery.missionRef.isEmpty ||
        order.isTerminal) {
      return null;
    }
    return delivery;
  }

  void _openHelp() => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) =>
          ReportProblemScreen(orderController: _order, storeName: _storeName),
    ),
  );

  /// One status line: what is happening and when it arrives. Problems
  /// (no rider, failed or returning delivery) keep their warning banner.
  Widget _status(ParentOrder order, OrderEta? eta) {
    final problem =
        order.anyNoRider ||
        order.deliveryFailed ||
        order.hasReturningDelivery ||
        order.hasReturnedDelivery;
    if (problem) {
      return _Banner(
        icon: order.anyNoRider
            ? Icons.info_outline
            : Icons.local_shipping_outlined,
        tone: PillTone.warning,
        title: order.deliveryProgressTitle,
        body: order.deliveryProgressMessage,
        action: order.anyNoRider
            ? FigmaPrimaryButton(
                label: 'Order again',
                onPressed: () => _orderAgain(order),
              )
            : null,
      );
    }
    final hasEta = eta != null && eta.available && !order.isTerminal;
    // A window that has already passed is not shown as a promise.
    final late =
        hasEta &&
        (eta.delayed ||
            (eta.latest != null && eta.latest!.isBefore(DateTime.now())));
    final windowPassed =
        hasEta && eta.latest != null && eta.latest!.isBefore(DateTime.now());
    final String? detail;
    if (hasEta && !windowPassed) {
      detail =
          'Arriving ${_window(eta)}${eta.delayed ? ' · a little late' : ''}';
    } else if (windowPassed) {
      detail = 'Taking longer than expected. Your rider is still on the way.';
    } else {
      detail = order.deliveryProgressMessage;
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TrackingStatusHeader(
        title: order.deliveryProgressTitle,
        detail: detail,
        warning: late,
      ),
    );
  }

  List<Widget> _content(ParentOrder order, {required bool sheet}) {
    final eta = _order.eta;
    final cases = _order.openCases;
    final delivered = order.vendorOrders
        .where((v) => v.status == 'DELIVERED' || v.status == 'COMPLETED')
        .firstOrNull;
    final ratedDelivery = delivered?.delivery;
    return [
      if (delivered != null)
        OrderRatingCard(
          key: ValueKey('rate-${order.id}'),
          order: order,
          api: widget.scope.controller.api,
          accessToken: widget.scope.controller.accessToken,
          missionRef:
              ratedDelivery != null &&
                  ratedDelivery.isPlatform &&
                  ratedDelivery.missionRef.isNotEmpty
              ? ratedDelivery.missionRef
              : null,
        ),
      if (order.vendorOrders.where((v) => v.waitingForSlot).firstOrNull
          case final scheduled?)
        _Banner(
          icon: Icons.event_available_rounded,
          tone: PillTone.neutral,
          title: 'Scheduled for ${scheduleLabel(scheduled.scheduledFor!)}',
          body:
              'You have paid. The shop starts preparing it in time for your slot.',
        )
      else
        _status(order, eta),
      if (order.activeRider case final rider?)
        _riderCard(
          rider,
          order.activeDelivery?.chatReference,
          order.activeDelivery?.isPlatform == true
              ? order.activeDelivery?.missionRef
              : null,
        ),
      if (order.activeDelivery case final delivery?
          when !sheet &&
              delivery.isPlatform &&
              delivery.missionRef.isNotEmpty &&
              !order.isTerminal)
        FoodLiveMap(
          key: ValueKey('map-${delivery.missionRef}'),
          missionRef: delivery.missionRef,
          accessToken: widget.scope.controller.accessToken,
          storeName: order.vendorOrders.isEmpty
              ? null
              : _storeName(order.vendorOrders.first),
          shop: order.domain == CommerceDomain.shop.wire,
        ),
      ..._deliveryCodeCards(order),
      for (final vendorOrder in order.vendorOrders)
        if (vendorOrder.awaitsDeliveryAnswer) _deliveryAnswerCard(vendorOrder),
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
      if (!sheet || _order.problems.isNotEmpty)
        CommerceSectionTitle(sheet ? 'Your reports' : 'Need help?'),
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
      if (!sheet)
        FigmaSecondaryButton(label: 'Report a problem', onPressed: _openHelp),
      if (order.isTerminal) ...[
        const SizedBox(height: 12),
        FigmaPrimaryButton(
          label: 'Order again',
          onPressed: () => _orderAgain(order),
        ),
      ],
    ];
  }

  Future<void> _answerDelivery(
    VendorOrder vendorOrder, {
    required bool received,
  }) async {
    if (_order.acting) return;
    var note = '';
    if (!received) {
      final typed = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => const _DeliveryProblemSheet(),
      );
      if (typed == null || !mounted) return;
      note = typed;
    }
    final saved = await _order.answerShopDelivery(
      vendorOrder,
      received: received,
      note: note,
    );
    if (!mounted) return;
    await showJourneyResponse(
      context,
      title: !saved
          ? 'Could not send your answer'
          : received
          ? 'Thanks for confirming'
          : 'We\u2019re on it',
      message: !saved
          ? _order.error ?? 'Please try again.'
          : received
          ? 'Enjoy your order from ${_storeName(vendorOrder)}.'
          : 'Karryam support will look into it and get back to you. The shop isn\u2019t paid for this order until it\u2019s sorted.',
      error: !saved,
    );
  }

  Widget _deliveryAnswerCard(VendorOrder vendorOrder) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: CommerceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Did you get your order from ${_storeName(vendorOrder)}?',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              'The shop says it\u2019s been delivered. Let us know so we can close the order.',
              style: TextStyle(
                fontSize: 13,
                color: customerColor(
                  context,
                  CustomerFigmaColors.muted,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FigmaSecondaryButton(
                    label: 'Report a problem',
                    // Ignored while another answer is being sent.
                    onPressed: () =>
                        _answerDelivery(vendorOrder, received: false),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FigmaPrimaryButton(
                    label: 'Yes, I got it',
                    isLoading: _order.acting,
                    onPressed: _order.acting
                        ? null
                        : () => _answerDelivery(vendorOrder, received: true),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _deliveryCodeCards(ParentOrder order) {
    final seenMissions = <String>{};
    return [
      for (final vendorOrder in order.vendorOrders)
        if (vendorOrder.delivery case final delivery?
            when delivery.canShowDeliveryCode &&
                seenMissions.add(delivery.missionRef) &&
                (delivery.isPlatform || delivery.isVendorOwned))
          CommerceDeliveryCodeCard(
            key: ValueKey(delivery.missionRef),
            missionRef: delivery.missionRef,
            accessToken: widget.scope.controller.accessToken,
            apiBaseUrl: CustomerAppConfig.fromEnvironment().dispatchApiBaseUrl,
            vendorOwned: delivery.isVendorOwned,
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
    // The progress bar already names the current step; the pill is kept only
    // where there is no bar or the order needs attention.
    final showProgress = !cancelled && vendorOrder.delivery?.isReturn != true;
    final showPill = !showProgress || tone != PillTone.neutral;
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
                      fontSize: 17,
                    ),
                  ),
                ),
                if (showPill) ...[
                  const SizedBox(width: 10),
                  Flexible(
                    child: StatusPill(vendorOrder.statusLabel, tone: tone),
                  ),
                ],
              ],
            ),
            if (showProgress) ...[
              const SizedBox(height: 16),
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

  Widget _riderCard(
    OrderRider rider,
    String? chatReference, [
    String? missionRef,
  ]) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: TrackingRiderTile(
        name: rider.displayName,
        subtitle: rider.vehicle ?? 'Your Karryam rider',
        photo: _RiderPhoto(
          name: rider.displayName,
          missionRef: missionRef,
          accessToken: widget.scope.controller.accessToken,
        ),
        chat: chatReference == null
            ? null
            : OrderChatActions(
                reference: chatReference,
                kind: 'CUSTOMER_RIDER',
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
            const Color(0xFFF4F8F8),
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

  static const _labels = [
    'Order placed',
    'Accepted by the shop',
    'Being prepared',
    'Ready for pickup',
    'On the way',
    'Delivered',
  ];

  @override
  Widget build(BuildContext context) {
    final current = switch (status) {
      'DELIVERED' || 'COMPLETED' => 5,
      'HANDED_OVER' || 'PICKED_UP' || 'DELIVERING' => 4,
      'READY' || 'READY_FOR_PICKUP' => 3,
      _ => step.clamp(0, 2),
    };
    final done = customerColor(
      context,
      foodGreen,
      role: CustomerColorRole.foreground,
    );
    final todo = customerColor(
      context,
      const Color(0xFFE4EAE3),
      role: CustomerColorRole.border,
    );
    final last = current == _labels.length - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (var i = 0; i < _labels.length; i++) ...[
              if (i > 0) const SizedBox(width: 4),
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  height: 6,
                  decoration: BoxDecoration(
                    color: i <= current ? done : todo,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Text(
          _labels[current],
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: customerColor(
              context,
              journeyInk,
              role: CustomerColorRole.foreground,
            ),
          ),
        ),
        if (!last) ...[
          const SizedBox(height: 2),
          Text(
            'Next: ${_labels[current + 1].toLowerCase()}',
            style: TextStyle(
              fontSize: 13,
              color: customerColor(
                context,
                journeyMuted,
                role: CustomerColorRole.foreground,
              ),
            ),
          ),
        ],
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
          if (!compact && warning) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: customerColor(
                  context,
                  warning ? const Color(0xFFFCF2E8) : const Color(0xFFECF4F4),
                  role: CustomerColorRole.surface,
                ),
                borderRadius: BorderRadius.circular(18),
              ),
              child: CustomerIcon(
                CustomerSymbol.alert,
                size: 28,
                color: customerColor(
                  context,
                  Color(0xFF91652B),
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
            const SizedBox(height: 18),
          ],
          Text(
            title,
            style: customerTextStyle(
              context,
              journeyTitle,
            ).copyWith(fontSize: compact ? 17 : 24),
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

/// The rider's photo for a KarryGo delivery, from the Dispatch booking behind
/// it; the rider's initials while it loads, or when there is no photo.
class _RiderPhoto extends StatefulWidget {
  const _RiderPhoto({
    required this.name,
    required this.missionRef,
    required this.accessToken,
  });
  final String name;
  final String? missionRef;
  final String? Function() accessToken;

  @override
  State<_RiderPhoto> createState() => _RiderPhotoState();
}

class _RiderPhotoState extends State<_RiderPhoto> {
  String? _url;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final mission = widget.missionRef;
    final token = widget.accessToken();
    if (mission == null || mission.isEmpty || token == null) return;
    final base = CustomerAppConfig.fromEnvironment().dispatchApiBaseUrl;
    try {
      final booking = await CommerceDeliveryHandoverApi(
        dispatchApiBaseUrl: base,
      ).bookingFor(missionRef: mission, accessToken: token);
      if (mounted && booking.isNotEmpty) {
        setState(() => _url = '$base/bookings/$booking/rider-avatar');
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final fallback = TrackingInitials(name: widget.name);
    final url = _url;
    if (url == null) return fallback;
    return Image.network(
      url,
      fit: BoxFit.cover,
      headers: {'Authorization': 'Bearer ${widget.accessToken() ?? ''}'},
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

/// Asks what went wrong when the customer says they didn't get the order.
class _DeliveryProblemSheet extends StatefulWidget {
  const _DeliveryProblemSheet();

  @override
  State<_DeliveryProblemSheet> createState() => _DeliveryProblemSheetState();
}

class _DeliveryProblemSheetState extends State<_DeliveryProblemSheet> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'What went wrong?',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          const Text(
            'Tell us in a few words, like \u201cnothing arrived\u201d or \u201can item was missing\u201d.',
          ),
          const SizedBox(height: 14),
          FigmaTextField(controller: _note, label: 'What happened'),
          const SizedBox(height: 16),
          ListenableBuilder(
            listenable: _note,
            builder: (context, _) => FigmaPrimaryButton(
              label: 'Send to Karryam',
              onPressed: _note.text.trim().isEmpty
                  ? null
                  : () => Navigator.of(context).pop(_note.text.trim()),
            ),
          ),
        ],
      ),
    );
  }
}
