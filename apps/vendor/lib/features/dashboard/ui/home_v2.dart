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

  /// The last status seen per branch, so the card shows it at once when it
  /// scrolls back into view and refreshes quietly behind it.
  static final _known = <String, JsonObject>{};
  JsonObject? _record;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _record = _known[widget.branch['id']];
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
      final record = r.data == null ? <String, dynamic>{} : r.object;
      _known['${widget.branch['id']}'] = record;
      if (mounted) setState(() => _record = record);
    } catch (_) {
      if (mounted && _record == null) setState(() => _record = {});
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

  /// First load only: the card's shape in soft placeholder bars.
  Widget _placeholder(BuildContext context) {
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .55),
        borderRadius: BorderRadius.circular(h / 2),
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 22, 18, 22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          colors: [
            const Color(0xFFDDF6F1).forSurface(context),
            const Color(0xFFB8EDE3).forSurface(context),
          ],
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                bar(84, 14),
                const SizedBox(height: 12),
                bar(140, 34),
                const SizedBox(height: 12),
                bar(170, 14),
              ],
            ),
          ),
          bar(64, 36),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_record == null) return _placeholder(context);
    final open = _open;
    // Until the real status arrives, stay neutral rather than flash Closed.
    final calm = _record == null || open;
    final dot = _record == null
        ? _muted
        : open
        ? _up
        : const Color(0xFFD97706);
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 20, 18, 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: calm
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
                            ? 'Checking…'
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
                  _record == null
                      ? 'Getting your status'
                      : open
                      ? 'Accepting new orders'
                      : 'Not taking new orders',
                  style: TextStyle(
                    fontSize: 15,
                    color: _navy.withValues(alpha: .75).forInk(context),
                  ),
                ),
              ],
            ),
          ),
          if (_record == null)
            const SizedBox.square(
              dimension: 28,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            )
          else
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
  int _reviews = 0;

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
      final count = (s['count'] as num?)?.toInt() ?? 0;
      if (mounted && count > 0) {
        setState(() {
          _rating = (s['average'] as num?)?.toDouble();
          _reviews = count;
        });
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
    // A fair comparison: yesterday only up to this time of day.
    final soFar = on(days[5]).where((o) {
      final at = _at(o)!;
      return at.hour * 60 + at.minute <= now.hour * 60 + now.minute;
    }).toList();
    String? trend(double today, double yesterday) {
      if (yesterday <= 0 || today <= 0) return null;
      final p = ((today - yesterday) / yesterday * 100).round();
      return p == 0 ? null : '${p > 0 ? '↑' : '↓'} ${p.abs()}%';
    }

    List<double> line(List<double> v) =>
        v.where((x) => x > 0).length >= 2 ? v : const [];

    final salesTrend = trend(money.last, sales(soFar).toDouble());
    final up = salesTrend?.startsWith('↑') ?? true;
    return Column(
      children: [
        // Sales gets the full width: the number that matters most.
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: _card(context),
          child: Stack(
            children: [
              if (line(money).isNotEmpty)
                Positioned(
                  right: 0,
                  bottom: 0,
                  width: 150,
                  height: 64,
                  child: CustomPaint(painter: _Spark(money, _teal)),
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const _StatIcon(Icons.payments_rounded),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Sales today',
                            style: TextStyle(
                              fontSize: 14,
                              color: _muted.forInk(context),
                            ),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              homeNaira(money.last.toInt()),
                              style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.5,
                                color: _navy.forInk(context),
                              ),
                            ),
                          ),
                          Text(
                            salesTrend == null
                                ? (money.last == 0
                                      ? 'No sales yet today'
                                      : 'First sales of the day')
                                : '$salesTrend vs yesterday',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: salesTrend == null
                                  ? FontWeight.w500
                                  : FontWeight.w700,
                              color: salesTrend == null
                                  ? _muted.forInk(context)
                                  : up
                                  ? _up
                                  : _down,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Orders and rating share the next row, half each.
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _StatCard(
                icon: Icons.shopping_cart_rounded,
                value: '${counts.last.toInt()}',
                label: 'Orders today',
                trend: trend(counts.last, soFar.length.toDouble()),
                note: counts.last == 0 ? 'None yet' : null,
                series: const [],
              ),
              const SizedBox(width: 12),
              _StatCard(
                icon: Icons.star_rounded,
                value: _rating == null ? 'New' : _rating!.toStringAsFixed(1),
                label: 'Rating',
                note: _reviews == 0
                    ? 'No reviews yet'
                    : '$_reviews review${_reviews == 1 ? '' : 's'}',
                series: const [],
                onTap: widget.onRating,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One icon size for every stat: a 44px tinted circle with a 22px glyph.
class _StatIcon extends StatelessWidget {
  const _StatIcon(this.icon, {this.size = 52});
  final IconData icon;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: _teal.withValues(alpha: .14),
      shape: BoxShape.circle,
    ),
    child: Icon(
      icon,
      size: size * .5,
      color: icon == Icons.star_rounded
          ? const Color(0xFFF5A623)
          : _teal.forInk(context),
    ),
  );
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.value,
    required this.label,
    required this.series,
    this.trend,
    this.note,
    this.onTap,
  });
  final IconData icon;
  final String value, label;
  final String? trend, note;
  final List<double> series;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final up = trend?.startsWith('↑') ?? true;
    // A small tile reads best centred: icon, number, label, then context.
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
          decoration: _card(context),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _StatIcon(icon, size: 52),
              const SizedBox(height: 12),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.4,
                    color: _navy.forInk(context),
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: _muted.forInk(context)),
              ),
              if (trend != null || note != null) ...[
                const SizedBox(height: 4),
                Text(
                  trend ?? note!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: trend != null
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: trend == null
                        ? _muted.forInk(context)
                        : up
                        ? _up
                        : _down,
                  ),
                ),
              ],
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
    padding: const EdgeInsets.fromLTRB(20, 18, 16, 16),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(24),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [_tealDeep, Color(0xFF0E8A7E)],
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(
              Icons.account_balance_wallet_rounded,
              size: 36,
              color: Color(0xFFCFF3EC),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Tooltip(
                message: visible ? 'Hide balances' : 'Show balances',
                child: GestureDetector(
                  onTap: onToggle,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Available balance',
                        style: TextStyle(
                          fontSize: 14,
                          color: Colors.white.withValues(alpha: .9),
                        ),
                      ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          visible ? homeNaira(availableMinor) : '₦ ••••',
                          style: const TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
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
                minimumSize: const Size(0, 42),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: const StadiumBorder(),
                textStyle: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('Withdraw'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(
                Icons.local_shipping_rounded,
                size: 16,
                color: Colors.white.withValues(alpha: .9),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  visible
                      ? '${homeNaira(pendingMinor)} coming after delivery'
                      : 'More coming after delivery',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: Colors.white.withValues(alpha: .92),
                  ),
                ),
              ),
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
                child: _photo(context, runtime, order, catalogue, 34),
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
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox.square(
                dimension: 52,
                child: _photo(context, runtime, order, catalogue, 24),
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
  // Each line carries its item's current photo; use the first one.
  for (final l in lines) {
    final refs = (l['media_refs'] as List? ?? const []).map((e) => '$e');
    final ref = refs.where((r) => r.isNotEmpty).firstOrNull;
    final item = l['item_ref']?.toString() ?? '';
    if (ref != null && item.isNotEmpty) {
      return MediaPreview(
        runtime: runtime,
        targetType: order['domain'] == 'SHOP' ? 'SHOP_PRODUCT' : 'FOOD_ITEM',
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
        Icons.restaurant_rounded,
        color: _teal.forInk(context),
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

/// No live orders: a calm, finished empty state.
class V2NoLiveOrders extends StatelessWidget {
  const V2NoLiveOrders({super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
    decoration: _card(context),
    child: Column(
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: _teal.withValues(alpha: .10),
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.receipt_long_rounded,
            size: 30,
            color: _teal.forInk(context),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'No live orders',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: _navy.forInk(context),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'New orders will appear here the moment they come in.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, color: _muted.forInk(context)),
        ),
      ],
    ),
  );
}
