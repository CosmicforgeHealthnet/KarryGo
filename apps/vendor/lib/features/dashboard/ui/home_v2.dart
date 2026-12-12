import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../media/ui/vendor_media_screen.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/branch_settings_screen.dart';
import '../state/catalogue_entries.dart';
import 'home_sections.dart' show homeNaira;

const _navy = Color(0xFF0B1F44);
const _muted = Color(0xFF6B7A8C);
const _teal = Color(0xFF00A893);
const _tealDeep = Color(0xFF0B6E66);
const _line = Color(0xFFE8EEF0);
const _up = Color(0xFF16A34A);
const _down = Color(0xFFDC2626);

BoxDecoration _card(BuildContext context) => BoxDecoration(
  color: Colors.white.forSurface(context),
  borderRadius: BorderRadius.circular(22),
  border: Border.all(color: _line.forOutline(context)),
  boxShadow: [
    BoxShadow(
      color: _navy.withValues(alpha: .05),
      blurRadius: 18,
      offset: const Offset(0, 6),
    ),
  ],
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

/// Section title with "View All →" on the same line.
class V2Title extends StatelessWidget {
  const V2Title(this.title, {super.key, this.onViewAll});
  final String title;
  final VoidCallback? onViewAll;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 26, bottom: 12),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w700,
              letterSpacing: -.3,
              color: _navy.forInk(context),
            ),
          ),
        ),
        if (onViewAll != null)
          InkWell(
            onTap: onViewAll,
            child: Row(
              children: [
                Text(
                  'View All',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: _teal.forInk(context),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.arrow_forward_rounded,
                  size: 18,
                  color: _teal.forInk(context),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

/// "Orders are Open" with a big switch: the branch's taking-orders setting.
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
  JsonObject? _record;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant V2OpenCard old) {
    super.didUpdateWidget(old);
    if (old.branch['id'] != widget.branch['id']) unawaited(_load());
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await c.load();
      final r = await c.read(_path, parameters: c.params(widget.branch));
      if (mounted) setState(() => _record = r.data == null ? {} : r.object);
    } catch (_) {
      if (mounted) setState(() => _record = {});
    }
  }

  bool get _open =>
      _record != null &&
      (_record!.isEmpty || _record!['accepting_new_orders'] == true);

  Future<void> _toggle(bool next) async {
    final record = _record;
    if (record == null || _saving || !c.allowed('PUT', _path)) return;
    setState(() => _saving = true);
    final saved = await c.mutate('PUT', _path, {
      'schema_version': 1,
      'accepting_new_orders': next,
      'pickup_enabled': record['pickup_enabled'] == true,
      'expected_version': record['version'] ?? 0,
    }, parameters: c.params(widget.branch));
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved) {
      await _load();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(c.feedback ?? c.error ?? 'Not changed.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = _open;
    final dot = open ? _up : const Color(0xFFD97706);
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 20, 18, 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: open
              ? [
                  const Color(0xFFDDF6F1).forSurface(context),
                  const Color(0xFFB8EDE3).forSurface(context),
                ]
              : [
                  const Color(0xFFFFF4E0).forSurface(context),
                  const Color(0xFFFDE7C2).forSurface(context),
                ],
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Orders are',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: _navy.forInk(context),
                  ),
                ),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        _record == null
                            ? '…'
                            : open
                            ? 'Open'
                            : 'Closed',
                        style: TextStyle(
                          fontSize: 38,
                          height: 1.15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1,
                          color: _navy.forInk(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: dot,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ),
                Text(
                  open ? 'Accepting new orders' : 'Not taking new orders',
                  style: TextStyle(
                    fontSize: 15,
                    color: _navy.withValues(alpha: .75).forInk(context),
                  ),
                ),
              ],
            ),
          ),
          Transform.scale(
            scale: 1.25,
            child: Switch(
              value: open,
              activeThumbColor: Colors.white,
              activeTrackColor: _teal,
              onChanged: _record == null || _saving ? null : _toggle,
            ),
          ),
        ],
      ),
    );
  }
}

/// Orders today, sales today and rating, each with a trend and a 7-day line.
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

  @override
  void initState() {
    super.initState();
    unawaited(_loadRating());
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
      if (mounted && ((s['count'] as num?)?.toInt() ?? 0) > 0) {
        setState(() => _rating = (s['average'] as num?)?.toDouble());
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final days = [for (var i = 6; i >= 0; i--) now.subtract(Duration(days: i))];
    List<JsonObject> on(DateTime d) => widget.orders.where((o) {
      final at = _at(o);
      return at != null && _sameDay(at, d) && !_gone.contains(o['status']);
    }).toList();
    int sales(List<JsonObject> l) => l.fold(
      0,
      (s, o) => s + ((o['vendor_payable_minor'] as num?)?.toInt() ?? 0),
    );
    final counts = [for (final d in days) on(d).length.toDouble()];
    final money = [for (final d in days) sales(on(d)).toDouble()];
    String? trend(double today, double yesterday) {
      if (yesterday <= 0) return null;
      final p = ((today - yesterday) / yesterday * 100).round();
      return '${p >= 0 ? '↑' : '↓'} ${p.abs()}%';
    }

    return Row(
      children: [
        _StatCard(
          icon: Icons.shopping_cart_rounded,
          value: '${counts.last.toInt()}',
          label: 'Orders Today',
          trend: trend(counts.last, counts[5]),
          series: counts,
        ),
        const SizedBox(width: 10),
        _StatCard(
          icon: Icons.payments_rounded,
          value: homeNaira(money.last.toInt()),
          label: 'Sales Today',
          trend: trend(money.last, money[5]),
          series: money,
        ),
        const SizedBox(width: 10),
        _StatCard(
          icon: Icons.star_rounded,
          value: _rating == null ? 'New' : _rating!.toStringAsFixed(1),
          label: 'Rating',
          series: const [],
          onTap: widget.onRating,
        ),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.value,
    required this.label,
    required this.series,
    this.trend,
    this.onTap,
  });
  final IconData icon;
  final String value, label;
  final String? trend;
  final List<double> series;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final up = trend?.startsWith('↑') ?? true;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 156,
          clipBehavior: Clip.antiAlias,
          decoration: _card(context),
          child: Stack(
            children: [
              if (series.length > 1 && series.any((v) => v > 0))
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 40,
                  child: CustomPaint(painter: _Spark(series, _teal)),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 10, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: _teal.withValues(alpha: .14),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        icon,
                        size: 20,
                        color: icon == Icons.star_rounded
                            ? const Color(0xFFF5A623)
                            : _teal.forInk(context),
                      ),
                    ),
                    const SizedBox(height: 10),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        value,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.4,
                          color: _navy.forInk(context),
                        ),
                      ),
                    ),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: _muted.forInk(context),
                      ),
                    ),
                    if (trend != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        trend!,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: up ? _up : _down,
                        ),
                      ),
                    ],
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

class _Spark extends CustomPainter {
  _Spark(this.values, this.color);
  final List<double> values;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final max = values.reduce((a, b) => a > b ? a : b);
    if (max <= 0) return;
    final pts = [
      for (var i = 0; i < values.length; i++)
        Offset(
          size.width * i / (values.length - 1),
          size.height - 6 - (size.height - 12) * values[i] / max,
        ),
    ];
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final mid = (pts[i - 1].dx + pts[i].dx) / 2;
      path.cubicTo(mid, pts[i - 1].dy, mid, pts[i].dy, pts[i].dx, pts[i].dy);
    }
    final fill = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .22), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_Spark old) => old.values != values;
}

/// Teal balance card with a white Withdraw pill.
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
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(20, 20, 16, 20),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(24),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [_tealDeep, Color(0xFF0E8A7E)],
      ),
    ),
    child: Row(
      children: [
        const Icon(
          Icons.account_balance_wallet_rounded,
          size: 40,
          color: Color(0xFFCFF3EC),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Tooltip(
            message: visible ? 'Hide balances' : 'Show balances',
            child: GestureDetector(
              onTap: onToggle,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Available Balance',
                    style: TextStyle(
                      fontSize: 15,
                      color: Colors.white.withValues(alpha: .9),
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      visible ? homeNaira(availableMinor) : '₦ ••••',
                      style: const TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      Icon(
                        Icons.local_shipping_rounded,
                        size: 15,
                        color: Colors.white.withValues(alpha: .85),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          visible
                              ? '${homeNaira(pendingMinor)} on the way'
                              : 'More on the way',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            color: Colors.white.withValues(alpha: .85),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        FilledButton(
          onPressed: onWithdraw,
          style: FilledButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: _navy,
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            shape: const StadiumBorder(),
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Withdraw'),
              SizedBox(width: 6),
              Icon(Icons.arrow_forward_rounded, size: 18),
            ],
          ),
        ),
      ],
    ),
  );
}

/// One live order: food photo, who, what, how much, how long ago, Accept.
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

  @override
  Widget build(BuildContext context) {
    final lines = (order['lines'] as List? ?? const [])
        .map(jsonObject)
        .toList();
    final names = lines.map((l) => l['item_name']?.toString() ?? '').toList();
    final first = names.isEmpty ? null : names.first.toLowerCase();
    final photo = first == null
        ? null
        : catalogue
              .where((e) => e.mediaRef != null && e.name.toLowerCase() == first)
              .firstOrNull;
    final id = order['vendor_order_id']?.toString() ?? '';
    final number = id.length > 4
        ? id.substring(id.length - 4).toUpperCase()
        : id;
    final incoming = const {
      'PAID',
      'SENT_TO_VENDOR',
      'CREATED',
    }.contains(order['status']);
    return GestureDetector(
      onTap: onOpen,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: _card(context),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                width: 92,
                height: 92,
                child: photo != null
                    ? MediaPreview(
                        runtime: runtime,
                        targetType: photo.mediaTarget,
                        targetRef: photo.id,
                        ref: photo.mediaRef!,
                      )
                    : Container(
                        color: _teal.withValues(alpha: .10),
                        child: Icon(
                          Icons.restaurant_rounded,
                          color: _teal.forInk(context),
                          size: 34,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Order #$number',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: _navy.forInk(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    names.isEmpty ? 'Tap to see items' : names.join(', '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      color: _muted.forInk(context),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    homeNaira(order['vendor_payable_minor']),
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: _navy.forInk(context),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: _line.forSurface(context),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 14,
                        color: _navy.forInk(context),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        timeAgo(_at(order)),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: _navy.forInk(context),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: onOpen,
                  style: FilledButton.styleFrom(
                    backgroundColor: _teal,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(96, 42),
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  child: Text(incoming ? 'Accept' : 'Open'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One finished or past order in a single line.
class V2RecentOrder extends StatelessWidget {
  const V2RecentOrder({super.key, required this.order, required this.onOpen});
  final JsonObject order;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final lines = (order['lines'] as List? ?? const []).map(jsonObject);
    final names = lines.map((l) => l['item_name']?.toString() ?? '').join(', ');
    final status = order['status']?.toString() ?? '';
    final done = const {'DELIVERED', 'COMPLETED'}.contains(status);
    final gone = _gone.contains(status);
    final tone = done
        ? _up
        : gone
        ? _down
        : const Color(0xFFD97706);
    final label = done
        ? 'Delivered'
        : gone
        ? 'Cancelled'
        : 'In progress';
    final id = order['vendor_order_id']?.toString() ?? '';
    final number = id.length > 4
        ? id.substring(id.length - 4).toUpperCase()
        : id;
    return GestureDetector(
      onTap: onOpen,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: _card(context),
        child: Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: _line.forSurface(context),
              child: Icon(
                Icons.receipt_long_rounded,
                color: _navy.forInk(context),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Order #$number',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: _navy.forInk(context),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${names.isEmpty ? 'Order' : names}  ·  ${homeNaira(order['vendor_payable_minor'])}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: _muted.forInk(context),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: tone.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: tone,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  timeAgo(_at(order)),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: _muted.forInk(context),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
