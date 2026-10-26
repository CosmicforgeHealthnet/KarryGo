import 'package:flutter/material.dart';

import '../../../shared/widgets/figma_customer_widgets.dart';
import '../models/orders.dart';
import '../models/storefront.dart';
import '../state/commerce_order_controller.dart';
import 'cart_screen.dart';
import 'commerce_scope.dart';
import 'report_problem_screen.dart';
import 'widgets/commerce_widgets.dart';

class OrderTrackingScreen extends StatefulWidget {
  const OrderTrackingScreen({super.key, required this.scope, required this.orderId, this.justPlaced = false});

  final CommerceScope scope;
  final String orderId;
  final bool justPlaced;

  @override
  State<OrderTrackingScreen> createState() => _OrderTrackingScreenState();
}

class _OrderTrackingScreenState extends State<OrderTrackingScreen> {
  late final _order = CommerceOrderController(commerce: widget.scope.controller, orderId: widget.orderId)..start();

  String _storeName(VendorOrder vendorOrder) {
    for (final domain in CommerceDomain.values) {
      for (final storefront in widget.scope.controller.storefronts(domain).storefronts) {
        if (storefront.branchId == vendorOrder.branchId) return storefront.displayName;
      }
    }
    return 'Shop';
  }

  Future<void> _cancel(VendorOrder vendorOrder) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel this order?'),
        content: Text('Your order from ${_storeName(vendorOrder)} will be cancelled and refunded.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep it')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Cancel order')),
        ],
      ),
    );
    if (confirm == true) await _order.cancelVendorOrder(vendorOrder);
  }

  Future<void> _orderAgain(ParentOrder order) async {
    final skipped = await widget.scope.controller.orderAgain(order);
    if (!mounted) return;
    final domain = order.domain == CommerceDomain.shop.wire ? CommerceDomain.shop : CommerceDomain.food;
    if (skipped > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$skipped item${skipped == 1 ? ' is' : 's are'} no longer available and were left out.')),
      );
    }
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CartScreen(scope: widget.scope, domain: domain)));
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
          backgroundColor: CustomerFigmaColors.surface,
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
              : RefreshIndicator(onRefresh: _order.refresh, child: _body(order)),
        );
      },
    );
  }

  Widget _body(ParentOrder order) {
    final eta = _order.eta;
    final cases = _order.openCases;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (widget.justPlaced && !order.isTerminal)
          const _Banner(
            icon: Icons.check_circle_outline,
            tone: PillTone.good,
            title: 'Order placed',
            body: 'We are finding a rider now. You will be notified when your order is on its way.',
          ),
        if (order.anyNoRider)
          _Banner(
            icon: Icons.delivery_dining_outlined,
            tone: PillTone.warning,
            title: 'No rider was available',
            body: order.vendorOrders.any((v) => v.cancelledForNoRider && v.cancelReasonCode == 'REPLACEMENT_NOT_FOUND')
                ? 'Your rider cancelled and we could not find another, so we cancelled the order. Our team will refund you shortly.'
                : 'We could not find a rider in time, so we cancelled the order and refunded you in full.',
            action: FigmaPrimaryButton(label: 'Order again', onPressed: () => _orderAgain(order)),
          ),
        if (order.awaitingRider && !order.anyNoRider)
          const _Banner(
            icon: Icons.search_rounded,
            tone: PillTone.neutral,
            title: 'Finding a rider…',
            body: 'The shop starts preparing your order as soon as a rider accepts it.',
          ),
        if (eta != null && eta.available && !order.isTerminal)
          _Banner(
            icon: Icons.schedule,
            tone: eta.delayed ? PillTone.warning : PillTone.neutral,
            title: 'Arriving ${_window(eta)}',
            body: eta.delayed ? 'Running a little late.' : null,
          ),
        if (_order.error != null) InlineError(_order.error!),
        for (final substitutionCase in cases) _caseCard(substitutionCase),
        for (final vendorOrder in order.vendorOrders) _vendorOrderCard(vendorOrder),
        const CommerceSectionTitle('Delivery details'),
        CommerceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(order.address),
              if (order.receiverName.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text('Receiver: ${order.receiverName} (${order.receiverPhone})',
                    style: const TextStyle(color: CustomerFigmaColors.muted)),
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
              if (order.feeSubtotalMinor > 0) _row('Service fee', order.feeSubtotalMinor),
              if (order.discountTotalMinor > 0) _row('Discount', -order.discountTotalMinor),
              const Divider(),
              _row('Paid from wallet', order.approvedTotalMinor, bold: true),
              for (final vendorOrder in order.vendorOrders)
                if (vendorOrder.refundAllocatedMinor > 0 &&
                    (vendorOrder.status == 'CANCELLED' || vendorOrder.status == 'REJECTED' ||
                        vendorOrder.status.contains('REFUND')))
                  _row('Refund (${_storeName(vendorOrder)})', vendorOrder.refundAllocatedMinor),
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
                    StatusPill(problem.status.isEmpty ? 'Open' : problem.status,
                        tone: problem.status == 'resolved' ? PillTone.good : PillTone.neutral),
                  ],
                ),
              ),
            ),
        FigmaSecondaryButton(
          label: 'Report a problem',
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => ReportProblemScreen(orderController: _order, storeName: _storeName),
          )),
        ),
        if (order.isTerminal) ...[
          const SizedBox(height: 12),
          FigmaPrimaryButton(label: 'Order again', onPressed: () => _orderAgain(order)),
        ],
      ],
    );
  }

  Widget _vendorOrderCard(VendorOrder vendorOrder) {
    final tone = switch (vendorOrder.status) {
      'CANCELLED' || 'REJECTED' => PillTone.bad,
      'DELIVERED' || 'COMPLETED' => PillTone.good,
      'SUBSTITUTION_REQUIRED' || 'AWAITING_CUSTOMER' => PillTone.warning,
      _ => PillTone.neutral,
    };
    final cancelled = vendorOrder.status == 'CANCELLED' || vendorOrder.status == 'REJECTED';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: CommerceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(_storeName(vendorOrder), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
                StatusPill(vendorOrder.statusLabel, tone: tone),
              ],
            ),
            if (!cancelled) ...[
              const SizedBox(height: 12),
              _Progress(step: vendorOrder.progressStep),
            ],
            const SizedBox(height: 12),
            for (final line in vendorOrder.lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(child: Text('${line.quantity} × ${line.name}')),
                    Text(money(line.quotedTotalMinor)),
                  ],
                ),
              ),
            if (vendorOrder.customerCancellable)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _order.acting ? null : () => _cancel(vendorOrder),
                  child: const Text('Cancel this order'),
                ),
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
            const Row(
              children: [
                Icon(Icons.swap_horiz_rounded, color: Color(0xFFB26A00)),
                SizedBox(width: 8),
                Text('An item is short', style: TextStyle(fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 6),
            Text('${_order.lineName(substitutionCase.orderLineId)}: '
                '${substitutionCase.unavailableQuantity} not available.'),
            if (substitutionCase.reason.isNotEmpty)
              Text(substitutionCase.reason, style: const TextStyle(color: CustomerFigmaColors.muted)),
            if (substitutionCase.deadlineAt != null)
              Text('Decide by ${_time(substitutionCase.deadlineAt!)}, or we apply your saved preference.',
                  style: const TextStyle(color: CustomerFigmaColors.muted, fontSize: 12)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FigmaSecondaryButton(
                    label: 'Refund me',
                    onPressed: () => _order.decideCase(substitutionCase, accept: false),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FigmaPrimaryButton(
                    label: 'Accept replacement',
                    isLoading: _order.acting,
                    onPressed: _order.acting ? null : () => _order.decideCase(substitutionCase, accept: true),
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
    final style = TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w400);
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
  const _Progress({required this.step});

  final int step;

  static const _labels = ['Placed', 'Accepted', 'Preparing', 'On the way', 'Delivered'];

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < _labels.length; i++)
          Expanded(
            child: Column(
              children: [
                Container(
                  height: 4,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    color: i <= step ? CustomerFigmaColors.primary : CustomerFigmaColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 4),
                Text(_labels[i],
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10,
                      color: i <= step ? CustomerFigmaColors.text : CustomerFigmaColors.muted,
                    )),
              ],
            ),
          ),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.tone, required this.title, this.body, this.action});

  final IconData icon;
  final PillTone tone;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final color = switch (tone) {
      PillTone.good => CustomerFigmaColors.success,
      PillTone.warning => const Color(0xFFB26A00),
      PillTone.bad => const Color(0xFFC62828),
      PillTone.neutral => CustomerFigmaColors.primary,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: CommerceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color),
                const SizedBox(width: 8),
                Expanded(child: Text(title, style: TextStyle(fontWeight: FontWeight.w700, color: color))),
              ],
            ),
            if (body != null) ...[
              const SizedBox(height: 6),
              Text(body!, style: const TextStyle(color: CustomerFigmaColors.muted)),
            ],
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
    );
  }
}
