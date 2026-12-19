import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../media/ui/vendor_media_screen.dart';
import '../../orders/ui/order_detail_screen.dart' show shortOrderId;
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/branch_settings_screen.dart';
import '../state/catalogue_entries.dart';
import 'dashboard_format.dart' show dashboardLabel;
import 'home_sections.dart' show homeNaira;

// One small palette and one type scale for the whole home screen:
// 12 caption, 13 secondary, 15 body, 17 section, 22 key figures.
const _navy = Color(0xFF0B1F44);
const _muted = Color(0xFF5B6B7D);
const _teal = Color(0xFF00A893);
const _tealInk = Color(0xFF007D6D);
const _line = Color(0xFFE6EBEF);
const _up = Color(0xFF16A34A);
const _amber = Color(0xFFB45309);
const _down = Color(0xFFDC2626);

/// The one card style: flat, white, hairline border.
BoxDecoration _card(BuildContext context, {Color? border}) => BoxDecoration(
  color: Colors.white.forSurface(context),
  borderRadius: BorderRadius.circular(16),
  border: Border.all(color: (border ?? _line).forOutline(context)),
);

TextStyle _text(
  BuildContext context,
  double size, {
  FontWeight weight = FontWeight.w400,
  Color color = _navy,
}) => TextStyle(
  fontSize: size,
  fontWeight: weight,
  color: color.forInk(context),
  height: 1.3,
);

DateTime? _at(JsonObject o) =>
    DateTime.tryParse(o['created_at']?.toString() ?? '')?.toLocal();
bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
const _gone = {'CANCELLED', 'REJECTED'};

String timeAgo(DateTime? at) {
  if (at == null) return '';
  final d = DateTime.now().difference(at);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  return '${d.inDays}d ago';
}

/// "2× Jollof rice, 1× Plantain".
String _items(JsonObject order) {
  final lines = (order['lines'] as List? ?? const []).map(jsonObject);
  return lines
      .map((l) {
        final name = l['item_name']?.toString() ?? '';
        final q = (l['quantity'] as num?)?.toInt();
        return q == null || q <= 1 ? name : '$q× $name';
      })
      .where((s) => s.isNotEmpty)
      .join(', ');
}

/// Rebuilds its child every minute so "5 min ago" stays true.
class _Ticker extends StatefulWidget {
  const _Ticker({required this.builder});
  final WidgetBuilder builder;
  @override
  State<_Ticker> createState() => _TickerState();
}

class _TickerState extends State<_Ticker> {
  late final Timer _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// Section title, an optional count and "View all".
class V2Title extends StatelessWidget {
  const V2Title(this.title, {super.key, this.count, this.onViewAll});
  final String title;
  final int? count;
  final VoidCallback? onViewAll;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 10),
    child: Row(
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _text(context, 17, weight: FontWeight.w700),
          ),
        ),
        if (count != null && count! > 0) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: _teal.withValues(alpha: .14),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '$count',
              style: _text(
                context,
                12,
                weight: FontWeight.w700,
                color: _tealInk,
              ),
            ),
          ),
        ],
        const Spacer(),
        if (onViewAll != null)
          TextButton(
            onPressed: onViewAll,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 36),
            ),
            child: Text(
              'View all',
              style: _text(
                context,
                13,
                weight: FontWeight.w600,
                color: _tealInk,
              ),
            ),
          ),
      ],
    ),
  );
}

/// The business's initials in a teal circle, for the header.
class V2BusinessAvatar extends StatelessWidget {
  const V2BusinessAvatar(this.name, {super.key});
  final String name;
  @override
  Widget build(BuildContext context) {
    final words = name
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty && RegExp(r'[A-Za-z0-9]').hasMatch(w[0]))
        .toList();
    final initials = words.take(2).map((w) => w[0].toUpperCase()).join();
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: _teal, shape: BoxShape.circle),
      child: Text(
        initials.isEmpty ? 'K' : initials,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Taking orders or closed: a slim bar with a switch. Closing asks first.
class V2OpenCard extends StatefulWidget {
  const V2OpenCard({super.key, required this.runtime, required this.branch});
  final VendorRuntime runtime;
  final JsonObject branch;
  @override
  State<V2OpenCard> createState() => _V2OpenCardState();
}

class _V2OpenCardState extends State<V2OpenCard> {
  late final c = SettingsController(
    widget.runtime.backend,
    SettingsKind.branches,
  );
  static const _path = '$branchSettingsBase/operations-settings';

  /// The last status read per branch, so the bar shows it at once when it
  /// scrolls back into view. Only successful reads are kept.
  static final _known = <String, JsonObject>{};
  JsonObject? _record;
  bool _failed = false, _saving = false;

  @override
  void initState() {
    super.initState();
    _record = _known['${widget.branch['id']}'];
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant V2OpenCard old) {
    super.didUpdateWidget(old);
    if (old.branch['id'] != widget.branch['id']) {
      setState(() {
        _record = _known['${widget.branch['id']}'];
        _failed = false;
      });
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final id = '${widget.branch['id']}';
    try {
      await c.load();
      final r = await c.read(_path, parameters: c.params(widget.branch));
      // No saved setting yet: a new branch takes orders by default.
      final record = r.data == null ? <String, dynamic>{} : r.object;
      _known[id] = record;
      if (mounted && '${widget.branch['id']}' == id) {
        setState(() {
          _record = record;
          _failed = false;
        });
      }
    } catch (_) {
      // Never guess "open": say the status is unknown and offer a retry.
      if (mounted && _record == null) setState(() => _failed = true);
    }
  }

  bool get _open =>
      _record != null &&
      (_record!.isEmpty || _record!['accepting_new_orders'] == true);

  bool get _canChange => c.allowed('PUT', _path);

  Future<void> _toggle(bool next) async {
    final record = _record;
    if (record == null || _saving) return;
    if (!next) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Stop taking orders?'),
          content: const Text(
            'Customers won\'t be able to order from this branch until you open again. Orders already placed are not affected.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep open'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: FilledButton.styleFrom(backgroundColor: _amber),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    setState(() => _saving = true);
    final saved = await c.mutate('PUT', _path, {
      'schema_version': 1,
      'accepting_new_orders': next,
      'pickup_enabled': record['pickup_enabled'] == true,
      // The read may carry the version as a number or a string; the save
      // contract wants an integer.
      'expected_version': int.tryParse('${record['version'] ?? 0}') ?? 0,
    }, parameters: c.params(widget.branch));
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved) {
      await _load();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(c.error ?? c.feedback ?? 'Not changed.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final known = _record != null;
    final open = _open;
    final tone = !known
        ? _muted
        : open
        ? _up
        : _amber;
    final title = _failed && !known
        ? 'Status unavailable'
        : !known
        ? 'Checking status…'
        : open
        ? 'Taking orders'
        : 'Closed';
    final subtitle = _failed && !known
        ? 'Could not load your status. Tap to retry.'
        : !known
        ? ''
        : !_canChange
        ? 'Only a manager can change this'
        : open
        ? 'Customers can order now'
        : 'Customers can\'t order from this branch';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _failed && !known ? () => unawaited(_load()) : null,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
          decoration: _card(
            context,
            border: known && !open ? _amber.withValues(alpha: .45) : null,
          ),
          child: Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: _text(context, 15, weight: FontWeight.w700),
                    ),
                    if (subtitle.isNotEmpty)
                      Text(subtitle, style: _text(context, 12, color: _muted)),
                  ],
                ),
              ),
              if (known)
                Switch(
                  value: open,
                  activeThumbColor: Colors.white,
                  activeTrackColor: _teal,
                  onChanged: _saving || !_canChange ? null : _toggle,
                )
              else if (!_failed)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Icon(Icons.refresh_rounded, color: _muted),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Today in one row: sales, orders and rating.
class V2Stats extends StatefulWidget {
  const V2Stats({
    super.key,
    required this.runtime,
    required this.orders,
    required this.branchId,
    this.onRating,
  });
  final VendorRuntime runtime;
  final List<JsonObject> orders;
  final String? branchId;
  final VoidCallback? onRating;
  @override
  State<V2Stats> createState() => _V2StatsState();
}

class _V2StatsState extends State<V2Stats> {
  double? _rating;
  int _reviews = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadRating());
  }

  @override
  void didUpdateWidget(covariant V2Stats old) {
    super.didUpdateWidget(old);
    if (old.branchId != widget.branchId) {
      setState(() {
        _rating = null;
        _reviews = 0;
      });
      unawaited(_loadRating());
    }
  }

  Future<void> _loadRating() async {
    final b = widget.branchId;
    if (b == null) return;
    try {
      final data = (await widget.runtime.backend.ordersApi.request(
        'GET',
        '/api/v1/vendor/commerce/orders/reviews',
        query: {'branch_id': b, 'limit': '1'},
      )).object;
      final s = jsonObject(data['summary'] ?? {});
      final count = (s['count'] as num?)?.toInt() ?? 0;
      if (mounted && widget.branchId == b) {
        setState(() {
          _rating = count > 0 ? (s['average'] as num?)?.toDouble() : null;
          _reviews = count;
        });
      }
    } catch (_) {
      // The rating is a nice-to-have: the row keeps "No reviews".
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = widget.orders.where((o) {
      final at = _at(o);
      return at != null && _sameDay(at, now) && !_gone.contains(o['status']);
    }).toList();
    final sales = today.fold<int>(
      0,
      (s, o) => s + ((o['vendor_payable_minor'] as num?)?.toInt() ?? 0),
    );
    Widget cell(String value, String label, {VoidCallback? onTap}) => Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
          child: Column(
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: _text(context, 20, weight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _text(context, 12, color: _muted),
              ),
            ],
          ),
        ),
      ),
    );
    Widget divider() =>
        Container(width: 1, height: 32, color: _line.forOutline(context));
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: _card(context),
      child: Row(
        children: [
          cell(homeNaira(sales), 'Sales today'),
          divider(),
          cell('${today.length}', 'Orders today'),
          divider(),
          cell(
            _rating == null ? '–' : '★ ${_rating!.toStringAsFixed(1)}',
            _reviews == 0
                ? 'No reviews yet'
                : '$_reviews review${_reviews == 1 ? '' : 's'}',
            onTap: widget.onRating,
          ),
        ],
      ),
    );
  }
}

/// Available balance with Withdraw, and what is still on its way.
class V2Balance extends StatelessWidget {
  const V2Balance({
    super.key,
    required this.availableMinor,
    required this.pendingMinor,
    required this.visible,
    this.onToggle,
    this.onWithdraw,
  });
  final Object? availableMinor, pendingMinor;
  final bool visible;
  final VoidCallback? onToggle, onWithdraw;

  @override
  Widget build(BuildContext context) {
    final pending = pendingMinor is int && pendingMinor != 0;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
      decoration: _card(context),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        'Available balance',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _text(context, 13, color: _muted),
                      ),
                    ),
                    IconButton(
                      onPressed: onToggle,
                      visualDensity: VisualDensity.compact,
                      iconSize: 18,
                      tooltip: visible ? 'Hide balances' : 'Show balances',
                      icon: Icon(
                        visible
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        color: _muted.forInk(context),
                      ),
                    ),
                  ],
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    visible ? homeNaira(availableMinor) : '₦ ••••••',
                    style: _text(context, 22, weight: FontWeight.w700),
                  ),
                ),
                if (pending) ...[
                  const SizedBox(height: 2),
                  Text(
                    visible
                        ? '${homeNaira(pendingMinor)} pending until deliveries finish'
                        : 'More pending until deliveries finish',
                    style: _text(context, 12, color: _muted),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: onWithdraw,
            style: FilledButton.styleFrom(
              backgroundColor: _teal,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              textStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: const Text('Withdraw'),
          ),
        ],
      ),
    );
  }
}

/// Order number, how it leaves (delivery or pickup) and its age.
class _OrderHead extends StatelessWidget {
  const _OrderHead(this.order, {this.trailing, this.showMode = true});
  final JsonObject order;
  final Widget? trailing;
  final bool showMode;
  @override
  Widget build(BuildContext context) {
    final mode = showMode ? order['fulfilment_mode']?.toString() ?? '' : '';
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  '#${shortOrderId(order['vendor_order_id']?.toString() ?? '')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _text(context, 15, weight: FontWeight.w700),
                ),
              ),
              if (mode.isNotEmpty) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: _line.forSurface(context),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      dashboardLabel(mode),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _text(
                        context,
                        12,
                        weight: FontWeight.w600,
                        color: _muted,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        trailing ??
            _Ticker(
              builder: (context) => Text(
                timeAgo(_at(order)),
                style: _text(context, 12, color: _muted),
              ),
            ),
      ],
    );
  }
}

/// A new order waiting for the vendor: what it is, and Accept or Decline.
class V2NewOrder extends StatelessWidget {
  const V2NewOrder({
    super.key,
    required this.order,
    required this.onOpen,
    required this.onAccept,
    required this.onDecline,
  });
  final JsonObject order;
  final VoidCallback onOpen, onAccept, onDecline;

  @override
  Widget build(BuildContext context) {
    final items = _items(order);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            decoration: _card(context, border: _teal.withValues(alpha: .55)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _OrderHead(order),
                const SizedBox(height: 6),
                Text(
                  items.isEmpty ? 'Tap to see items' : items,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _text(context, 13, color: _muted),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        homeNaira(order['vendor_payable_minor']),
                        style: _text(context, 17, weight: FontWeight.w700),
                      ),
                    ),
                    OutlinedButton(
                      onPressed: onDecline,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _down,
                        side: BorderSide(color: _down.withValues(alpha: .4)),
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Decline'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: onAccept,
                      style: FilledButton.styleFrom(
                        backgroundColor: _teal,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: const Text('Accept'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// An accepted order being worked: its stage, and tap to take the next step.
class V2LiveOrder extends StatelessWidget {
  const V2LiveOrder({
    super.key,
    required this.runtime,
    required this.order,
    required this.catalogue,
    required this.onOpen,
  });
  final VendorRuntime runtime;
  final JsonObject order;
  final List<CatalogueItem> catalogue;
  final VoidCallback onOpen;

  static (String, Color) stage(Object? status) => switch (status) {
    'READY' || 'READY_FOR_PICKUP' => ('Ready', _up),
    'PICKED_UP' || 'HANDED_OVER' || 'DELIVERING' => ('With rider', _tealInk),
    'SUBSTITUTION_REQUIRED' ||
    'AWAITING_CUSTOMER' => ('Waiting on customer', _amber),
    'PICKING' => ('Picking', _amber),
    'PACKING' => ('Packing', _amber),
    'ACCEPTED' => ('Accepted', _amber),
    _ => ('Preparing', _amber),
  };

  @override
  Widget build(BuildContext context) {
    final items = _items(order);
    final (label, tone) = stage(order['status']);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: _card(context),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox.square(
                    dimension: 52,
                    child: _photo(context, runtime, order, catalogue, 22),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _OrderHead(
                        order,
                        showMode: false,
                        trailing: _Pill(label, tone),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        items.isEmpty
                            ? homeNaira(order['vendor_payable_minor'])
                            : '$items  ·  ${homeNaira(order['vendor_payable_minor'])}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _text(context, 13, color: _muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  color: _muted.forInk(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.label, this.tone);
  final String label;
  final Color tone;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: tone.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: tone.forInk(context),
      ),
    ),
  );
}

/// One finished or past order in a single line.
class V2RecentOrder extends StatelessWidget {
  const V2RecentOrder({
    super.key,
    required this.runtime,
    required this.order,
    required this.catalogue,
    required this.onOpen,
  });
  final VendorRuntime runtime;
  final JsonObject order;
  final List<CatalogueItem> catalogue;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final status = order['status']?.toString() ?? '';
    final done = const {'DELIVERED', 'COMPLETED'}.contains(status);
    final gone = _gone.contains(status);
    final tone = done
        ? _up
        : gone
        ? _down
        : _amber;
    final label = done
        ? 'Delivered'
        : gone
        ? 'Cancelled'
        : 'In progress';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: _card(context),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '#${shortOrderId(order['vendor_order_id']?.toString() ?? '')}',
                        style: _text(context, 15, weight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${_items(order).isEmpty ? 'Order' : _items(order)}  ·  ${homeNaira(order['vendor_payable_minor'])}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _text(context, 13, color: _muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _Pill(label, tone),
                    const SizedBox(height: 4),
                    Text(
                      timeAgo(_at(order)),
                      style: _text(context, 12, color: _muted),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The photo of the order's first item that has one in the catalogue,
/// matched by item reference or name; a soft placeholder otherwise.
Widget _photo(
  BuildContext context,
  VendorRuntime runtime,
  JsonObject order,
  List<CatalogueItem> catalogue,
  double iconSize,
) {
  final lines = (order['lines'] as List? ?? const []).map(jsonObject).toList();
  final shop = order['domain'] == 'SHOP';
  // Each line carries its item's current photo; use the first one.
  for (final l in lines) {
    final refs = (l['media_refs'] as List? ?? const []).map((e) => '$e');
    final ref = refs.where((r) => r.isNotEmpty).firstOrNull;
    final item = l['item_ref']?.toString() ?? '';
    if (ref != null && item.isNotEmpty) {
      return MediaPreview(
        runtime: runtime,
        targetType: shop ? 'SHOP_PRODUCT' : 'FOOD_ITEM',
        targetRef: item,
        ref: ref,
      );
    }
  }
  CatalogueItem? match;
  for (final l in lines) {
    final ref = l['item_ref']?.toString();
    final name = l['item_name']?.toString().trim().toLowerCase();
    match = catalogue
        .where(
          (e) =>
              e.mediaRef != null &&
              (e.id == ref || e.name.trim().toLowerCase() == name),
        )
        .firstOrNull;
    if (match != null) break;
  }
  if (match == null) {
    return Container(
      color: _teal.withValues(alpha: .10),
      child: Icon(
        shop ? Icons.shopping_bag_outlined : Icons.restaurant_rounded,
        color: _tealInk.forInk(context),
        size: iconSize,
      ),
    );
  }
  return MediaPreview(
    runtime: runtime,
    targetType: match.mediaTarget,
    targetRef: match.id,
    ref: match.mediaRef!,
  );
}

/// No orders right now: a calm empty state.
class V2NoLiveOrders extends StatelessWidget {
  const V2NoLiveOrders({super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
    decoration: _card(context),
    child: Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: _teal.withValues(alpha: .10),
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.receipt_long_rounded,
            size: 22,
            color: _tealInk.forInk(context),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'No orders right now',
                style: _text(context, 15, weight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                'New orders appear here the moment they come in.',
                style: _text(context, 13, color: _muted),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
