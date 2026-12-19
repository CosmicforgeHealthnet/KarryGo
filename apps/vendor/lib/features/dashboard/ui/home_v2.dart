import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../media/ui/vendor_media_screen.dart';
import '../../orders/ui/order_detail_screen.dart' show shortOrderId;
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/branch_settings_screen.dart';
import '../state/catalogue_entries.dart';
import 'dashboard_format.dart' show dashboardLabel;
import 'home_sections.dart' show homeNaira;

/// The home screen's colours, read from the app theme so light and dark
/// mode both come out right. Type scale: 12 caption, 13 secondary,
/// 15 body, 17 section, 28 key figure.
class _Look {
  _Look(BuildContext context)
    : dark = Theme.of(context).brightness == Brightness.dark,
      scheme = Theme.of(context).colorScheme;
  final bool dark;
  final ColorScheme scheme;
  Color get ink => dark ? scheme.onSurface : const Color(0xFF111418);
  Color get muted => dark ? scheme.onSurfaceVariant : const Color(0xFF5F6B66);
  Color get card => dark ? scheme.surface : Colors.white;
  Color get line => dark ? scheme.outlineVariant : const Color(0xFFE5EBE7);
  Color get green => dark ? const Color(0xFF4CC38A) : const Color(0xFF0B6B3A);
  Color get tealInk => green;
  Color get tint => dark ? const Color(0xFF15281F) : const Color(0xFFEBF4EF);
  Color get up => dark ? const Color(0xFF4CC38A) : const Color(0xFF0B6B3A);
  Color get amber => dark ? const Color(0xFFF5B85C) : const Color(0xFFB45309);
  Color get red => dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);

  BoxDecoration box({Color? border}) => BoxDecoration(
    color: card,
    borderRadius: BorderRadius.circular(22),
    border: border == null ? null : Border.all(color: border, width: 1.4),
    boxShadow: dark
        ? null
        : const [
            BoxShadow(
              color: Color(0x12000000),
              blurRadius: 18,
              offset: Offset(0, 4),
            ),
          ],
  );

  TextStyle text(
    double size, {
    FontWeight weight = FontWeight.w400,
    Color? color,
  }) => TextStyle(
    fontSize: size,
    fontWeight: weight,
    color: color ?? ink,
    height: 1.3,
  );
}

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

/// "Good morning" by the phone's clock.
String greeting([DateTime? now]) {
  final h = (now ?? DateTime.now()).hour;
  return h < 12
      ? 'Good morning'
      : h < 17
      ? 'Good afternoon'
      : 'Good evening';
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

String _number(JsonObject order) =>
    '#${shortOrderId(order['vendor_order_id']?.toString() ?? '')}';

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

/// Section title with an optional "View all".
class V2Title extends StatelessWidget {
  const V2Title(this.title, {super.key, this.onViewAll, this.action});
  final String title;
  final VoidCallback? onViewAll;
  final String? action;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Padding(
      padding: const EdgeInsets.only(top: 26, bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: l
                  .text(18, weight: FontWeight.w700)
                  .copyWith(letterSpacing: -.2),
            ),
          ),
          if (onViewAll != null)
            InkWell(
              onTap: onViewAll,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      action ?? 'View all',
                      style: l.text(
                        13,
                        weight: FontWeight.w600,
                        color: l.tealInk,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: l.tealInk,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The business's initials in a soft teal circle, for the header.
class V2BusinessAvatar extends StatelessWidget {
  const V2BusinessAvatar(this.name, {super.key});
  final String name;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final words = name
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty && RegExp(r'[A-Za-z0-9]').hasMatch(w[0]))
        .toList();
    final initials = words.take(2).map((w) => w[0].toUpperCase()).join();
    return Container(
      width: 46,
      height: 46,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: l.tint, shape: BoxShape.circle),
      child: Text(
        initials.isEmpty ? 'K' : initials,
        style: l.text(16, weight: FontWeight.w700, color: l.tealInk),
      ),
    );
  }
}

/// A small header pill: "● Open ⌄" or "● Closed ⌄". Tapping it opens a
/// sheet to change it; closing asks first. Never claims "Open" when the
/// status could not be read.
class V2OpenCard extends StatefulWidget {
  const V2OpenCard({
    super.key,
    required this.runtime,
    required this.branch,
    this.onDark = false,
  });
  final VendorRuntime runtime;
  final JsonObject branch;

  /// Drawn on the green Today card: white text on a glass pill.
  final bool onDark;
  @override
  State<V2OpenCard> createState() => _V2OpenCardState();
}

class _V2OpenCardState extends State<V2OpenCard> {
  late final c = SettingsController(
    widget.runtime.backend,
    SettingsKind.branches,
  );
  static const _path = '$branchSettingsBase/operations-settings';

  /// The last status read per branch, so the pill shows it at once when the
  /// screen comes back. Only successful reads are kept.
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
      if (mounted && _record == null) setState(() => _failed = true);
    }
  }

  bool get _open =>
      _record != null &&
      (_record!.isEmpty || _record!['accepting_new_orders'] == true);

  bool get _canChange => c.allowed('PUT', _path);

  Future<void> _set(bool next) async {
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
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(
                foregroundColor: _Look(context).amber,
              ),
              child: const Text('Close orders'),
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

  Future<void> _sheet() async {
    if (_record == null) {
      setState(() => _failed = false);
      return _load();
    }
    final open = _open;
    final next = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) {
        final l = _Look(context);
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                open ? 'You\'re taking orders' : 'You\'re closed',
                style: l.text(22, weight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                open
                    ? 'Customers can order from this branch now. Close when you\'re too busy or out of stock.'
                    : 'Customers can\'t order from this branch. Open when you\'re ready for new orders.',
                style: l.text(15, color: l.muted).copyWith(height: 1.5),
              ),
              const SizedBox(height: 20),
              if (_canChange)
                SizedBox(
                  width: double.infinity,
                  child: open
                      ? OutlinedButton(
                          onPressed: () => Navigator.pop(context, false),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                            foregroundColor: l.amber,
                          ),
                          child: const Text('Close orders'),
                        )
                      : FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('Open for orders'),
                        ),
                )
              else
                Text(
                  'Only a manager can change this.',
                  style: l.text(13, color: l.muted),
                ),
            ],
          ),
        );
      },
    );
    if (next != null && mounted) await _set(next);
  }

  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final known = _record != null;
    final open = _open;
    final onDark = widget.onDark;
    final tone = !known
        ? (onDark ? Colors.white70 : l.muted)
        : open
        ? (onDark ? const Color(0xFF9BF0C4) : l.up)
        : (onDark ? const Color(0xFFFFD08A) : l.amber);
    final ink = onDark ? Colors.white : tone;
    final label = !known
        ? (_failed ? 'Status unavailable' : 'Checking…')
        : open
        ? 'Open'
        : 'Closed';
    return Semantics(
      button: true,
      label: 'Order status: $label',
      child: Material(
        color: onDark
            ? Colors.white.withValues(alpha: .16)
            : tone.withValues(alpha: l.dark ? .16 : .10),
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _saving ? null : _sheet,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 5, 6, 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_saving)
                  SizedBox.square(
                    dimension: 8,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: tone,
                    ),
                  )
                else
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: tone,
                      shape: BoxShape.circle,
                    ),
                  ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: l.text(13, weight: FontWeight.w600, color: ink),
                  ),
                ),
                Icon(
                  _failed && !known
                      ? Icons.refresh_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: ink,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One thing that needs the vendor, shown as a row in the attention card.
class V2Attention {
  const V2Attention({
    required this.icon,
    required this.title,
    this.subtitle,
    this.warning = false,
    this.onTap,
  });
  final IconData icon;
  final String title;
  final String? subtitle;
  final bool warning;
  final VoidCallback? onTap;
}

/// Every small task in one card, each a row.
class V2AttentionCard extends StatelessWidget {
  const V2AttentionCard(this.items, {super.key});
  final List<V2Attention> items;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Container(
      decoration: l.box(),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 58, color: l.line),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: items[i].onTap,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: items[i].warning
                              ? l.amber.withValues(alpha: l.dark ? .16 : .10)
                              : l.tint,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          items[i].icon,
                          size: 18,
                          color: items[i].warning ? l.amber : l.tealInk,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              items[i].title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: l.text(14, weight: FontWeight.w600),
                            ),
                            if (items[i].subtitle != null)
                              Text(
                                items[i].subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: l.text(12.5, color: l.muted),
                              ),
                          ],
                        ),
                      ),
                      if (items[i].onTap != null)
                        Icon(Icons.chevron_right_rounded, color: l.muted),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Today's money in one premium card: sales, orders and rating, the open
/// status in the corner, and the balance with Withdraw at the bottom.
class V2Stats extends StatefulWidget {
  const V2Stats({
    super.key,
    required this.runtime,
    required this.orders,
    required this.branchId,
    this.status,
    this.onRating,
    this.availableMinor,
    this.pendingMinor,
    this.balanceVisible = true,
    this.onToggleBalance,
    this.onWithdraw,
  });
  final VendorRuntime runtime;
  final List<JsonObject> orders;
  final String? branchId;
  final Widget? status;
  final VoidCallback? onRating, onToggleBalance, onWithdraw;
  final Object? availableMinor, pendingMinor;
  final bool balanceVisible;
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
      // The rating is a nice-to-have: the card keeps "New".
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final now = DateTime.now();
    final today = widget.orders.where((o) {
      final at = _at(o);
      return at != null && _sameDay(at, now) && !_gone.contains(o['status']);
    }).toList();
    final sales = today.fold<int>(
      0,
      (s, o) => s + ((o['vendor_payable_minor'] as num?)?.toInt() ?? 0),
    );
    const white = Colors.white;
    final soft = white.withValues(alpha: .78);
    final visible = widget.balanceVisible;
    final pending = widget.pendingMinor is int && widget.pendingMinor != 0;
    Widget stat(String value, String label, {VoidCallback? onTap}) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: white,
                height: 1.2,
              ),
            ),
            Text(label, style: TextStyle(fontSize: 12.5, color: soft)),
          ],
        ),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: l.dark
              ? const [Color(0xFF1C4A33), Color(0xFF133626)]
              : const [Color(0xFF0B6B3A), Color(0xFF075530)],
        ),
        boxShadow: l.dark
            ? null
            : const [
                BoxShadow(
                  color: Color(0x290B6B3A),
                  blurRadius: 24,
                  offset: Offset(0, 8),
                ),
              ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Sales today',
                    style: TextStyle(fontSize: 13.5, color: soft),
                  ),
                ),
                if (widget.status != null) Flexible(child: widget.status!),
              ],
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                homeNaira(sales),
                style: const TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.8,
                  color: white,
                  height: 1.15,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: stat(
                    '${today.length}',
                    today.length == 1 ? 'Order today' : 'Orders today',
                  ),
                ),
                Expanded(
                  child: stat(
                    _rating == null
                        ? 'New'
                        : '★ ${_rating!.toStringAsFixed(1)}',
                    _reviews == 0
                        ? 'No reviews yet'
                        : '$_reviews review${_reviews == 1 ? '' : 's'}',
                    onTap: widget.onRating,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
              decoration: BoxDecoration(
                color: white.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: widget.onToggleBalance,
                      borderRadius: BorderRadius.circular(8),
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
                                  style: TextStyle(fontSize: 12.5, color: soft),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Tooltip(
                                message: visible
                                    ? 'Hide balances'
                                    : 'Show balances',
                                child: Icon(
                                  visible
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  size: 15,
                                  color: soft,
                                ),
                              ),
                            ],
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              visible
                                  ? homeNaira(widget.availableMinor)
                                  : '₦ ••••••',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: white,
                              ),
                            ),
                          ),
                          if (pending)
                            Text(
                              visible
                                  ? '+ ${homeNaira(widget.pendingMinor)} after deliveries'
                                  : 'More after deliveries',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: soft),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: widget.onWithdraw,
                    style: FilledButton.styleFrom(
                      backgroundColor: white,
                      foregroundColor: const Color(0xFF0B6B3A),
                      minimumSize: const Size(0, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      shape: const StadiumBorder(),
                      textStyle: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: const Text('Withdraw'),
                  ),
                ],
              ),
            ),
          ],
        ),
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
    final l = _Look(context);
    final pending = pendingMinor is int && pendingMinor != 0;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 10, 14, 14),
      decoration: l.box(),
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
                        style: l.text(13, color: l.muted),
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
                        color: l.muted,
                      ),
                    ),
                  ],
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    visible ? homeNaira(availableMinor) : '₦ ••••••',
                    style: l.text(22, weight: FontWeight.w700),
                  ),
                ),
                if (pending) ...[
                  const SizedBox(height: 2),
                  Text(
                    visible
                        ? '${homeNaira(pendingMinor)} pending until deliveries finish'
                        : 'More pending until deliveries finish',
                    style: l.text(12, color: l.muted),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: onWithdraw,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              textStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: const Text('Withdraw'),
          ),
        ],
      ),
    );
  }
}

/// Order number, delivery or pickup, and something on the right.
class _OrderHead extends StatelessWidget {
  const _OrderHead(this.order, {this.trailing, this.showMode = true});
  final JsonObject order;
  final Widget? trailing;
  final bool showMode;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final mode = showMode ? order['fulfilment_mode']?.toString() ?? '' : '';
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  _number(order),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: l.text(15, weight: FontWeight.w700),
                ),
              ),
              if (mode.isNotEmpty) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: l.scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      dashboardLabel(mode),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: l.text(
                        12,
                        weight: FontWeight.w600,
                        color: l.muted,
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
              builder: (context) =>
                  Text(timeAgo(_at(order)), style: l.text(12, color: l.muted)),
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
    final l = _Look(context);
    final items = _items(order);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(22),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
            decoration: l.box(border: l.green.withValues(alpha: .55)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _OrderHead(order),
                const SizedBox(height: 6),
                Text(
                  items.isEmpty ? 'Tap to see items' : items,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: l.text(13, color: l.muted),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        homeNaira(order['vendor_payable_minor']),
                        style: l.text(17, weight: FontWeight.w700),
                      ),
                    ),
                    TextButton(
                      onPressed: onDecline,
                      style: TextButton.styleFrom(
                        foregroundColor: l.red,
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: const Text('Decline'),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: onAccept,
                      style: FilledButton.styleFrom(
                        backgroundColor: l.green,
                        foregroundColor: l.dark
                            ? const Color(0xFF073A22)
                            : Colors.white,
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        textStyle: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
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

  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final items = _items(order);
    final (label, tone) = switch (order['status']) {
      'READY' || 'READY_FOR_PICKUP' => ('Ready', l.up),
      'PICKED_UP' || 'HANDED_OVER' || 'DELIVERING' => ('With rider', l.tealInk),
      'SUBSTITUTION_REQUIRED' ||
      'AWAITING_CUSTOMER' => ('Waiting on customer', l.amber),
      'PICKING' => ('Picking', l.amber),
      'PACKING' => ('Packing', l.amber),
      'ACCEPTED' => ('Accepted', l.amber),
      _ => ('Preparing', l.amber),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(22),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: l.box(),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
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
                        style: l.text(13, color: l.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, color: l.muted),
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
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(
      color: tone.withValues(alpha: _Look(context).dark ? .18 : .12),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      label,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: tone),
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
    final l = _Look(context);
    final status = order['status']?.toString() ?? '';
    final done = const {'DELIVERED', 'COMPLETED'}.contains(status);
    final gone = _gone.contains(status);
    final (label, tone) = done
        ? ('Delivered', l.up)
        : gone
        ? ('Cancelled', l.red)
        : ('In progress', l.amber);
    final items = _items(order);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(22),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: l.box(),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox.square(
                    dimension: 48,
                    child: _photo(context, runtime, order, catalogue, 20),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _number(order),
                        style: l.text(14, weight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${items.isEmpty ? 'Order' : items}  ·  ${homeNaira(order['vendor_payable_minor'])}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: l.text(13, color: l.muted),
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
                      style: l.text(12, color: l.muted),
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
  final l = _Look(context);
  final lines = (order['lines'] as List? ?? const []).map(jsonObject).toList();
  final shop = order['domain'] == 'SHOP';
  // Each line carries its item's current photo; use the first one.
  for (final line in lines) {
    final refs = (line['media_refs'] as List? ?? const []).map((e) => '$e');
    final ref = refs.where((r) => r.isNotEmpty).firstOrNull;
    final item = line['item_ref']?.toString() ?? '';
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
  for (final line in lines) {
    final ref = line['item_ref']?.toString();
    final name = line['item_name']?.toString().trim().toLowerCase();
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
      color: l.tint,
      child: Icon(
        shop ? Icons.shopping_bag_outlined : Icons.restaurant_rounded,
        color: l.tealInk,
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

/// Nothing waiting: a calm, one-line all-clear.
class V2NoLiveOrders extends StatelessWidget {
  const V2NoLiveOrders({super.key});
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: l.box(),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: l.tint,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.check_circle_outline_rounded,
              size: 20,
              color: l.tealInk,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'You\'re all caught up',
                  style: l.text(15, weight: FontWeight.w600),
                ),
                Text(
                  'New orders appear here the moment they come in.',
                  style: l.text(13, color: l.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
