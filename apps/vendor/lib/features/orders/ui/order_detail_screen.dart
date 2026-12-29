import 'dart:async';

import 'package:karryam_chat/karryam_chat.dart' show ChatAvatar;

import '../../delivery/ui/vendor_missions_screen.dart';
import '../../chat/ui/order_chat_section.dart';
import '../../readiness/ui/order_readiness_screen.dart';
import '../../../core/ui/vendor_toast.dart';
import '../../../core/ui/premium_loading.dart';
import 'package:flutter/material.dart';
import '../../settings/ui/settings_design.dart';
import 'package:flutter/services.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../dashboard/ui/dashboard_empty_state.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../state/order_actions.dart';
import '../state/order_detail_controller.dart';
import 'order_handover_sheet.dart';
import 'order_substitution_screen.dart';
import 'order_form_sheet.dart';
import 'order_design.dart';
import 'order_feedback_dialog.dart';
import '../../support/ui/order_support_screen.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../media/ui/vendor_media_screen.dart';
import '../../dashboard/ui/home_sample.dart';

class OrderDetailScreen extends StatefulWidget {
  const OrderDetailScreen({
    super.key,
    required this.runtime,
    required this.id,
    required this.onChanged,
    this.startAction,
    this.earning,
  });
  final VendorRuntime runtime;
  final String id;
  final VoidCallback onChanged;

  /// The order's money from Earnings (Karryam fee, refunds), when opened
  /// from there, shown above what the vendor receives.
  final JsonObject? earning;

  /// An action to begin as soon as the order loads ("accept" or "reject"),
  /// when the vendor chose it from the home screen. Its usual confirmation
  /// still shows; it is skipped if the order no longer allows it.
  final String? startAction;
  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  late final c = OrderDetailController(widget.runtime.backend, widget.id);

  /// Sample orders (test builds) are shown from the sample data; nothing
  /// is sent to the server for them.
  late final bool _sample = widget.id.startsWith('sample-');
  @override
  void initState() {
    super.initState();
    c.addListener(_update);
    if (_sample) {
      c.order = HomeSample.orders(
        null,
      ).where((o) => o['vendor_order_id'] == widget.id).firstOrNull;
      c.picking = [
        for (final row in (c.order?['sample_picking'] as List? ?? const []))
          jsonObject(row),
      ];
    } else {
      c.load();
    }
  }

  void _update() {
    if (c.changed) widget.onChanged();
    if (mounted) setState(() {});
    _checkPickup();
    _startChosen();
  }

  bool _started = false;
  void _startChosen() {
    if (_started || widget.startAction == null || c.order == null) return;
    _started = true;
    final action = actions
        .where((a) => a.route == widget.startAction)
        .firstOrNull;
    if (action == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_confirm(action));
    });
  }

  // The rider's pickup is verified once: after that the verify action is
  // replaced by its outcome instead of staying on the screen.
  String? _pickupStatus;
  String? _pickupCheckedFor;

  Future<void> _checkPickup() async {
    final order = c.order;
    final mission = order?['logistics_mission_ref']?.toString() ?? '';
    final key = '${order?['status']}:$mission';
    if (order == null ||
        mission.isEmpty ||
        !const ['READY', 'READY_FOR_PICKUP'].contains(order['status']) ||
        _pickupCheckedFor == key) {
      return;
    }
    _pickupCheckedFor = key;
    try {
      final response = await widget.runtime.backend.handoverApi
          .getCommerceOrdersVendorOrderIdMissionsMissionIdHandoverStage(
            vendorOrderId: widget.id,
            missionId: mission,
            stage: 'PICKUP',
          );
      if (mounted) {
        setState(() => _pickupStatus = response.object['status']?.toString());
      }
    } catch (_) {
      // The verify sheet reports read problems; the button stays available.
    }
  }

  @override
  void dispose() {
    c.removeListener(_update);
    c.dispose();
    super.dispose();
  }

  /// Whether this person may take a step: full order access, or only the
  /// cooking and picking steps for someone who prepares orders.
  bool _allowed(OrderAction a) => orderActionAllowed(a, widget.runtime.can);

  List<OrderAction> get actions => c.order == null
      ? []
      : availableOrderActions(c.order!)
            .where(
              (a) =>
                  _allowed(a) &&
                  (!orderWaitingForSlot(c.order) ||
                      !const {'accept', 'preparing'}.contains(a.route)),
            )
            .toList();
  OrderAction? get primary {
    final preferred = switch (c.order?['status']) {
      'CREATED' || 'PAID' || 'SENT_TO_VENDOR' => 'accept',
      'ACCEPTED' => c.order?['domain'] == 'SHOP' ? 'picking' : 'preparing',
      // Food goes straight from preparing to ready for pickup.
      'PREPARING' =>
        c.order?['domain'] == 'SHOP' ? 'picking' : 'ready-for-pickup',
      'PICKING' => 'pack',
      'PACKING' => 'ready-for-pickup',
      'READY' || 'READY_FOR_PICKUP' => 'pickup',
      'PICKED_UP' || 'HANDED_OVER' => 'delivering',
      'DELIVERING' => 'delivered',
      'DELIVERED' => 'complete',
      _ => '',
    };
    // One clear next step: the expected one, else the first valid move so an
    // order in an unusual state is never left without a way forward.
    return actions.where((a) => a.route == preferred).firstOrNull ??
        actions.where((a) => !a.destructive).firstOrNull;
  }

  bool _presenting = false;
  Future<void> _result(
    bool success,
    String label, {
    bool milestone = false,
    bool ending = false,
    String? message,
  }) async {
    if (!mounted) return;
    if (!success || c.error != null) {
      final refresh = await showOrderFeedback(
        context,
        title: success
            ? 'Saved. Refresh needed'
            : c.restricted
            ? 'Access required'
            : c.stale
            ? 'Refresh before continuing'
            : 'Could not finish',
        message: success
            ? 'Your change was saved, but the latest order information could not be loaded.'
            : c.error ?? 'Please refresh this order and try again.',
        warning: success || c.restricted || c.stale,
        action: 'Refresh order',
      );
      if (refresh == true && mounted) await c.load();
      return;
    }
    if (milestone) {
      await showOrderFeedback(
        context,
        title: label,
        message:
            message ??
            (ending
                ? 'This vendor order has ended. Its latest status and reason are available in the order details.'
                : 'The order has been updated. You can continue from its latest status.'),
        success: true,
        ending: ending,
      );
    } else {
      showVendorToast(context, label);
    }
  }

  Future<void> _confirm(OrderAction action) async {
    if (_presenting ||
        !c.can(
          '/api/v1/vendor/commerce/orders/{vendorOrderId}/${action.route}',
        )) {
      return;
    }
    _presenting = true;
    try {
      JsonObject body = {};
      if (['cancel', 'reject'].contains(action.route)) {
        // One tap for the usual reasons; the code feeds Insights.
        final reason = await _reason(action.route == 'reject');
        if (reason == null || !mounted) return;
        body = {'reason_code': reason};
      } else if (action.destructive ||
          [
            'pickup',
            'handover',
            'delivered',
            'complete',
            'shop-delivered',
          ].contains(action.route)) {
        final values = await showModalBottomSheet<JsonObject>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          backgroundColor: Colors.white.forSurface(context),
          builder: (_) => OrderFormSheet(
            title: action.label,
            message: action.destructive
                ? '${orderActionHint(action.route)} Other vendor orders in this purchase are unaffected.'
                : orderActionHint(action.route),
            fields: action.destructive
                ? const [OrderInput('reason_code', 'Reason', required: true)]
                : const [],
            destructive: action.destructive,
            icon: orderActionIcon(action.route),
          ),
        );
        if (values == null || !mounted) return;
        body = values;
      }
      final success = await c.submit(
        action.route,
        body,
        version: c.order!['version'] as int,
      );
      final label = switch (action.route) {
        'accept' => 'Order accepted',
        'preparing' => 'Preparation started',
        'picking' => 'Picking started',
        'pack' => 'Order packed',
        'ready' || 'ready-for-pickup' => 'Ready for collection',
        'pickup' || 'handover' => 'Pickup recorded',
        'delivering' => 'Delivery started',
        'delivered' => 'Delivery recorded',
        'complete' => 'Order completed',
        'shop-delivered' => 'Marked as delivered',
        'cancel' => 'Order cancelled',
        'reject' => 'Order declined',
        _ => 'Order updated',
      };
      await _result(
        success,
        label,
        ending: action.destructive,
        milestone: [
          'cancel',
          'reject',
          'shop-delivered',
        ].contains(action.route),
        message: action.route == 'shop-delivered'
            ? 'We\u2019ve asked the customer to confirm. You\u2019re paid once they do, or after 24 hours if they don\u2019t answer.'
            : null,
      );
    } finally {
      _presenting = false;
    }
  }

  /// Why the order is being cancelled or declined.
  Future<String?> _reason(bool decline) {
    const options = [
      ('OUT_OF_STOCK', 'Out of stock'),
      ('TOO_BUSY', 'Too busy right now'),
      ('STORE_CLOSED', 'Store is closed'),
      ('CUSTOMER_REQUEST', 'Customer asked to cancel'),
      ('OTHER', 'Something else'),
    ];
    String? picked;
    return settingsSheet<String>(
      context,
      StatefulBuilder(
        builder: (context, setLocal) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsHeading(
              decline ? 'Decline this order?' : 'Cancel this order?',
              subtitle:
                  'The customer is told straight away. Other shops in the same purchase aren’t affected.',
            ),
            SettingsGroup(
              title: 'Why?',
              children: [
                for (final (code, label) in options)
                  if (!decline || code != 'CUSTOMER_REQUEST')
                    SettingsRow(
                      label,
                      trailingWidget: SettingsTick(picked == code),
                      onTap: () => setLocal(() => picked = code),
                    ),
              ],
            ),
          ],
        ),
      ),
      footer: Builder(
        builder: (context) => SettingsAction(
          decline ? 'Decline order' : 'Cancel order',
          danger: true,
          onPressed: () {
            if (picked != null) Navigator.pop(context, picked);
          },
        ),
      ),
    );
  }

  Future<void> _line(JsonObject row, String action) async {
    final lineId = row['OrderLineID']?.toString();
    final version = row['Version'];
    if (lineId == null || version is! int) return;
    final availability = action == 'availability';
    final body = await showModalBottomSheet<JsonObject>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => OrderFormSheet(
        title: availability ? 'Record availability' : 'Record quality',
        message: availability
            ? 'Record how many of the ordered ${row['OrderedQuantity']} units you found.'
            : 'Record what you observed. A quality result does not approve a replacement.',
        fields: availability
            ? [
                OrderInput(
                  'picked_quantity',
                  'Units found',
                  required: true,
                  number: true,
                  max: row['OrderedQuantity'] as int?,
                  initialText: row['QuantityFound']?.toString(),
                ),
              ]
            : const [
                OrderInput('observed_value', 'Observed value'),
                OrderInput('reason', 'Reason'),
              ],
        choices: availability
            ? const {}
            : const {
                'result': ['MET', 'PARTIAL', 'NOT_AVAILABLE', 'SUBSTITUTE'],
              },
      ),
    );
    if (body == null || !mounted) return;
    if (availability) {
      final picked = body['picked_quantity'] as int;
      final ordered = row['OrderedQuantity'] as int;
      body['unavailable_quantity'] = ordered - picked;
      body['outcome'] = picked == ordered
          ? 'FULLY_AVAILABLE'
          : picked == 0
          ? 'UNAVAILABLE'
          : 'PARTIALLY_AVAILABLE';
    }
    final success = await c.line(lineId, action, body, version);
    await _result(
      success,
      availability ? 'Availability recorded' : 'Quality recorded',
    );
  }

  Future<void> _measurement(JsonObject row) async {
    final evidence = jsonObject(row['Measurement']);
    final version = evidence['version'];
    if (version is! int || version <= 0) return;
    final body = await showModalBottomSheet<JsonObject>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => OrderFormSheet(
        title: 'Record measured quantity',
        icon: Icons.scale_outlined,
        message:
            'Use the original measurement units for this order. The server calculates the amount and checks payment limits.',
        fields: [
          OrderInput(
            'actual_quantity',
            'Measured quantity',
            required: true,
            number: true,
            max: evidence['reserved_upper_quantity'] as int?,
            initialText:
                evidence['actual_quantity'] is int &&
                    (evidence['actual_quantity'] as int) > 0
                ? '${evidence['actual_quantity']}'
                : '${evidence['estimated_quantity']}',
          ),
        ],
      ),
    );
    if (body == null || !mounted) return;
    final saved = await c.line(
      '${row['OrderLineID']}',
      'actual-quantity',
      body,
      version,
    );
    await _result(saved, 'Measured quantity saved');
  }

  Widget _evidenceStatus(
    String label,
    String value,
    IconData icon,
    Color color,
  ) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.forInk(context).withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color.forInk(context), size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  List<Widget> _savedEvidence(JsonObject row) {
    final measurement = jsonObject(row['Measurement'] ?? {});
    final state = '${measurement['state'] ?? ''}';
    final quality = row['QualityResult'];
    final results = (row['QualityResults'] as List? ?? []).map(jsonObject);
    final recorded = state != 'ESTIMATED' && state.isNotEmpty;
    return [
      if (measurement.isNotEmpty) ...[
        _evidenceStatus(
          'Measured quantity',
          recorded
              ? '${measurement['actual_quantity']} / ${measurement['estimated_quantity']} estimated'
              : '${measurement['estimated_quantity']} estimated; awaiting measurement',
          Icons.scale_outlined,
          KarryamColors.indigo,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 14,
            runSpacing: 6,
            children: [
              Text(
                dashboardLabel(state),
                style: TextStyle(
                  fontSize: 12,
                  color:
                      (state == 'REAPPROVAL_REQUIRED' ||
                                  state == 'FAILED_RECOVERABLE'
                              ? const Color(0xFFAE4D37)
                              : state == 'FINALIZED'
                              ? KarryamColors.tealInk
                              : const Color(0xFF986013))
                          .forInk(context),
                ),
              ),
              if (recorded && c.order!['prices_hidden'] != true)
                Text(
                  dashboardMoney(
                    measurement['final_amount_minor'],
                    c.order!['currency'],
                  ),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
            ],
          ),
        ),
        if (state == 'REAPPROVAL_REQUIRED')
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Customer reapproval is required before settlement.'),
          ),
      ] else if (row['MeasurementMode'] != null &&
          row['MeasurementMode'] != 'FIXED_UNIT')
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'Measurement evidence is unavailable. Refresh before recording a quantity.',
          ),
        ),
      if (quality != null)
        _evidenceStatus(
          'Quality status',
          dashboardLabel(quality),
          quality == 'MET' ? Icons.fact_check_outlined : Icons.report_outlined,
          quality == 'MET'
              ? KarryamColors.tealInk
              : quality == 'NOT_AVAILABLE'
              ? const Color(0xFFAE4D37)
              : const Color(0xFF986013),
        ),
      for (final result in results)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${dashboardLabel(result['preference_type'])}: ${dashboardLabel(result['result'])}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if ('${result['observed_value'] ?? ''}'.isNotEmpty)
                Text('${result['observed_value']}'),
              if ('${result['reason'] ?? ''}'.isNotEmpty)
                Text(
                  '${result['reason']}',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
    ];
  }

  Future<void> _substitute(JsonObject row) async {
    final body = await orderPage<JsonObject>(
      context,
      OrderSubstitutionScreen(
        runtime: widget.runtime,
        branchId: c.order!['branch_id'].toString(),
      ),
    );
    if (body == null || !mounted) return;
    final success = await c.line(
      row['OrderLineID'].toString(),
      'substitutions',
      body,
      c.order!['version'] as int,
    );
    await _result(
      success,
      'Replacement suggested',
      milestone: true,
      message:
          'Your suggestion has been sent. It has not been approved on behalf of the customer.',
    );
  }

  Future<void> _handover() async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => OrderHandoverSheet(
        runtime: widget.runtime,
        orderId: widget.id,
        missionId: c.order!['logistics_mission_ref'].toString(),
      ),
    );
    if (changed == true && mounted) {
      setState(() => _pickupStatus = 'CONSUMED');
      c.changed = true;
      widget.onChanged();
      await c.load();
      await _result(
        true,
        'Pickup verified',
        milestone: true,
        message:
            'The pickup credential has been verified. Order progress updates when the delivery provider reports it.',
      );
    }
  }

  Widget _card(List<Widget> children) => Container(
    padding: const EdgeInsets.all(18),
    margin: const EdgeInsets.only(bottom: 14),
    decoration: BoxDecoration(
      color: Color(0xFFF7F9FB).forSurface(context),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: Color(0xFFE7ECEF).forOutline(context)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );
  // ---- Look ----
  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  Color get _ink => _dark ? const Color(0xFFF2F2F3) : const Color(0xFF092339);
  Color get _muted => _dark ? const Color(0xFFBABDC3) : const Color(0xFF586B76);
  Color get _rule => _dark ? const Color(0xFF43464D) : const Color(0xFFE3E4E8);
  Color get _teal => _dark ? const Color(0xFF00A3A3) : const Color(0xFF009595);
  Color get _fill => const Color(0xFF00A3A3);
  Color get _tint => _dark ? const Color(0xFF103A3A) : const Color(0xFFDDF5F5);
  Color get _amber => _dark ? const Color(0xFFF5B85C) : const Color(0xFFB45309);
  Color get _red => _dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);
  Color get _green => _dark ? const Color(0xFF00A3A3) : const Color(0xFF009595);
  Color get _onTeal => Colors.white;
  TextStyle _t(double size, {FontWeight w = FontWeight.w400, Color? c}) =>
      TextStyle(fontSize: size, fontWeight: w, color: c ?? _ink, height: 1.3);

  String _money(Object? minor) => dashboardMoney(
    minor,
    c.order?['currency'] ?? 'NGN',
  ).replaceFirst('NGN ', '₦').replaceFirst(RegExp(r'\.00$'), '');

  String _when(Object? value) {
    final at = DateTime.tryParse('${value ?? ''}')?.toLocal();
    if (at == null) return '';
    final now = DateTime.now();
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(at.year, at.month, at.day)).inDays;
    final h = at.hour % 12 == 0 ? 12 : at.hour % 12;
    final clock =
        '$h:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'am' : 'pm'}';
    if (days == 0) return 'Today, $clock';
    if (days == 1) return 'Yesterday, $clock';
    return '${at.day}/${at.month}/${at.year}, $clock';
  }

  String _ago(Object? value) {
    final at = DateTime.tryParse('${value ?? ''}')?.toLocal();
    if (at == null) return '';
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    return '${d.inDays}d ago';
  }

  /// Where the order is, in the vendor's words, and its colour.
  (String, Color) _stage(String status) => switch (status) {
    'CREATED' || 'PAID' || 'SENT_TO_VENDOR' => ('New order', _teal),
    'ACCEPTED' => ('Accepted', _teal),
    'PREPARING' => ('Cooking', _teal),
    'PICKING' => ('Picking', _teal),
    'PACKING' => ('Packing', _teal),
    'SUBSTITUTION_REQUIRED' ||
    'AWAITING_CUSTOMER' => ('Waiting on customer', _amber),
    'READY' || 'READY_FOR_PICKUP' => ('Ready', _teal),
    'PICKED_UP' || 'HANDED_OVER' || 'DELIVERING' => ('With rider', _teal),
    'DELIVERED' || 'COMPLETED' => ('Delivered', _green),
    'CANCELLED' => ('Cancelled', _red),
    'REJECTED' => ('Declined', _red),
    _ => ('In progress', _teal),
  };

  int _step(String status) => switch (status) {
    'ACCEPTED' => 0,
    'PREPARING' || 'PICKING' || 'PACKING' => 1,
    'SUBSTITUTION_REQUIRED' || 'AWAITING_CUSTOMER' => 1,
    'READY' || 'READY_FOR_PICKUP' => 2,
    'PICKED_UP' || 'HANDED_OVER' || 'DELIVERING' => 3,
    'DELIVERED' || 'COMPLETED' => 4,
    _ => -1,
  };

  String _primaryLabel(OrderAction action) => switch (action.route) {
    'accept' => 'Accept order',
    'preparing' => 'Start cooking',
    'picking' => 'Start picking',
    'pack' => 'Mark packed',
    'ready' || 'ready-for-pickup' => 'Mark ready',
    'pickup' || 'handover' => 'Handed over',
    'delivering' => 'Start delivery',
    'delivered' => 'Mark delivered',
    'complete' => 'Complete order',
    _ => action.label,
  };

  Future<void> _act(OrderAction action) async {
    if (_sample) {
      showVendorToast(context, 'Sample order. Nothing was sent.');
      return;
    }
    await _confirm(action);
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 10),
    child: Text(
      text,
      style: _t(13, w: FontWeight.w600, c: _muted).copyWith(letterSpacing: .2),
    ),
  );

  /// A person on the order: their photo (or initials) and a line.
  /// A person on the order, with their role under the name: a photo (or
  /// initials), or a soft icon when we don't know who it is yet.
  Widget _personRow(
    String title,
    String role, {
    String? photo,
    String? initialsFrom,
    IconData? icon,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        icon != null
            ? Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: _tint, shape: BoxShape.circle),
                child: Icon(icon, color: _teal, size: 22),
              )
            : ChatAvatar(
                name: initialsFrom ?? title,
                photoUrl: photo,
                size: 44,
              ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _t(15.5, w: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Text(
                role,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _t(13, c: _muted),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _infoRow(IconData icon, String text, {String? trailing}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Icon(icon, size: 20, color: _muted),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: _t(15))),
        if (trailing != null) Text(trailing, style: _t(14, c: _muted)),
      ],
    ),
  );

  Widget _dishPhoto(JsonObject line, JsonObject order) {
    final refs = (line['media_refs'] as List? ?? const []).map((e) => '$e');
    final ref = refs.where((r) => r.isNotEmpty).firstOrNull;
    final item = line['item_ref']?.toString() ?? '';
    final asset = line['sample_photo']?.toString();
    final Widget child = ref != null && item.isNotEmpty
        ? IgnorePointer(
            child: MediaPreview(
              runtime: widget.runtime,
              targetType: order['domain'] == 'SHOP'
                  ? 'SHOP_PRODUCT'
                  : 'FOOD_ITEM',
              targetRef: item,
              ref: ref,
            ),
          )
        : asset != null
        ? Image.asset(asset, fit: BoxFit.cover)
        : Icon(
            order['domain'] == 'SHOP'
                ? Icons.shopping_bag_outlined
                : Icons.restaurant_rounded,
            color: _teal,
            size: 22,
          );
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: 52,
        height: 52,
        color: _tint,
        alignment: Alignment.center,
        child: SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: child,
          ),
        ),
      ),
    );
  }

  String _optionsText(Object? raw) {
    final list = raw is List ? raw : const [];
    return list
        .whereType<Map>()
        .map((o) {
          final name = (o['option_name'] ?? o['name'] ?? '').toString();
          final q = (o['quantity'] as num?)?.toInt() ?? 1;
          return q > 1 ? '$q× $name' : name;
        })
        .where((s) => s.isNotEmpty)
        .join(', ');
  }

  Widget _itemRow(JsonObject line, JsonObject order) {
    final options = _optionsText(line['options']);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _dishPhoto(line, order),
          const SizedBox(width: 14),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '${(line['quantity'] as num?)?.toInt() ?? 1}×',
              style: _t(15.5, w: FontWeight.w800, c: _teal),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    line['item_name']?.toString() ?? '',
                    style: _t(15.5, w: FontWeight.w600),
                  ),
                  if (options.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(options, style: _t(13.5, c: _muted)),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          if (order['prices_hidden'] != true)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                _money(line['quoted_total_minor']),
                style: _t(15, c: _muted),
              ),
            ),
        ],
      ),
    );
  }

  Widget _sumRow(String label, Object? minor, {bool strong = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: strong ? _t(15.5, w: FontWeight.w700) : _t(14.5, c: _muted),
          ),
        ),
        Text(
          _money(minor),
          style: strong ? _t(15.5, w: FontWeight.w800) : _t(14.5, c: _muted),
        ),
      ],
    ),
  );

  Widget _track(String status, bool shop) {
    final step = _step(status);
    final labels = [
      'Accepted',
      shop ? 'Picking' : 'Cooking',
      'Ready',
      'Picked up',
      'Delivered',
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        children: [
          Row(
            children: [
              for (var i = 0; i < labels.length; i++) ...[
                // Done: a tick. Now: a ring. Next: a quiet dot.
                Container(
                  width: i < step ? 18 : (i == step ? 16 : 10),
                  height: i < step ? 18 : (i == step ? 16 : 10),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < step ? _fill : (i == step ? _onTeal : _rule),
                    border: i == step
                        ? Border.all(color: _fill, width: 4)
                        : null,
                  ),
                  child: i < step
                      ? Icon(Icons.check_rounded, size: 13, color: _onTeal)
                      : null,
                ),
                if (i < labels.length - 1)
                  Expanded(
                    child: Container(
                      height: 3,
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: i < step ? _teal : _rule,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          // Each label gets an equal share and shrinks to fit, so the five
          // never spill off a small phone or with large text.
          Row(
            children: [
              for (var i = 0; i < labels.length; i++)
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: i == 0
                        ? Alignment.centerLeft
                        : i == labels.length - 1
                        ? Alignment.centerRight
                        : Alignment.center,
                    child: Text(
                      labels[i],
                      maxLines: 1,
                      style: _t(
                        11.5,
                        w: i == step ? FontWeight.w700 : FontWeight.w500,
                        c: i <= step ? _ink : _muted,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// The one thing that needs the vendor now, if anything.
  Widget? _now(JsonObject order) {
    final status = order['status']?.toString() ?? '';
    final own = order['delivery_responsibility'] == 'VENDOR_OWN_DELIVERY';
    final delivery = order['delivery'] is Map
        ? jsonObject(order['delivery'])
        : const <String, dynamic>{};
    final rider = delivery['rider'] is Map
        ? jsonObject(delivery['rider'])
        : const <String, dynamic>{};
    final riderName = (rider['first_name'] ?? order['rider_name'] ?? '')
        .toString();
    Widget box(IconData icon, String title, String? note, {Widget? action}) =>
        Container(
          margin: const EdgeInsets.only(top: 20),
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          decoration: BoxDecoration(
            color: _tint.withValues(alpha: _dark ? 1 : .7),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Icon(icon, color: _teal, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: _t(15, w: FontWeight.w700)),
                    if (note != null) ...[
                      const SizedBox(height: 2),
                      Text(note, style: _t(13.5, c: _muted)),
                    ],
                  ],
                ),
              ),
              ?action,
            ],
          ),
        );
    Widget link(String label, VoidCallback? onTap) => TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: _teal,
        textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
      ),
      child: Text(label),
    );
    // A delivery the shop marked done itself: the customer's answer.
    if (order['shop_delivery'] is Map) {
      final shop = jsonObject(order['shop_delivery']);
      final by = DateTime.tryParse('${shop['confirm_by'] ?? ''}')?.toLocal();
      switch ('${shop['outcome']}') {
        case 'WAITING':
          return box(
            Icons.hourglass_top_rounded,
            'Waiting for the customer to confirm',
            by == null
                ? 'You\u2019re paid once they confirm.'
                : 'You\u2019re paid once they confirm, or by ${scheduleTimeLabel(by)} if they don\u2019t answer.',
          );
        case 'DISPUTED':
          return box(
            Icons.report_gmailerrorred_rounded,
            'The customer says they didn\u2019t get it',
            '${shop['problem_note'] ?? ''}'.trim().isEmpty
                ? 'Karryam will look into it. The payment is on hold until then.'
                : '\u201c${shop['problem_note']}\u201d \u00b7 Karryam will look into it. The payment is on hold until then.',
          );
      }
    }
    if (orderScheduledFor(order) case final at?
        when orderWaitingForSlot(order)) {
      final from = scheduleTimeLabel(orderAcceptFrom(order)!);
      return box(
        Icons.event_outlined,
        'Due ${scheduleTimeLabel(at)}',
        'You can accept it from ${from.substring(from.indexOf(',') + 2)}.',
      );
    }
    if (const {'ACCEPTED', 'PREPARING'}.contains(status)) {
      return box(
        Icons.timer_outlined,
        'Ready time',
        'Tell the customer and rider when it will be ready.',
        action: link(
          'Set',
          _sample || c.busy
              ? null
              : () async {
                  await Navigator.push(
                    context,
                    setupRoute<void>(
                      OrderReadinessScreen(
                        runtime: widget.runtime,
                        order: order,
                      ),
                    ),
                  );
                  if (mounted) await c.load();
                },
        ),
      );
    }
    if (const {'READY', 'READY_FOR_PICKUP'}.contains(status) && !own) {
      final mission =
          order['logistics_mission_ref']?.toString().isNotEmpty == true;
      if (_pickupStatus == 'CONSUMED') {
        return box(
          Icons.verified_outlined,
          'Handed to rider',
          riderName.isEmpty
              ? 'The rider has the order.'
              : '$riderName has the order.',
        );
      }
      final vehicle = (rider['vehicle'] ?? '').toString();
      final arrived =
          (order['delivery'] is Map
              ? jsonObject(order['delivery'])['status']
              : null) ==
          'at_pickup';
      return box(
        Icons.two_wheeler_outlined,
        riderName.isEmpty
            ? 'Finding a rider'
            : arrived
            ? 'Rider has arrived'
            : 'Rider on the way',
        riderName.isEmpty
            ? 'We’ll show who’s coming once a rider accepts.'
            : arrived
            ? '$riderName is waiting. Check their pickup code.'
            : '$riderName${vehicle.isEmpty ? '' : ' · $vehicle'}. Check their pickup code when they arrive.',
        action: mission
            ? link('Verify', c.loading || c.busy || _sample ? null : _handover)
            : null,
      );
    }
    if (own &&
        !const {
          'COMPLETED',
          'CANCELLED',
          'REJECTED',
          'DELIVERED',
        }.contains(status) &&
        _step(status) >= 0) {
      return box(
        Icons.delivery_dining_outlined,
        'Your rider delivers this',
        'Assign them and confirm with the customer’s code.',
        action: link(
          'Manage',
          c.busy || c.loading || _sample
              ? null
              : () async {
                  final mission =
                      order['effective_logistics_mission_ref'] ??
                      order['logistics_mission_ref'];
                  await Navigator.push(
                    context,
                    setupRoute<void>(
                      VendorMissionsScreen(
                        runtime: widget.runtime,
                        id: mission is String && mission.isNotEmpty
                            ? mission
                            : null,
                      ),
                    ),
                  );
                  if (mounted) await c.load();
                },
        ),
      );
    }
    return null;
  }

  Future<void> _menu(String choice, JsonObject order) async {
    switch (choice) {
      case 'copy':
        await Clipboard.setData(ClipboardData(text: widget.id));
        if (mounted) showVendorToast(context, 'Order code copied');
      case 'help':
        await Navigator.push(
          context,
          setupRoute<void>(
            OrderSupportScreen(runtime: widget.runtime, order: order),
          ),
        );
      default:
        final action = actions.where((a) => a.route == choice).firstOrNull;
        if (action != null) await _act(action);
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = c.order;
    final status = order?['status']?.toString() ?? '';
    final shop = order?['domain'] == 'SHOP';
    final fresh = const {'CREATED', 'PAID', 'SENT_TO_VENDOR'}.contains(status);
    final reject = actions.where((a) => a.route == 'reject').firstOrNull;
    final cancel = actions.where((a) => a.route == 'cancel').firstOrNull;
    final lines = (order?['lines'] as List? ?? const [])
        .map(jsonObject)
        .toList();
    final count = lines.fold<int>(
      0,
      (s, l) => s + ((l['quantity'] as num?)?.toInt() ?? 1),
    );
    final customer = (order?['customer_first_name'] ?? '').toString();
    final area = (order?['delivery_area'] ?? '').toString();
    final pickup = order?['fulfilment_mode'] == 'PICKUP';
    final delivery = order?['delivery'] is Map
        ? jsonObject(order!['delivery'])
        : const <String, dynamic>{};
    final rider = delivery['rider'] is Map
        ? jsonObject(delivery['rider'])
        : const <String, dynamic>{};
    final (stageLabel, stageColor) = _stage(status);
    final now = order == null ? null : _now(order);
    final canvas = _dark ? const Color(0xFF141517) : const Color(0xFFF8FAF8);
    final delivered = (order?['delivery_customer_minor'] as num?)?.toInt() ?? 0;
    return PopScope(
      canPop: !c.busy,
      child: Scaffold(
        backgroundColor: canvas,
        appBar: AppBar(
          backgroundColor: canvas,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          leading: IconButton(
            tooltip: 'Back to orders',
            onPressed: c.busy ? null : () => Navigator.pop(context),
            icon: Icon(Icons.arrow_back_rounded, color: _ink),
          ),
          actions: [
            if (order != null)
              PopupMenuButton<String>(
                tooltip: 'More',
                icon: Icon(Icons.more_horiz_rounded, color: _ink),
                onSelected: (v) => _menu(v, order),
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'copy',
                    child: Text('Copy order code'),
                  ),
                  const PopupMenuItem(
                    value: 'help',
                    child: Text('Help with this order'),
                  ),
                  if (cancel != null && !fresh)
                    PopupMenuItem(
                      value: 'cancel',
                      enabled: _sample || _can(cancel),
                      child: Text(
                        'Cancel order',
                        style: TextStyle(color: _red),
                      ),
                    ),
                ],
              ),
          ],
        ),
        body: c.loading && order == null
            ? const SingleChildScrollView(
                padding: EdgeInsets.all(22),
                child: PremiumSkeleton(detail: true, rows: 2),
              )
            : RefreshIndicator(
                color: _teal,
                onRefresh: _sample ? () async {} : c.load,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
                  children: [
                    if (c.loading) const ContentRefresh(),
                    if (c.error != null && order == null)
                      DashboardEmptyState(
                        story: c.restricted
                            ? EmptyStory.restricted
                            : EmptyStory.unavailable,
                        title: c.restricted
                            ? 'You can’t view this order'
                            : 'Couldn’t load this order',
                        message: 'Check your connection and try again.',
                        action: 'Try again',
                        onAction: c.busy || c.loading ? null : c.load,
                      ),
                    if (order != null) ...[
                      // The status, the amount, who and when.
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: stageColor.withValues(
                                alpha: _dark ? .18 : .1,
                              ),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              stageLabel,
                              style: _t(13, w: FontWeight.w700, c: stageColor),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (order['prices_hidden'] != true)
                        Text(
                          _money(
                            order['customer_payable_minor'] ??
                                order['vendor_payable_minor'],
                          ),
                          style: _t(
                            34,
                            w: FontWeight.w800,
                          ).copyWith(letterSpacing: -1, height: 1.1),
                        ),
                      const SizedBox(height: 6),
                      Text(
                        [
                          if (customer.isNotEmpty) customer,
                          '$count item${count == 1 ? '' : 's'}',
                          _ago(order['created_at']),
                        ].where((s) => s.isNotEmpty).join(' · '),
                        style: _t(14.5, c: _muted),
                      ),
                      if (_step(status) >= 0) _track(status, shop),
                      ?now,
                      // What was ordered.
                      _label('Items'),
                      for (var i = 0; i < lines.length; i++) ...[
                        if (i > 0) Divider(height: 1, color: _rule),
                        _itemRow(lines[i], order),
                      ],
                      if (order['prices_hidden'] != true) ...[
                        const SizedBox(height: 8),
                        Divider(height: 1, color: _rule),
                        const SizedBox(height: 8),
                        _sumRow('Items', order['product_subtotal_minor']),
                        if (delivered > 0) _sumRow('Delivery', delivered),
                        _sumRow(
                          'Customer paid',
                          order['customer_payable_minor'],
                        ),
                        if (((widget.earning?['commission_minor'] as num?) ??
                                0) >
                            0)
                          _sumRow(
                            'Karryam fee',
                            -((widget.earning!['commission_minor'] as num)
                                .toInt()),
                          ),
                        if (((widget.earning?['refunded_minor'] as num?) ?? 0) >
                            0)
                          _sumRow(
                            'Refunded',
                            -((widget.earning!['refunded_minor'] as num)
                                .toInt()),
                          ),
                        const SizedBox(height: 4),
                        _sumRow(
                          'You receive',
                          order['vendor_payable_minor'],
                          strong: true,
                        ),
                      ],
                      if (shop && c.picking.isNotEmpty)
                        ..._pickingSection(status),
                      // Who and how.
                      _label(pickup ? 'Pickup' : 'Delivery'),
                      // The customer, with Message and Call; sample orders
                      // show the same row without a real chat behind it.
                      if (_sample)
                        OrderChatSection.preview(
                          name: customer.isEmpty ? 'Customer' : customer,
                          photoUrl: order['customer_photo_url']?.toString(),
                          onPreview: () => showVendorToast(
                            context,
                            'Sample order. Chat isn’t available.',
                          ),
                        )
                      else if (widget.runtime.chat case final hub?)
                        OrderChatSection(
                          hub: hub,
                          vendorOrderId: widget.id,
                          fallbackPhotoUrl: order['customer_photo_url']
                              ?.toString(),
                        )
                      else if (customer.isNotEmpty)
                        _personRow(
                          customer,
                          'Customer',
                          photo: order['customer_photo_url']?.toString(),
                        ),
                      // Where it goes: only when there is something to say.
                      if (pickup || area.isNotEmpty)
                        _personRow(
                          pickup ? 'Customer pickup' : area,
                          pickup ? 'They collect it from you' : 'Delivery area',
                          icon: pickup
                              ? Icons.storefront_outlined
                              : Icons.location_on_outlined,
                        ),
                      if (!pickup)
                        order['delivery_responsibility'] ==
                                'VENDOR_OWN_DELIVERY'
                            ? _personRow(
                                'Your own rider',
                                'Rider',
                                icon: Icons.delivery_dining_outlined,
                              )
                            : rider['first_name']?.toString().isNotEmpty == true
                            ? _personRow(
                                rider['first_name'].toString(),
                                (rider['vehicle'] ?? '').toString().isEmpty
                                    ? 'Rider'
                                    : 'Rider · ${rider['vehicle']}',
                                photo: rider['photo_url']?.toString(),
                              )
                            : _personRow(
                                _step(status) >= 3
                                    ? 'Karryam rider'
                                    : const {
                                        'READY',
                                        'READY_FOR_PICKUP',
                                      }.contains(status)
                                    ? 'Finding a rider'
                                    : 'Karryam rider',
                                _step(status) >= 3
                                    ? 'Rider · on the way to the customer'
                                    : const {
                                        'READY',
                                        'READY_FOR_PICKUP',
                                      }.contains(status)
                                    ? 'Rider · we’ll show who’s coming'
                                    : 'Rider · booked when it’s ready',
                                icon: Icons.two_wheeler_outlined,
                              ),
                      if (order['cancel_reason_code']?.toString().isNotEmpty ==
                              true ||
                          order['rejection_reason']?.toString().isNotEmpty ==
                              true)
                        _infoRow(
                          Icons.info_outline_rounded,
                          dashboardLabel(
                            order['rejection_reason'] ??
                                order['cancel_reason_code'],
                          ),
                        ),
                      // Quiet footer.
                      const SizedBox(height: 28),
                      InkWell(
                        onTap: () => _menu('copy', order),
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            'Order #${shortOrderId(widget.id)} · Placed ${_when(order['created_at'])}',
                            style: _t(13, c: _muted),
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: _sample
                              ? null
                              : () => _menu('help', order),
                          style: TextButton.styleFrom(
                            foregroundColor: _teal,
                            padding: EdgeInsets.zero,
                            textStyle: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          child: const Text('Need help with this order?'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
        bottomNavigationBar:
            order == null || (primary == null && reject == null)
            ? null
            : Container(
                decoration: BoxDecoration(
                  color: _dark ? const Color(0xFF202124) : Colors.white,
                  border: Border(top: BorderSide(color: _rule)),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                    child: Row(
                      children: [
                        if (fresh && reject != null) ...[
                          TextButton(
                            onPressed: c.busy || !(_sample || _can(reject))
                                ? null
                                : () => _act(reject),
                            style: TextButton.styleFrom(
                              foregroundColor: _muted,
                              minimumSize: const Size(0, 54),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              textStyle: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            child: const Text('Decline'),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (primary != null &&
                            const {
                              'pack',
                              'ready-for-pickup',
                            }.contains(primary!.route) &&
                            shop &&
                            _toPick > 0)
                          Expanded(
                            child: FilledButton(
                              onPressed: null,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(54),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              child: Text(
                                _toPick == 1
                                    ? 'Pick 1 more item'
                                    : 'Pick $_toPick more items',
                              ),
                            ),
                          )
                        else if (primary != null)
                          Expanded(
                            child: FilledButton(
                              onPressed: c.busy || !(_sample || _can(primary!))
                                  ? null
                                  : () => _act(primary!),
                              style: FilledButton.styleFrom(
                                backgroundColor: _fill,
                                foregroundColor: _onTeal,
                                minimumSize: const Size.fromHeight(54),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              child: c.busy
                                  ? SizedBox.square(
                                      dimension: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.4,
                                        color: _onTeal,
                                      ),
                                    )
                                  : Text(_primaryLabel(primary!)),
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

  bool _can(OrderAction action) =>
      c.can('/api/v1/vendor/commerce/orders/{vendorOrderId}/${action.route}');

  /// Which picking row is open for its extra controls, and whether the
  /// finished checklist is unfolded.
  String? _openPick;
  bool _pickedOpen = false;

  /// Picking as a checklist while staff collect items; once the order has
  /// moved on, one line that can be opened.
  static bool _recorded(JsonObject r) =>
      r['HasOutcome'] == true || r['State'] == 'COMPLETE';

  /// Items still without a picking result, for the main button.
  int get _toPick => c.picking.where((r) => !_recorded(r)).length;

  /// The usual case in one tap: every unit of this item was found.
  Future<void> _pickAll(JsonObject row) async {
    final lineId = row['OrderLineID']?.toString();
    final version = row['Version'];
    final ordered = (row['OrderedQuantity'] as num?)?.toInt() ?? 0;
    if (lineId == null || version is! int || ordered <= 0) return;
    HapticFeedback.selectionClick();
    if (_sample) {
      setState(() {
        row['QuantityFound'] = ordered;
        row['State'] = 'COMPLETE';
        row['HasOutcome'] = true;
      });
      return;
    }
    final ok = await c.line(lineId, 'availability', {
      'picked_quantity': ordered,
      'unavailable_quantity': 0,
      'outcome': 'FULLY_AVAILABLE',
    }, version);
    if (!mounted) return;
    if (!ok) {
      showVendorToast(context, 'Couldn\u2019t record that item. Try again.');
    }
  }

  List<Widget> _pickingSection(String status) {
    final working = const {
      'ACCEPTED',
      'PREPARING',
      'PICKING',
      'PACKING',
      'SUBSTITUTION_REQUIRED',
      'AWAITING_CUSTOMER',
    }.contains(status);
    int found(JsonObject r) => (r['QuantityFound'] as num?)?.toInt() ?? 0;
    int wanted(JsonObject r) => (r['OrderedQuantity'] as num?)?.toInt() ?? 0;
    final rows = c.picking;
    final done = rows
        .where((r) => wanted(r) > 0 && found(r) >= wanted(r))
        .length;
    final recorded = rows.where(_recorded).length;
    if (!working) {
      return [
        const SizedBox(height: 20),
        InkWell(
          onTap: () => setState(() => _pickedOpen = !_pickedOpen),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Icon(
                  recorded == 0
                      ? Icons.info_outline_rounded
                      : Icons.check_circle_rounded,
                  color: recorded == 0 ? _amber : _teal,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    recorded == 0
                        ? 'Packed without recording picks'
                        : done == rows.length
                        ? 'All ${rows.length} items picked'
                        : '$done of ${rows.length} items picked in full',
                    style: _t(15, w: FontWeight.w600),
                  ),
                ),
                Icon(
                  _pickedOpen
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  color: _muted,
                ),
              ],
            ),
          ),
        ),
        if (_pickedOpen)
          for (final r in rows)
            _pickRow(r, found(r), wanted(r), editable: false),
      ];
    }
    return [
      _label('Picking · $done of ${rows.length} items picked'),
      Text(
        'Tick each item as you find it. Tap the name if you found fewer.',
        style: _t(13.5, c: _muted),
      ),
      const SizedBox(height: 4),
      for (final r in rows) _pickRow(r, found(r), wanted(r), editable: true),
    ];
  }

  Widget _pickRow(
    JsonObject row,
    int found,
    int wanted, {
    required bool editable,
  }) {
    final id = row['OrderLineID']?.toString() ?? '';
    final line = (c.order!['lines'] as List? ?? [])
        .map(jsonObject)
        .where((l) => l['id'] == row['OrderLineID'])
        .firstOrNull;
    final name = line?['item_name']?.toString() ?? 'Item';
    final complete = wanted > 0 && found >= wanted;
    final short = !complete && _recorded(row);
    final open = editable && _openPick == id;
    final box = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 26,
      height: 26,
      decoration: BoxDecoration(
        color: complete ? _fill : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: complete ? _teal : (short ? _amber : _muted),
          width: 2,
        ),
      ),
      child: complete
          ? Icon(Icons.check_rounded, size: 18, color: _onTeal)
          : short
          ? Icon(Icons.remove_rounded, size: 18, color: _amber)
          : null,
    );
    return Column(
      children: [
        Row(
          children: [
            InkResponse(
              onTap: editable && !complete && !c.busy
                  ? () => _pickAll(row)
                  : null,
              radius: 24,
              child: Padding(padding: const EdgeInsets.all(8), child: box),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: InkWell(
                onTap: editable
                    ? () => setState(() => _openPick = open ? null : id)
                    : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${wanted > 1 ? '$wanted\u00d7 ' : ''}$name',
                          style: _t(
                            15,
                            w: FontWeight.w600,
                          ).copyWith(color: complete ? _muted : _ink),
                        ),
                      ),
                      Text(
                        complete
                            ? 'Done'
                            : short
                            ? '$found of $wanted'
                            : 'Pick $wanted',
                        style: _t(
                          14,
                          w: FontWeight.w700,
                          c: complete ? _green : (short ? _amber : _teal),
                        ),
                      ),
                      if (editable) ...[
                        const SizedBox(width: 4),
                        Icon(
                          open
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          color: _muted,
                          size: 20,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        if (open) _picking(row),
        Divider(height: 1, color: _rule),
      ],
    );
  }

  Widget _picking(JsonObject row) {
    final mutable = [
      'ACCEPTED',
      'PREPARING',
      'PICKING',
      'SUBSTITUTION_REQUIRED',
      'AWAITING_CUSTOMER',
    ].contains(c.order!['status']);
    return _card([
      Text(
        'Found ${row['QuantityFound'] ?? 0} of ${row['OrderedQuantity'] ?? 0}',
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      if (row['QuantityFound'] is int &&
          row['OrderedQuantity'] is int &&
          (row['OrderedQuantity'] as int) > 0)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value:
                  ((row['QuantityFound'] as int) /
                          (row['OrderedQuantity'] as int))
                      .clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: Color(0xFFE5EBEE).forSurface(context),
              color:
                  (row['State'] == 'BLOCKED'
                          ? const Color(0xFF986013)
                          : KarryamColors.tealInk)
                      .forInk(context),
            ),
          ),
        ),
      Text(
        dashboardLabel(row['State']),
        style: TextStyle(
          color:
              (row['State'] == 'BLOCKED'
                      ? const Color(0xFF9A650D)
                      : row['State'] == 'COMPLETE'
                      ? KarryamColors.tealInk
                      : KarryamColors.indigo)
                  .forInk(context),
        ),
      ),
      for (final raw in row['QualityPreferences'] as List? ?? [])
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            '${dashboardLabel((raw as Map)['type'])}: ${raw['value']}',
          ),
        ),
      if (row['SubstitutionPolicy'] != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'If unavailable: ${dashboardLabel(row['SubstitutionPolicy'])}',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ..._savedEvidence(row),
      if (mutable &&
          [
            'SPECIFIC_REPLACEMENT',
            'SAME_BRAND',
            'SIMILAR_WITHIN_PRICE_TOLERANCE',
            'VENDOR_SUGGEST_AND_APPROVE',
            'CONTACT_FIRST',
          ].contains(row['SubstitutionPolicy']))
        TextButton(
          onPressed:
              c.can(
                '/api/v1/vendor/commerce/orders/{vendorOrderId}/lines/{lineId}/substitutions',
              )
              ? () => _substitute(row)
              : null,
          child: const Text('Suggest replacement'),
        ),
      if (mutable &&
          row['Measurement'] is Map &&
          ![
            'FINALIZED',
            'FINANCIAL_PENDING',
          ].contains(jsonObject(row['Measurement'])['state']))
        TextButton.icon(
          onPressed:
              c.can(
                '/api/v1/vendor/commerce/orders/{vendorOrderId}/lines/{lineId}/actual-quantity',
              )
              ? () => _measurement(row)
              : null,
          icon: const Icon(Icons.scale_outlined),
          label: const Text('Record measurement'),
        ),
      if (mutable)
        Wrap(
          spacing: 8,
          children: [
            TextButton(
              onPressed:
                  row['MeasurementMode'] == 'FIXED_UNIT' &&
                      c.can(
                        '/api/v1/vendor/commerce/orders/{vendorOrderId}/lines/{lineId}/availability',
                      )
                  ? () => _line(row, 'availability')
                  : null,
              child: const Text('Availability'),
            ),
            TextButton(
              onPressed:
                  c.can(
                    '/api/v1/vendor/commerce/orders/{vendorOrderId}/lines/{lineId}/quality',
                  )
                  ? () => _line(row, 'quality')
                  : null,
              child: const Text('Quality'),
            ),
          ],
        ),
    ]);
  }
}

/// A short, readable order reference: the last 8 characters of the id,
/// upper-cased (e.g. vor_9f3c...e21b -> #93C1E21B). The full id is still copied.
String shortOrderId(String id) {
  final clean = id.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
  return (clean.length > 8 ? clean.substring(clean.length - 8) : clean)
      .toUpperCase();
}
