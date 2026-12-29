import '../../../core/contracts/vendor_contract.dart';

class OrderAction {
  const OrderAction(
    this.route,
    this.label,
    this.statuses, {
    this.destructive = false,
    this.executorOnly = false,
  });
  final String route, label;
  final Set<String> statuses;
  final bool destructive, executorOnly;
}

const orderActions = [
  OrderAction('accept', 'Accept order', {'CREATED', 'PAID', 'SENT_TO_VENDOR'}),
  OrderAction('preparing', 'Start preparing', {'CREATED', 'ACCEPTED'}),
  OrderAction('picking', 'Start picking', {'ACCEPTED', 'PREPARING'}),
  OrderAction('pack', 'Mark packed', {
    'ACCEPTED',
    'PREPARING',
    'PICKING',
    'SUBSTITUTION_REQUIRED',
    'AWAITING_CUSTOMER',
  }),
  OrderAction('ready', 'Mark ready', {'PREPARING'}),
  OrderAction('ready-for-pickup', 'Ready for pickup', {
    'PACKING',
    'PREPARING',
    'READY',
  }),
  OrderAction('handover', 'Mark handed over', {'READY'}, executorOnly: true),
  OrderAction('pickup', 'Confirm pickup', {
    'READY',
    'READY_FOR_PICKUP',
    'HANDED_OVER',
  }, executorOnly: true),
  OrderAction('delivering', 'Start delivery', {
    'PICKED_UP',
    'HANDED_OVER',
  }, executorOnly: true),
  OrderAction('delivered', 'Confirm delivered', {
    'PICKED_UP',
    'HANDED_OVER',
    'DELIVERING',
  }, executorOnly: true),
  // The shop's own rider delivered without the app: the customer is asked
  // to confirm before the shop is paid.
  OrderAction('shop-delivered', 'Mark as delivered', {
    'PICKED_UP',
    'HANDED_OVER',
    'DELIVERING',
  }, executorOnly: true),
  OrderAction('complete', 'Complete order', {'DELIVERED'}),
  OrderAction('reject', 'Reject order', {
    'CREATED',
    'PAID',
    'SENT_TO_VENDOR',
    'ACCEPTED',
  }, destructive: true),
  OrderAction('cancel', 'Cancel order', {
    'CREATED',
    'PENDING_PAYMENT',
    'PAID',
    'SENT_TO_VENDOR',
    'ACCEPTED',
    'PREPARING',
    'PICKING',
    'SUBSTITUTION_REQUIRED',
    'AWAITING_CUSTOMER',
    'PACKING',
    'READY_FOR_PICKUP',
    'READY',
  }, destructive: true),
];

/// The steps someone who only prepares orders may take.
const prepareOrderRoutes = {
  'preparing',
  'picking',
  'pack',
  'ready',
  'ready-for-pickup',
};

/// Whether a person may take a step: full order access, or only the cooking
/// and picking steps for someone who prepares orders.
bool orderActionAllowed(OrderAction action, bool Function(String code) can) =>
    can('vendor.orders.manage') ||
    can('vendor.orders.prepare') && prepareOrderRoutes.contains(action.route);

List<OrderAction> availableOrderActions(JsonObject order) {
  final version = order['version'];
  if (version is! int || version < 1) return const [];
  return orderActions
      .where(
        (action) =>
            action.statuses.contains(order['status']) &&
            !(order['delivery_responsibility'] == 'VENDOR_OWN_DELIVERY' &&
                action.route == 'delivered') &&
            (action.route != 'shop-delivered' ||
                order['delivery_responsibility'] == 'VENDOR_OWN_DELIVERY') &&
            // Waiting for (or disputed by) the customer: it completes by
            // itself once confirmed.
            !(action.route == 'complete' &&
                order['shop_delivery'] is Map &&
                const {
                  'WAITING',
                  'DISPUTED',
                }.contains((order['shop_delivery'] as Map)['outcome'])) &&
            (!action.executorOnly ||
                [
                  'VENDOR_OWN_DELIVERY',
                  'NONE',
                ].contains(order['delivery_responsibility'])),
      )
      .toList();
}
