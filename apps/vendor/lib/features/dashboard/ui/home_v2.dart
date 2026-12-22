import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/network/vendor_command.dart';
import '../../media/ui/vendor_media_screen.dart';
import '../../orders/ui/order_detail_screen.dart' show shortOrderId;
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/branch_settings_screen.dart';
import 'home_sample.dart';
import '../state/catalogue_entries.dart';
import '../state/dashboard_controller.dart' show DashboardController;
import 'dashboard_format.dart'
    show dashboardLabel, orderScheduledFor, scheduleTimeLabel;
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
  Color get ink => dark ? const Color(0xFFF2F2F3) : const Color(0xFF092339);
  Color get muted => dark ? const Color(0xFFBABDC3) : const Color(0xFF586B76);
  Color get card => dark ? scheme.surface : Colors.white;
  Color get line => dark ? const Color(0xFF43464D) : const Color(0xFFE3E4E8);
  Color get green => dark ? const Color(0xFF45D7C4) : const Color(0xFF00808A);
  Color get tealInk => green;
  Color get tint => dark ? const Color(0xFF173430) : const Color(0xFFE2F2F3);
  Color get up => dark ? const Color(0xFF6DD49A) : const Color(0xFF15803D);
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
  const V2Title(
    this.title, {
    super.key,
    this.onViewAll,
    this.action,
    this.top = 28,
    this.count,
  });
  final double top;
  final String title;
  final int? count;
  final VoidCallback? onViewAll;
  final String? action;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Padding(
      padding: EdgeInsets.only(top: top, bottom: 12),
      child: Row(
        children: [
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: l
                  .text(18, weight: FontWeight.w700)
                  .copyWith(letterSpacing: -.2),
            ),
          ),
          if (count != null && count! > 0) ...[
            const SizedBox(width: 8),
            Container(
              constraints: const BoxConstraints(minWidth: 26),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: l.tint,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                '$count',
                style: l.text(13, weight: FontWeight.w700, color: l.green),
              ),
            ),
          ],
          const Spacer(),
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

/// The brand's logo in a circle; the business initials on soft teal when
/// there is no logo yet.
class V2BusinessAvatar extends StatelessWidget {
  const V2BusinessAvatar(
    this.name, {
    super.key,
    this.runtime,
    this.brandId,
    this.logoRef,
    this.loading = false,
  });
  final String name;
  final VendorRuntime? runtime;
  final String? brandId, logoRef;
  final bool loading;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final words = name
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty && RegExp(r'[A-Za-z0-9]').hasMatch(w[0]))
        .toList();
    final initials = words.take(2).map((w) => w[0].toUpperCase()).join();
    final hasLogo = runtime != null && brandId != null && logoRef != null;
    if (loading) {
      return Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(color: l.line, shape: BoxShape.circle),
      );
    }
    return Container(
      width: 46,
      height: 46,
      alignment: hasLogo ? null : Alignment.center,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: hasLogo ? l.card : l.tint,
        shape: BoxShape.circle,
        border: hasLogo ? Border.all(color: l.line) : null,
      ),
      child: hasLogo
          // The logo is a button to Account, not an image to open.
          ? IgnorePointer(
              child: SizedBox.expand(
                child: FittedBox(
                  fit: BoxFit.cover,
                  clipBehavior: Clip.hardEdge,
                  child: MediaPreview(
                    runtime: runtime!,
                    targetType: 'BRAND',
                    targetRef: brandId!,
                    ref: logoRef!,
                  ),
                ),
              ),
            )
          : Text(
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
    this.inline = false,
  });
  final VendorRuntime runtime;
  final JsonObject branch;

  /// Drawn on the green Today card: white text on a glass pill.
  final bool onDark;

  /// Drawn as words under the business name: a dot and "Open".
  final bool inline;
  @override
  State<V2OpenCard> createState() => V2OpenCardState();
}

class V2OpenCardState extends State<V2OpenCard> {
  /// Opens the open/close sheet (the Pause orders quick action).
  Future<void> openSheet() => _sheet();

  /// Whether the store is taking orders, once known.
  bool? get isOpen => _record == null ? null : _open;

  late final c = SettingsController(
    widget.runtime.backend,
    SettingsKind.branches,
  );
  static const _path = '$branchSettingsBase/operations-settings';

  /// The last status read per branch, so the pill shows it at once when the
  /// screen comes back. Only successful reads are kept.
  static final _known = <String, JsonObject>{};

  /// Whether a branch is taking orders, from the last status read; null
  /// when it has not been read yet.
  static bool? openFor(Object? branchId) {
    final r = _known['$branchId'];
    if (r == null) return null;
    return r.isEmpty || r['accepting_new_orders'] == true;
  }

  JsonObject? _record;
  bool _failed = false, _saving = false;
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    _record = _known['${widget.branch['id']}'];
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant V2OpenCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branch['id'] != widget.branch['id']) {
      setState(() {
        _record = _known['${widget.branch['id']}'];
        _failed = false;
      });
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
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
    final tone = !known
        ? l.muted
        : open
        ? l.green
        : l.amber;
    final label = !known
        ? (_failed ? 'Retry' : 'Checking')
        : open
        ? 'Open'
        : 'Closed';
    if (widget.inline && !known) {
      if (_failed) {
        _retry ??= Timer(const Duration(seconds: 6), () {
          _retry = null;
          if (mounted && _record == null) unawaited(_load());
        });
      }
      return Container(
        width: 78,
        height: 30,
        decoration: BoxDecoration(
          color: l.line.withValues(alpha: .7),
          borderRadius: BorderRadius.circular(99),
        ),
      );
    }
    if (widget.inline) {
      return Semantics(
        button: true,
        label: 'Order status: $label. Tap to change',
        child: Material(
          color: tone.withValues(alpha: l.dark ? .18 : .12),
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _saving ? null : _sheet,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(11, 6, 8, 6),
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
                  Text(
                    label,
                    style: l.text(13, weight: FontWeight.w700, color: tone),
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.expand_more_rounded, size: 17, color: tone),
                ],
              ),
            ),
          ),
        ),
      );
    }
    // A raised capsule like a status control in a banking app: a live dot
    // with a soft halo, the state in plain words, and a chevron that says
    // it can be changed.
    return Semantics(
      button: true,
      label: 'Order status: $label',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: l.card,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: l.line),
          boxShadow: l.dark
              ? null
              : const [
                  BoxShadow(
                    color: Color(0x14000000),
                    blurRadius: 10,
                    offset: Offset(0, 2),
                  ),
                ],
        ),
        child: Material(
          color: Colors.transparent,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _saving ? null : _sheet,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: 16,
                    child: _saving
                        ? CircularProgressIndicator(
                            strokeWidth: 1.6,
                            color: tone,
                          )
                        : DecoratedBox(
                            decoration: BoxDecoration(
                              color: tone.withValues(alpha: .18),
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: tone,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: l.text(13.5, weight: FontWeight.w700),
                    ),
                  ),
                  if (_failed && !known) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.refresh_rounded, size: 16, color: l.muted),
                  ],
                ],
              ),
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

/// Every small task in one card, each a comfortable row.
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
            if (i > 0) Divider(height: 1, indent: 72, color: l.line),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: items[i].onTap,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: items[i].warning
                              ? l.amber.withValues(alpha: l.dark ? .16 : .10)
                              : l.tint,
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: Icon(
                          items[i].icon,
                          size: 21,
                          color: items[i].warning ? l.amber : l.green,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              items[i].title,
                              style: l.text(15, weight: FontWeight.w600),
                            ),
                            if (items[i].subtitle != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                items[i].subtitle!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: l.text(13, color: l.muted),
                              ),
                            ],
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

/// Today at a glance: sales as the one big number, the change against the
/// same time yesterday, orders and rating, and the last seven days as a
/// line. Nothing else lives on this card.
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
  void didUpdateWidget(covariant V2Stats oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branchId != widget.branchId) {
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
      // The rating is a nice-to-have: the card says "New".
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final now = DateTime.now();
    final days = [for (var i = 6; i >= 0; i--) now.subtract(Duration(days: i))];
    List<JsonObject> on(DateTime d) => widget.orders.where((o) {
      final at = _at(o);
      return at != null && _sameDay(at, d) && !_gone.contains(o['status']);
    }).toList();
    int total(Iterable<JsonObject> l) => l.fold(
      0,
      (s, o) => s + ((o['vendor_payable_minor'] as num?)?.toInt() ?? 0),
    );
    final today = on(now);
    final yesterday = on(days[5]);
    final sales = total(today);
    final series = [for (final d in days) total(on(d)).toDouble()];
    final hasHistory = series.where((v) => v > 0).length >= 2;
    final yesterdaySoFar = total(
      yesterday.where((o) {
        final at = _at(o)!;
        return at.hour * 60 + at.minute <= now.hour * 60 + now.minute;
      }),
    );
    final change = yesterdaySoFar > 0 && sales > 0
        ? ((sales - yesterdaySoFar) / yesterdaySoFar * 100).round()
        : null;
    final everSold = widget.orders.any((o) => !_gone.contains(o['status']));
    const white = Colors.white;
    final soft = white.withValues(alpha: .80);

    // Three honest states: a day with sales, a quiet day so far, and a
    // brand-new store.
    final Widget headline;
    final String? footnote;
    if (sales > 0) {
      headline = FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          homeNaira(sales),
          style: const TextStyle(
            fontSize: 36,
            fontWeight: FontWeight.w700,
            letterSpacing: -.9,
            color: white,
            height: 1.1,
          ),
        ),
      );
      footnote = null;
    } else {
      headline = Text(
        everSold ? 'No sales yet today' : 'Your first sales will show here',
        style: const TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          letterSpacing: -.4,
          color: white,
          height: 1.2,
        ),
      );
      footnote = yesterday.isNotEmpty
          ? 'Yesterday: ${homeNaira(total(yesterday))} · ${yesterday.length} order${yesterday.length == 1 ? '' : 's'}'
          : everSold
          ? 'Orders you accept today add up here.'
          : 'Add your menu and open for orders to get started.';
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: l.dark
                ? const [Color(0xFF0F5B53), Color(0xFF0A3B36)]
                : const [Color(0xFF0B9383), Color(0xFF06645A)],
          ),
        ),
        child: CustomPaint(
          painter: _CardPattern(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Sales today',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: soft,
                        ),
                      ),
                    ),
                    if (change != null && change != 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: white.withValues(alpha: .16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${change > 0 ? '↑' : '↓'} ${change.abs()}% vs yesterday',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: white,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                headline,
                if (footnote != null) ...[
                  const SizedBox(height: 6),
                  Text(footnote, style: TextStyle(fontSize: 13.5, color: soft)),
                ],
                const SizedBox(height: 18),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 16,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _CardFact(
                            Icons.shopping_bag_outlined,
                            '${today.length} order${today.length == 1 ? '' : 's'}',
                          ),
                          InkWell(
                            onTap: widget.onRating,
                            borderRadius: BorderRadius.circular(8),
                            child: _CardFact(
                              Icons.star_rounded,
                              _rating == null
                                  ? 'No ratings yet'
                                  : '${_rating!.toStringAsFixed(1)} · $_reviews review${_reviews == 1 ? '' : 's'}',
                              star: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (hasHistory) ...[
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 104,
                        height: 34,
                        child: CustomPaint(painter: _SalesLine(series)),
                      ),
                    ],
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

class _CardFact extends StatelessWidget {
  const _CardFact(this.icon, this.text, {this.star = false});
  final IconData icon;
  final String text;
  final bool star;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        icon,
        size: 16,
        color: star
            ? const Color(0xFFFFD166)
            : Colors.white.withValues(alpha: .80),
      ),
      const SizedBox(width: 5),
      Text(
        text,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
          color: Colors.white.withValues(alpha: .88),
        ),
      ),
    ],
  );
}

/// Soft light from the top corner of the card; no drawn shapes.
class _CardPattern extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(.9, -1.1),
          radius: 1.1,
          colors: [
            Colors.white.withValues(alpha: .14),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_CardPattern old) => false;
}

/// The last seven days of sales as a soft white line; flat when there is
/// nothing to draw yet.
class _SalesLine extends CustomPainter {
  _SalesLine(this.values);
  final List<double> values;
  @override
  void paint(Canvas canvas, Size size) {
    final max = values.fold<double>(0, (a, b) => b > a ? b : a);
    final pts = [
      for (var i = 0; i < values.length; i++)
        Offset(
          size.width * i / (values.length - 1),
          max <= 0
              ? size.height - 4
              : size.height - 4 - (size.height - 8) * values[i] / max,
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
          colors: [
            Colors.white.withValues(alpha: .28),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white.withValues(alpha: .9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(pts.last, 3.5, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_SalesLine old) => old.values != values;
}

/// One quick action: an icon in a soft circle with a short label.
class V2QuickAction {
  const V2QuickAction(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

/// Four everyday jobs in one strip: each opens and does its job right here.
class V2QuickActions extends StatelessWidget {
  const V2QuickActions(this.actions, {super.key});
  final List<V2QuickAction> actions;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Container(
      decoration: l.box(),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < actions.length; i++) ...[
              Expanded(
                child: Semantics(
                  button: true,
                  label: actions[i].label,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: actions[i].onTap,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 18,
                          horizontal: 4,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 50,
                              height: 50,
                              decoration: BoxDecoration(
                                color: l.tint,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                actions[i].icon,
                                size: 22,
                                color: l.green,
                              ),
                            ),
                            const SizedBox(height: 9),
                            Text(
                              actions[i].label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: l.text(13, weight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Today's best sellers: rank, photo, how many sold and what they earned,
/// with a bar showing each one against the day's best.
class V2TopSellers extends StatelessWidget {
  const V2TopSellers({
    super.key,
    required this.runtime,
    required this.orders,
    required this.catalogue,
  });
  final VendorRuntime runtime;
  final List<JsonObject> orders;
  final List<CatalogueItem> catalogue;

  /// Item name, quantity, a line to draw its photo from, and takings.
  static List<(String, int, JsonObject, int)> rank(List<JsonObject> orders) {
    final now = DateTime.now();
    final sold = <String, (int, JsonObject, int)>{};
    for (final o in orders) {
      final at = _at(o);
      if (at == null || !_sameDay(at, now) || _gone.contains(o['status'])) {
        continue;
      }
      for (final line in (o['lines'] as List? ?? const []).map(jsonObject)) {
        final name = line['item_name']?.toString().trim() ?? '';
        if (name.isEmpty) continue;
        final q = (line['quantity'] as num?)?.toInt() ?? 1;
        final money =
            (line['quoted_total_minor'] as num?)?.toInt() ??
            ((line['unit_price_minor'] as num?)?.toInt() ?? 0) * q;
        final seen = sold[name];
        sold[name] = (
          (seen?.$1 ?? 0) + q,
          seen?.$2 ??
              <String, dynamic>{
                'domain': o['domain'],
                'lines': [line],
              },
          (seen?.$3 ?? 0) + money,
        );
      }
    }
    final out = [
      for (final e in sold.entries) (e.key, e.value.$1, e.value.$2, e.value.$3),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    return out.take(3).toList();
  }

  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final top = rank(orders);
    final best = top.isEmpty ? 1 : top.first.$2;
    final visible = runtime.balancesVisible;
    return Container(
      decoration: l.box(),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          for (var i = 0; i < top.length; i++) ...[
            if (i > 0)
              Divider(height: 1, indent: 84, endIndent: 16, color: l.line),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 58,
                    height: 58,
                    child: Stack(
                      children: [
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: SizedBox.square(
                              dimension: 52,
                              child: ColoredBox(
                                color: l.tint,
                                child: _photo(
                                  context,
                                  runtime,
                                  top[i].$3,
                                  catalogue,
                                  20,
                                ),
                              ),
                            ),
                          ),
                        ),
                        // The rank, in a small badge on the photo's corner.
                        Container(
                          width: 22,
                          height: 22,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: i == 0 ? l.green : l.card,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: i == 0 ? l.card : l.line,
                              width: 2,
                            ),
                          ),
                          child: Text(
                            '${i + 1}',
                            style: l.text(
                              11,
                              weight: FontWeight.w800,
                              color: i == 0
                                  ? (l.dark
                                        ? const Color(0xFF06201D)
                                        : Colors.white)
                                  : l.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                top[i].$1,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: l.text(15, weight: FontWeight.w700),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${top[i].$2} sold',
                              style: l.text(14, weight: FontWeight.w700),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          visible
                              ? '${homeNaira(top[i].$4)} today'
                              : '₦ •••• today',
                          style: l.text(13, color: l.muted),
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: top[i].$2 / best,
                            minHeight: 5,
                            backgroundColor: l.line.withValues(alpha: .6),
                            color: i == 0
                                ? l.green
                                : l.green.withValues(alpha: .45),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The newest reviews, so the vendor sees what customers say without
/// opening the reviews page. Shows nothing until there are reviews.
class V2LatestReviews extends StatefulWidget {
  const V2LatestReviews({
    super.key,
    required this.runtime,
    required this.branchId,
    required this.orders,
    this.onAll,
  });
  final VendorRuntime runtime;
  final String? branchId;
  final List<JsonObject> orders;
  final VoidCallback? onAll;
  @override
  State<V2LatestReviews> createState() => _V2LatestReviewsState();
}

class _V2LatestReviewsState extends State<V2LatestReviews> {
  List<JsonObject> _items = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant V2LatestReviews oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branchId != widget.branchId) {
      setState(() => _items = const []);
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    if (HomeSample.on) {
      // After the first frame: setState is not allowed inside initState.
      await Future<void>.value();
      if (!mounted) return;
      setState(() => _items = HomeSample.reviews(widget.branchId));
      return;
    }
    final b = widget.branchId;
    if (b == null) return;
    try {
      final data = (await widget.runtime.backend.ordersApi.request(
        'GET',
        '/api/v1/vendor/commerce/orders/reviews',
        query: {'branch_id': b, 'limit': '20'},
      )).object;
      // Only reviews that say something: a row of stars alone tells the
      // vendor nothing the rating above does not.
      final items = (data['items'] as List? ?? const [])
          .map(jsonObject)
          .where((r) => (r['comment']?.toString() ?? '').trim().isNotEmpty);
      if (mounted && widget.branchId == b) {
        setState(() => _items = items.take(2).toList());
      }
    } catch (_) {
      // Reviews are extra: the section stays hidden.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    final l = _Look(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        V2Title('Latest reviews', onViewAll: widget.onAll),
        for (final r in _items)
          _ReviewCard(review: r, orders: widget.orders, look: l),
      ],
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({
    required this.review,
    required this.orders,
    required this.look,
  });
  final JsonObject review;
  final List<JsonObject> orders;
  final _Look look;
  @override
  Widget build(BuildContext context) {
    final l = look;
    final name = (review['reviewer_name']?.toString() ?? '').trim();
    final photo = review['reviewer_photo_url']?.toString() ?? '';
    final rating = (review['rating'] as num?)?.toInt() ?? 0;
    final order = orders
        .where((o) => o['vendor_order_id'] == review['vendor_order_id'])
        .firstOrNull;
    final items = order == null ? '' : _items(order);
    final initials = name.isEmpty ? '?' : name[0].toUpperCase();
    final fallback = Container(
      color: l.tint,
      alignment: Alignment.center,
      child: Text(
        initials,
        style: l.text(16, weight: FontWeight.w700, color: l.green),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: l.box(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ClipOval(
                  child: SizedBox.square(
                    dimension: 42,
                    child: photo.startsWith('https://')
                        ? Image.network(
                            photo,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => fallback,
                          )
                        : fallback,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name.isEmpty ? 'A customer' : name,
                        style: l.text(15, weight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          for (var s = 1; s <= 5; s++)
                            Icon(
                              Icons.star_rounded,
                              size: 15,
                              color: s <= rating
                                  ? const Color(0xFFF5A623)
                                  : l.line,
                            ),
                          const SizedBox(width: 6),
                          Text(
                            timeAgo(
                              DateTime.tryParse(
                                review['created_at']?.toString() ?? '',
                              )?.toLocal(),
                            ),
                            style: l.text(12.5, color: l.muted),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              review['comment'].toString().trim(),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: l.text(14.5).copyWith(height: 1.5),
            ),
            if (items.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(Icons.receipt_long_outlined, size: 15, color: l.muted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      items,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: l.text(13, color: l.muted),
                    ),
                  ),
                ],
              ),
            ],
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

/// An accepted order being worked: photo, number and stage, what is in it,
/// and what it is worth.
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
      'PICKED_UP' || 'HANDED_OVER' || 'DELIVERING' => ('With rider', l.green),
      'SUBSTITUTION_REQUIRED' ||
      'AWAITING_CUSTOMER' => ('Waiting on customer', l.amber),
      'PICKING' => ('Picking', l.amber),
      'PACKING' => ('Packing', l.amber),
      'ACCEPTED' => ('Accepted', l.amber),
      _ => ('Preparing', l.amber),
    };
    return _OrderCard(
      runtime: runtime,
      order: order,
      catalogue: catalogue,
      onOpen: onOpen,
      pill: _Pill(label, tone),
      detail: items.isEmpty ? 'Tap to see items' : items,
      footnote: _Ticker(
        builder: (context) =>
            Text(timeAgo(_at(order)), style: l.text(12.5, color: l.muted)),
      ),
    );
  }
}

/// The shared order card: a 60px photo, then number and status, the items,
/// and the amount with when it happened.
class _OrderCard extends StatelessWidget {
  const _OrderCard({
    required this.runtime,
    required this.order,
    required this.catalogue,
    required this.onOpen,
    required this.pill,
    required this.detail,
    required this.footnote,
  });
  final VendorRuntime runtime;
  final JsonObject order;
  final List<CatalogueItem> catalogue;
  final VoidCallback onOpen;
  final Widget pill, footnote;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    // Three aligned rows (number and status, items, amount and time) beside
    // a photo as tall as they are.
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(22),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: l.box(),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 76),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: SizedBox(
                        width: 76,
                        child: _photo(context, runtime, order, catalogue, 26),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _OrderHead(order, showMode: false, trailing: pill),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: l.text(13.5, color: l.muted),
                          ),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                homeNaira(order['vendor_payable_minor']),
                                style: l.text(16, weight: FontWeight.w700),
                              ),
                            ),
                            footnote,
                          ],
                        ),
                      ],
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
}

/// An order that never finished: same card, amber, with how long it has
/// been waiting, so it reads as "check this", not as live work.
class V2StuckOrder extends StatelessWidget {
  const V2StuckOrder({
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
    final at = _at(order);
    final days = at == null ? 0 : DateTime.now().difference(at).inDays;
    final items = _items(order);
    return _OrderCard(
      runtime: runtime,
      order: order,
      catalogue: catalogue,
      onOpen: onOpen,
      pill: _Pill(days >= 1 ? 'Overdue · ${days}d' : 'Overdue', l.amber),
      detail: items.isEmpty ? 'Tap to see items' : items,
      footnote: Text(
        'Check order',
        style: l.text(12.5, weight: FontWeight.w600, color: l.amber),
      ),
    );
  }
}

/// Nothing to work on right now: one calm card that says the store is
/// ready, instead of an empty page.
class V2QuietDay extends StatelessWidget {
  const V2QuietDay({super.key, required this.open});
  final bool open;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      decoration: l.box(),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: l.tint, shape: BoxShape.circle),
            child: Icon(Icons.storefront_rounded, size: 30, color: l.green),
          ),
          const SizedBox(height: 14),
          Text(
            'No orders right now',
            style: l.text(17, weight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            open
                ? 'You\'re open. New orders appear here the moment they come in.'
                : 'You\'re closed. Open your store to start getting orders.',
            textAlign: TextAlign.center,
            style: l.text(14, color: l.muted).copyWith(height: 1.45),
          ),
        ],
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
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: tone.withValues(alpha: _Look(context).dark ? .18 : .12),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      label,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: tone),
    ),
  );
}

/// A finished order, in the same card as live ones.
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
    return _OrderCard(
      runtime: runtime,
      order: order,
      catalogue: catalogue,
      onOpen: onOpen,
      pill: _Pill(label, tone),
      detail: items.isEmpty ? 'Order' : items,
      footnote: Text(timeAgo(_at(order)), style: l.text(12.5, color: l.muted)),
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
  for (final line in lines) {
    final asset = line['sample_photo']?.toString();
    if (asset != null && match == null) {
      return SizedBox.expand(child: Image.asset(asset, fit: BoxFit.cover));
    }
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

/// Quick action: switch menu items off and on in one tap. Each switch tells
/// the server straight away and shows the result.
Future<void> showSoldOutSheet(
  BuildContext context, {
  required VendorRuntime runtime,
  required List<CatalogueItem> items,
  required Future<void> Function() onChanged,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) =>
      _SoldOutSheet(runtime: runtime, items: items, onChanged: onChanged),
);

class _SoldOutSheet extends StatefulWidget {
  const _SoldOutSheet({
    required this.runtime,
    required this.items,
    required this.onChanged,
  });
  final VendorRuntime runtime;
  final List<CatalogueItem> items;
  final Future<void> Function() onChanged;
  @override
  State<_SoldOutSheet> createState() => _SoldOutSheetState();
}

class _SoldOutSheetState extends State<_SoldOutSheet> {
  late final Map<String, bool> _available = {
    for (final i in widget.items) i.id: i.tone != EntryTone.out,
  };
  final Set<String> _busy = {};
  bool _changed = false;

  @override
  void dispose() {
    if (_changed) unawaited(widget.onChanged());
    super.dispose();
  }

  Future<void> _set(CatalogueItem item, bool available) async {
    if (_busy.contains(item.id)) return;
    setState(() {
      _busy.add(item.id);
      _available[item.id] = available;
    });
    try {
      final api = widget.runtime.backend.foodCatalogueApi;
      final now = (await api.request(
        'GET',
        '/api/v1/vendor/food/items/{itemId}/availability',
        pathParameters: {'itemId': item.id},
      )).object;
      await api.request(
        'PUT',
        '/api/v1/vendor/food/items/{itemId}/availability',
        pathParameters: {'itemId': item.id},
        command: VendorCommand.create(),
        body: VendorPayload({
          'status': available ? 'AVAILABLE' : 'SOLD_OUT',
          'expected_version': (now['version'] as num?)?.toInt() ?? 0,
        }),
      );
      _changed = true;
    } catch (_) {
      if (!mounted) return;
      setState(() => _available[item.id] = !available);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${item.name} was not changed. Try again.')),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(item.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final items = [...widget.items]..sort((a, b) => a.name.compareTo(b.name));
    return _QuickSheet(
      title: 'Sold out',
      subtitle:
          'Switch an item off when it runs out. Customers can\'t order it until you switch it back on.',
      empty: 'Add menu items first.',
      children: [
        for (final item in items)
          _QuickRow(
            item: item,
            runtime: widget.runtime,
            subtitle: _available[item.id]! ? 'Available' : 'Sold out',
            subtitleColor: _available[item.id]! ? l.up : l.amber,
            trailing: _busy.contains(item.id)
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : Switch(
                    value: _available[item.id]!,
                    activeThumbColor: Colors.white,
                    activeTrackColor: l.green,
                    onChanged: (v) => _set(item, v),
                  ),
          ),
      ],
    );
  }
}

/// Quick action: count stock up or down for each product.
Future<void> showStockSheet(
  BuildContext context, {
  required VendorRuntime runtime,
  required List<CatalogueItem> items,
  required Map<String, ({int available, int onHand, String? basisId})> stock,
  required Future<String?> Function(String productId, int delta) change,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) => StatefulBuilder(
    builder: (context, setState) {
      final l = _Look(context);
      final counted = items.where((i) => stock[i.id]?.basisId != null).toList()
        ..sort(
          (a, b) => (stock[a.id]?.available ?? 0).compareTo(
            stock[b.id]?.available ?? 0,
          ),
        );
      Widget step(IconData icon, VoidCallback? onTap) => IconButton(
        onPressed: onTap,
        style: IconButton.styleFrom(
          backgroundColor: l.tint,
          fixedSize: const Size(36, 36),
        ),
        icon: Icon(icon, size: 18, color: l.green),
      );
      return _QuickSheet(
        title: 'Update stock',
        subtitle: 'Products with five or fewer left come first.',
        empty: 'No products with counted stock yet.',
        children: [
          for (final item in counted)
            _QuickRow(
              item: item,
              runtime: runtime,
              subtitle: '${stock[item.id]!.available} left',
              subtitleColor: stock[item.id]!.available <= 5 ? l.amber : l.muted,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  step(
                    Icons.remove_rounded,
                    stock[item.id]!.available <= 0
                        ? null
                        : () async {
                            final error = await change(item.id, -1);
                            if (context.mounted) setState(() {});
                            if (error != null && context.mounted) {
                              ScaffoldMessenger.of(
                                context,
                              ).showSnackBar(SnackBar(content: Text(error)));
                            }
                          },
                  ),
                  const SizedBox(width: 8),
                  step(Icons.add_rounded, () async {
                    final error = await change(item.id, 1);
                    if (context.mounted) setState(() {});
                    if (error != null && context.mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(SnackBar(content: Text(error)));
                    }
                  }),
                ],
              ),
            ),
        ],
      );
    },
  ),
);

/// A quick action sheet: a title, one line of help, and its rows.
class _QuickSheet extends StatelessWidget {
  const _QuickSheet({
    required this.title,
    required this.subtitle,
    required this.empty,
    required this.children,
  });
  final String title, subtitle, empty;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: l.text(22, weight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(subtitle, style: l.text(14, color: l.muted)),
              ],
            ),
          ),
          Flexible(
            child: children.isEmpty
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
                    child: Text(empty, style: l.text(15, color: l.muted)),
                  )
                : ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    children: children,
                  ),
          ),
        ],
      ),
    );
  }
}

class _QuickRow extends StatelessWidget {
  const _QuickRow({
    required this.item,
    required this.runtime,
    required this.subtitle,
    required this.subtitleColor,
    required this.trailing,
  });
  final CatalogueItem item;
  final VendorRuntime runtime;
  final String subtitle;
  final Color subtitleColor;
  final Widget trailing;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox.square(
              dimension: 48,
              child: item.mediaRef == null
                  ? Container(
                      color: l.tint,
                      child: Icon(
                        item.food
                            ? Icons.restaurant_rounded
                            : Icons.shopping_bag_outlined,
                        size: 20,
                        color: l.green,
                      ),
                    )
                  : MediaPreview(
                      runtime: runtime,
                      targetType: item.mediaTarget,
                      targetRef: item.id,
                      ref: item.mediaRef!,
                    ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: l.text(15, weight: FontWeight.w600),
                ),
                Text(
                  subtitle,
                  style: l.text(
                    13,
                    weight: FontWeight.w600,
                    color: subtitleColor,
                  ),
                ),
              ],
            ),
          ),
          trailing,
        ],
      ),
    );
  }
}

/// Frosted glass behind the tab bar: the page shows through, softly.
class VendorGlass extends StatelessWidget {
  const VendorGlass({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tint = dark ? const Color(0xFF1A1C1F) : Colors.white;
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(
          sigmaX: 9,
          sigmaY: 9,
          tileMode: TileMode.mirror,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tint.withValues(alpha: dark ? .87 : .9),
            border: Border(
              top: BorderSide(
                color: dark ? const Color(0x1FFFFFFF) : const Color(0x120C342A),
              ),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

// ===================== Home, open layout =====================

/// Today's sales on the open page: the figure, the change against yesterday
/// at this time, the day as a chart, then orders, average order and rating.
/// The chart keeps its place in every state, so nothing jumps.
class V2SalesOverview extends StatefulWidget {
  const V2SalesOverview({
    super.key,
    required this.runtime,
    required this.orders,
    required this.branchId,
    this.closed = false,
    this.menuEmpty = false,
    this.onRating,
    this.onAddMenu,
  });
  final VendorRuntime runtime;
  final List<JsonObject> orders;
  final String? branchId;
  final bool closed, menuEmpty;
  final VoidCallback? onRating, onAddMenu;
  @override
  State<V2SalesOverview> createState() => _V2SalesOverviewState();
}

class _V2SalesOverviewState extends State<V2SalesOverview> {
  bool _yesterday = false;

  Future<void> _pickDay() async {
    final l = _Look(context);
    final pick = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (label, value) in [
              ('Today', false),
              ('Yesterday', true),
            ])
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text(label, style: l.text(16, weight: FontWeight.w600)),
                trailing: value == _yesterday
                    ? Icon(Icons.check_rounded, color: l.green)
                    : null,
                onTap: () => Navigator.pop(context, value),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (pick != null && mounted) setState(() => _yesterday = pick);
  }

  double? _rating;
  int _reviews = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadRating());
  }

  @override
  void didUpdateWidget(covariant V2SalesOverview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branchId != widget.branchId) {
      setState(() {
        _rating = null;
        _reviews = 0;
      });
      unawaited(_loadRating());
    }
  }

  Future<void> _loadRating() async {
    if (HomeSample.on) {
      // After the first frame: setState is not allowed inside initState.
      await Future<void>.value();
      if (!mounted) return;
      final r = HomeSample.rating;
      setState(() {
        _rating = r?.$1;
        _reviews = r?.$2 ?? 0;
      });
      return;
    }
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
      // Rating is extra: the row says "New".
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final real = DateTime.now();
    // Yesterday shows the whole day, compared with the day before.
    final now = _yesterday
        ? DateTime(real.year, real.month, real.day - 1, 23, 59)
        : real;
    final yesterdayDate = DateTime(now.year, now.month, now.day - 1, 12);
    List<JsonObject> on(DateTime d) => widget.orders.where((o) {
      final at = _at(o);
      return at != null && _sameDay(at, d) && !_gone.contains(o['status']);
    }).toList();
    int value(JsonObject o) =>
        (o['vendor_payable_minor'] as num?)?.toInt() ?? 0;
    int total(Iterable<JsonObject> l) => l.fold(0, (s, o) => s + value(o));
    final today = on(now);
    final yesterday = on(yesterdayDate);
    final recent = [
      for (var d = 1; d <= 7; d++)
        on(DateTime(now.year, now.month, now.day - d, 12)),
    ].where((day) => day.isNotEmpty).toList();
    final usual = [for (final day in recent) ...day];
    final sales = total(today);
    int soFar(List<JsonObject> list) => total(
      list.where((o) {
        final at = _at(o)!;
        return at.hour * 60 + at.minute <= now.hour * 60 + now.minute;
      }),
    );
    final yesterdaySoFar = soFar(yesterday);
    final change = yesterdaySoFar > 0 && sales > 0
        ? (sales - yesterdaySoFar) / yesterdaySoFar * 100
        : null;
    final everSold = widget.orders.any((o) => !_gone.contains(o['status']));
    final visible = widget.runtime.balancesVisible;
    final average = today.isEmpty ? 0 : sales ~/ today.length;

    String clock(DateTime t) {
      final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
      return '$h ${t.hour < 12 ? 'am' : 'pm'}';
    }

    // The line under the figure: what the state means, in one sentence.
    final String? note = _yesterday
        ? (sales > 0 ? null : 'No sales yesterday')
        : sales > 0
        ? null
        : yesterdaySoFar > 0
        ? 'No sales yet today · Yesterday ${homeNaira(yesterdaySoFar)} by ${clock(now)}'
        : everSold
        ? 'No sales yet today'
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              'Net sales',
              style: l.text(15, weight: FontWeight.w500, color: l.muted),
            ),
            const SizedBox(width: 4),
            IconButton(
              onPressed: widget.runtime.toggleBalances,
              tooltip: visible ? 'Hide amounts' : 'Show amounts',
              visualDensity: VisualDensity.compact,
              icon: Icon(
                visible
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 20,
                color: l.muted,
              ),
            ),
            const Spacer(),
            Material(
              color: l.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: l.line, width: 1.2),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _pickDay,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _yesterday ? 'Yesterday' : 'Today',
                        style: l.text(14.5, weight: FontWeight.w500),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.expand_more_rounded, size: 18, color: l.ink),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  visible ? homeNaira(sales) : '₦ ••••••',
                  style: l
                      .text(38, weight: FontWeight.w800)
                      .copyWith(letterSpacing: -1.2, height: 1.1),
                ),
              ),
            ),
            if (change != null && change.abs() >= .1 && visible) ...[
              const SizedBox(width: 10),
              Icon(
                change > 0
                    ? Icons.north_east_rounded
                    : Icons.south_east_rounded,
                size: 18,
                color: change > 0 ? l.up : l.red,
              ),
              const SizedBox(width: 2),
              Text(
                '${change.abs().toStringAsFixed(1)}%',
                style: l.text(
                  15,
                  weight: FontWeight.w700,
                  color: change > 0 ? l.up : l.red,
                ),
              ),
            ],
          ],
        ),
        if (note != null) ...[
          const SizedBox(height: 4),
          Text(
            note,
            style: l.text(13.5, weight: FontWeight.w500, color: l.muted),
          ),
        ],
        const SizedBox(height: 18),
        // One chart, always the same size. A store that has sold sees
        // today's line against its usual day; a new store sees what will
        // appear here, in words, inside the same frame.
        SizedBox(
          height: 176,
          // A line only when there is something real to draw: sales today,
          // or a usual day built from at least three orders.
          child: today.isNotEmpty || usual.length >= 3
              ? _DayChart(
                  today: today,
                  yesterday: usual,
                  ghostDays: recent.length,
                  now: now,
                  look: l,
                  ghostLabel: 'Usual day',
                )
              : Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        !everSold
                            ? 'Sales will show here'
                            : _yesterday
                            ? 'No sales on this day'
                            : 'No sales this week',
                        style: l.text(15, weight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        !everSold
                            ? 'Your first order starts the chart.'
                            : _yesterday
                            ? 'Nothing was sold, so there is no line.'
                            : "Today's sales will show here.",
                        style: l.text(13.5, color: l.muted),
                      ),
                      if (widget.menuEmpty && widget.onAddMenu != null)
                        TextButton(
                          onPressed: widget.onAddMenu,
                          style: TextButton.styleFrom(
                            foregroundColor: l.green,
                            textStyle: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          child: const Text('Add your menu →'),
                        ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 18),
        // Spread edge to edge: Orders in line with the left edge, Rating
        // with the right, equal gaps, dividers halfway.
        LayoutBuilder(
          builder: (context, box) => IntrinsicHeight(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Figure(
                  look: l,
                  maxWidth: (box.maxWidth - 40) / 3,
                  label: 'Orders',
                  value: '${today.length}',
                ),
                VerticalDivider(width: 1, thickness: 1, color: l.line),
                _Figure(
                  look: l,
                  maxWidth: (box.maxWidth - 40) / 3,
                  label: 'Avg. order',
                  value: today.isEmpty
                      ? (visible ? homeNaira(0) : '₦ ••••')
                      : visible
                      ? homeNaira(average)
                      : '₦ ••••',
                ),
                VerticalDivider(width: 1, thickness: 1, color: l.line),
                _Figure(
                  look: l,
                  maxWidth: (box.maxWidth - 40) / 3,
                  label: 'Rating',
                  value: _rating == null
                      ? 'No reviews'
                      : _rating!.toStringAsFixed(1),
                  quiet: _rating == null,
                  star: _rating != null,
                  hint: _reviews > 0
                      ? '$_reviews review${_reviews == 1 ? '' : 's'}'
                      : null,
                  onTap: widget.onRating,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({
    required this.look,
    required this.maxWidth,
    required this.label,
    required this.value,
    this.star = false,
    this.quiet = false,
    this.hint,
    this.onTap,
  });
  final _Look look;
  final double maxWidth;
  final String label, value;
  final bool star, quiet;
  final String? hint;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final l = look;
    // Equal columns, centred: even gaps on every phone; text shrinks a
    // little rather than breaking onto a second line.
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, style: l.text(14, color: l.muted)),
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      value,
                      style: quiet
                          ? l.text(16, weight: FontWeight.w600, color: l.muted)
                          : l
                                .text(24, weight: FontWeight.w800)
                                .copyWith(letterSpacing: -.4),
                    ),
                    if (star) ...[
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.star_rounded,
                        size: 22,
                        color: Color(0xFFF5A623),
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

class _DayChart extends StatelessWidget {
  const _DayChart({
    required this.today,
    required this.yesterday,
    required this.now,
    required this.look,
    this.ghostLabel = 'Yesterday',
    this.ghostDays = 1,
  });
  final List<JsonObject> today, yesterday;
  final DateTime now;
  final _Look look;
  final String ghostLabel;
  final int ghostDays;

  @override
  Widget build(BuildContext context) {
    final l = look;
    // The trading day shown: 8 am to 8 pm, widened to fit any order outside.
    var start = 8, end = 20;
    for (final o in [...today, ...yesterday]) {
      final h = _at(o)!.hour;
      if (h < start) start = h;
      if (h + 1 > end) end = h + 1;
    }
    final hours = end - start;
    String label(int h) {
      final d = h % 12 == 0 ? 12 : h % 12;
      return '$d ${h < 12 || h == 24 ? 'am' : 'pm'}';
    }

    final ticks = [
      for (var i = 0; i <= 4; i++) start + (hours * i / 4).round(),
    ];
    return Column(
      children: [
        if (yesterday.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Container(
                  width: 14,
                  height: 2,
                  decoration: BoxDecoration(
                    color: l.muted.withValues(alpha: .45),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 6),
                Text(ghostLabel, style: l.text(12, color: l.muted)),
              ],
            ),
          ),
        Expanded(
          child: CustomPaint(
            size: Size.infinite,
            painter: _DayChartPainter(
              today: today,
              yesterday: yesterday,
              ghostDays: ghostDays,
              start: start,
              end: end,
              now: now,
              line: l.green,
              ghost: l.muted.withValues(alpha: .35),
              grid: l.line,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final t in ticks)
              Text(label(t), style: l.text(12, color: l.muted)),
          ],
        ),
      ],
    );
  }
}

class _DayChartPainter extends CustomPainter {
  _DayChartPainter({
    required this.today,
    required this.yesterday,
    required this.start,
    required this.end,
    required this.now,
    required this.line,
    required this.ghost,
    required this.grid,
    this.ghostDays = 1,
  });
  final int ghostDays;
  final List<JsonObject> today, yesterday;
  final int start, end;
  final DateTime now;
  final Color line, ghost, grid;

  /// Running total at each half hour from [start] up to [until] hours.
  List<double> _running(List<JsonObject> orders, double until) {
    final sorted = [...orders]..sort((a, b) => _at(a)!.compareTo(_at(b)!));
    final out = <double>[];
    var sum = 0.0, i = 0;
    for (var t = start.toDouble(); t <= until + 1e-9; t += .5) {
      while (i < sorted.length) {
        final at = _at(sorted[i])!;
        if (at.hour + at.minute / 60 > t) break;
        sum += (sorted[i]['vendor_payable_minor'] as num?)?.toDouble() ?? 0;
        i++;
      }
      out.add(sum);
    }
    return out;
  }

  Path _smooth(List<Offset> pts) {
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final mid = (pts[i - 1].dx + pts[i].dx) / 2;
      path.cubicTo(mid, pts[i - 1].dy, mid, pts[i].dy, pts[i].dx, pts[i].dy);
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Faint dashed guides.
    final dash = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var g = 0; g < 4; g++) {
      final y = size.height * g / 3;
      for (var x = 0.0; x < size.width; x += 7) {
        canvas.drawLine(Offset(x, y), Offset(x + 3, y), dash);
      }
    }
    final hours = (end - start).toDouble();
    final nowH = (now.hour + now.minute / 60).clamp(
      start.toDouble(),
      end.toDouble(),
    );
    final todayRun = _running(today, nowH);
    // The usual day is an average, so it is drawn as a gentle curve: each
    // point eased with its neighbours instead of jumping at each order.
    final raw = [
      for (final v in _running(yesterday, end.toDouble()))
        v / (ghostDays < 1 ? 1 : ghostDays),
    ];
    final ghostRun = [
      for (var i = 0; i < raw.length; i++)
        () {
          var sum = 0.0, n = 0;
          for (var k = i - 3; k <= i + 3; k++) {
            if (k >= 0 && k < raw.length) {
              sum += raw[k];
              n++;
            }
          }
          return sum / n;
        }(),
    ];
    final top = [
      ...todayRun,
      ...ghostRun,
    ].fold<double>(0, (a, b) => b > a ? b : a);
    final max = top <= 0 ? 1.0 : top * 1.12;
    Offset at(int i, double v) => Offset(
      size.width * (i * .5) / hours,
      size.height - 4 - (size.height - 12) * v / max,
    );

    if (ghostRun.any((v) => v > 0)) {
      canvas.drawPath(
        _smooth([for (var i = 0; i < ghostRun.length; i++) at(i, ghostRun[i])]),
        Paint()
          ..color = ghost
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round,
      );
    }
    if (todayRun.isEmpty) return;
    final pts = [for (var i = 0; i < todayRun.length; i++) at(i, todayRun[i])];
    if (pts.length == 1) pts.add(pts.first.translate(1, 0));
    final path = _smooth(pts);
    final fill = Path.from(path)
      ..lineTo(pts.last.dx, size.height)
      ..lineTo(pts.first.dx, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [line.withValues(alpha: .20), line.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(
      pts.last,
      6.5,
      Paint()..color = line.withValues(alpha: .18),
    );
    canvas.drawCircle(pts.last, 4, Paint()..color = line);
  }

  @override
  bool shouldRepaint(_DayChartPainter old) =>
      old.today != today || old.yesterday != yesterday || old.line != line;
}

/// The chart space before there is a line to draw: a soft icon, what will
/// The customer app's bell: round 2 px lines on a 24 grid.
class V2Bell extends StatelessWidget {
  const V2Bell({super.key, this.size = 24});
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _BellPainter(_Look(context).ink)),
  );
}

class _BellPainter extends CustomPainter {
  const _BellPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    canvas.drawPath(
      Path()
        ..moveTo(12, 2.8)
        ..lineTo(12, 4.6)
        ..moveTo(6.3, 16)
        ..lineTo(6.3, 11)
        ..cubicTo(6.3, 7.6, 8.8, 4.8, 12, 4.8)
        ..cubicTo(15.2, 4.8, 17.7, 7.6, 17.7, 11)
        ..lineTo(17.7, 16)
        ..lineTo(19.6, 18)
        ..lineTo(4.4, 18)
        ..close()
        ..moveTo(10, 20.3)
        ..arcToPoint(
          const Offset(14, 20.3),
          radius: const Radius.circular(2.1),
          clockwise: false,
        ),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_BellPainter old) => old.color != color;
}

/// Quick actions on the open page: round tinted icons with a label, evenly
/// spread, no box around them.
class V2ActionRow extends StatelessWidget {
  const V2ActionRow(this.actions, {super.key});
  final List<V2QuickAction> actions;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final a in actions)
          Expanded(
            child: Semantics(
              button: true,
              label: a.label,
              child: InkWell(
                onTap: a.onTap,
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    children: [
                      Container(
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(
                          color: l.tint,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(a.icon, size: 26, color: l.green),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        a.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: l.text(13.5, weight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The order's main dish: one photo with a small "+2" when there is more,
/// as on the customer app's order cards.
class _OrderThumb extends StatelessWidget {
  const _OrderThumb({
    required this.runtime,
    required this.order,
    required this.catalogue,
    this.size = 58,
  });
  final VendorRuntime runtime;
  final JsonObject order;
  final List<CatalogueItem> catalogue;
  final double size;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final more = (order['lines'] as List? ?? const []).length - 1;
    return SizedBox(
      width: size + 6,
      height: size + 6,
      child: Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox.square(
              dimension: size,
              child: ColoredBox(
                color: l.tint,
                child: _photo(context, runtime, order, catalogue, size * .4),
              ),
            ),
          ),
          if (more > 0)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: l.green,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: l.card, width: 2),
                ),
                child: Text(
                  '+$more',
                  style: l.text(
                    11.5,
                    weight: FontWeight.w700,
                    color: l.dark ? const Color(0xFF06201D) : Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The first dish's name, and the rest as one quiet line.
(String, String) _dishes(JsonObject order) {
  final names = (order['lines'] as List? ?? const [])
      .map(jsonObject)
      .map((l) {
        final name = l['item_name']?.toString().trim() ?? '';
        final q = (l['quantity'] as num?)?.toInt() ?? 1;
        return q > 1 ? '$q× $name' : name;
      })
      .where((n) => n.isNotEmpty)
      .toList();
  if (names.isEmpty) return (_number(order), '');
  return (names.first, names.skip(1).join(', '));
}

/// A round, soft "open" button, as on the customer app.
class _OpenChevron extends StatelessWidget {
  const _OpenChevron();
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: l.dark
            ? l.scheme.surfaceContainerHighest
            : const Color(0xFFF1F4F3),
        shape: BoxShape.circle,
      ),
      child: Icon(Icons.chevron_right_rounded, size: 22, color: l.ink),
    );
  }
}

/// A new order waiting for a decision: when it came and what it is worth,
/// the dishes, then Decline or Accept below a hairline.
class V2NewOrderCard extends StatelessWidget {
  const V2NewOrderCard({
    super.key,
    required this.runtime,
    required this.order,
    required this.catalogue,
    required this.onOpen,
    required this.onAccept,
    required this.onDecline,
  });
  final VendorRuntime runtime;
  final JsonObject order;
  final List<CatalogueItem> catalogue;
  final VoidCallback onOpen, onAccept, onDecline;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final (title, rest) = _dishes(order);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        decoration: l.box(),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
                        decoration: BoxDecoration(
                          color: l.green,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.bolt_rounded,
                              size: 14,
                              color: l.dark
                                  ? const Color(0xFF06201D)
                                  : Colors.white,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              'New',
                              style: l.text(
                                12.5,
                                weight: FontWeight.w700,
                                color: l.dark
                                    ? const Color(0xFF06201D)
                                    : Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _Ticker(
                          builder: (context) => Text(
                            timeAgo(_at(order)),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: l.text(13, color: l.muted),
                          ),
                        ),
                      ),
                      Text(
                        homeNaira(order['vendor_payable_minor']),
                        style: l
                            .text(17, weight: FontWeight.w700)
                            .copyWith(letterSpacing: -.3),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      _OrderThumb(
                        runtime: runtime,
                        order: order,
                        catalogue: catalogue,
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
                              style: l.text(16, weight: FontWeight.w700),
                            ),
                            if (rest.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                '+ $rest',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: l.text(13.5, color: l.muted),
                              ),
                            ],
                            const SizedBox(height: 2),
                            Text(
                              _number(order),
                              style: l.text(12.5, color: l.muted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: onDecline,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: l.ink,
                            backgroundColor: l.card,
                            side: BorderSide(color: l.line, width: 1.2),
                            minimumSize: const Size(0, 44),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          child: const Text('Decline'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          onPressed: onAccept,
                          style: FilledButton.styleFrom(
                            backgroundColor: l.green,
                            foregroundColor: l.dark
                                ? const Color(0xFF06201D)
                                : Colors.white,
                            minimumSize: const Size(0, 44),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          child: const Text('Accept'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One order as its own card, like the customer app's order cards: a stage
/// pill, the dish, the code and time, and a round open button. Live orders
/// also show a track of where they are; finished ones show the amount.
class V2OrderRow extends StatelessWidget {
  const V2OrderRow({
    super.key,
    required this.runtime,
    required this.order,
    required this.catalogue,
    required this.onOpen,
    this.overdue = false,
    this.divider = true,
  });
  final VendorRuntime runtime;
  final JsonObject order;
  final List<CatalogueItem> catalogue;
  final VoidCallback onOpen;
  final bool overdue;

  /// Kept for older callers; each order is now its own card.
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final status = order['status']?.toString() ?? '';
    final days = DateTime.now().difference(_at(order) ?? DateTime.now()).inDays;
    const done = {'DELIVERED', 'COMPLETED', 'CANCELLED', 'REJECTED'};
    final finished = done.contains(status);
    final (label, tone, stage) = overdue
        ? ('Overdue · ${days}d', l.amber, -1)
        : switch (status) {
            'DELIVERED' || 'COMPLETED' => ('Delivered', l.up, -1),
            'CANCELLED' || 'REJECTED' => ('Cancelled', l.red, -1),
            'READY' || 'READY_FOR_PICKUP' => ('Ready', l.green, 2),
            'PICKED_UP' ||
            'HANDED_OVER' ||
            'DELIVERING' => ('With rider', l.green, 3),
            'SUBSTITUTION_REQUIRED' ||
            'AWAITING_CUSTOMER' => ('Waiting on customer', l.amber, 1),
            'ACCEPTED' => ('Accepted', l.green, 0),
            _ => ('Preparing', l.green, 1),
          };
    final (title, _) = _dishes(order);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: l.box(),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              child: Row(
                children: [
                  _OrderThumb(
                    runtime: runtime,
                    order: order,
                    catalogue: catalogue,
                    size: 54,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!finished) ...[
                          _Pill(label, tone),
                          const SizedBox(height: 6),
                        ],
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: l.text(15.5, weight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        _Ticker(
                          builder: (context) => Text(
                            finished
                                ? '${timeAgo(_at(order))} · $label'
                                : '${_number(order)} · ${timeAgo(_at(order))}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: l.text(13, color: l.muted),
                          ),
                        ),
                        if (stage >= 0) ...[
                          const SizedBox(height: 10),
                          _StageTrack(stage: stage, look: l),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (finished || overdue) ...[
                    Text(
                      homeNaira(order['vendor_payable_minor']),
                      style: l.text(15, weight: FontWeight.w700),
                    ),
                    const SizedBox(width: 8),
                  ],
                  const _OpenChevron(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Accepted → Preparing → Ready → With rider, as dots on a line.
class _StageTrack extends StatelessWidget {
  const _StageTrack({required this.stage, required this.look});
  final int stage;
  final _Look look;
  @override
  Widget build(BuildContext context) {
    final l = look;
    Widget dot(int i) => Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: i <= stage ? l.green : l.line,
        shape: BoxShape.circle,
      ),
    );
    Widget bar(int i) => Expanded(
      child: Container(
        height: 3,
        margin: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: i < stage ? l.green : l.line,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
    return Row(
      children: [dot(0), bar(0), dot(1), bar(1), dot(2), bar(2), dot(3)],
    );
  }
}

/// A white rounded card holding a list of rows, as the customer app does.
class V2ListCard extends StatelessWidget {
  const V2ListCard({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: children,
  );
}

/// Nothing to list yet, in the customer app's way: a soft icon, a short
/// title and one muted line, inside the same white card.
class V2EmptyCard extends StatelessWidget {
  const V2EmptyCard({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
  });
  final IconData icon;
  final String title, message;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: l.tint.withValues(alpha: l.dark ? 1 : .7),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(icon, size: 30, color: l.green),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: l.text(15, weight: FontWeight.w700)),
                const SizedBox(height: 3),
                Text(message, style: l.text(13.5, color: l.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A thin full-width rule between the big blocks of the open layout.
class V2Rule extends StatelessWidget {
  const V2Rule({super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 20),
    child: Divider(height: 1, color: _Look(context).line),
  );
}

// ===================== Orders tab =====================

/// Active, Scheduled or History, as one calm segmented switch with counts.
class V2OrderViews extends StatelessWidget {
  const V2OrderViews({
    super.key,
    required this.value,
    required this.counts,
    required this.onChanged,
  });
  final String value;
  final Map<String, int> counts;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: l.dark ? l.scheme.surfaceContainer : const Color(0xFFEDF1F2),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          for (final view in const ['Active', 'Scheduled', 'History'])
            Expanded(
              child: GestureDetector(
                onTap: () => onChanged(view),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: value == view ? l.card : Colors.transparent,
                    borderRadius: BorderRadius.circular(11),
                    boxShadow: value == view && !l.dark
                        ? const [
                            BoxShadow(
                              color: Color(0x14000000),
                              blurRadius: 8,
                              offset: Offset(0, 2),
                            ),
                          ]
                        : null,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          view,
                          style: l.text(
                            14,
                            weight: value == view
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: value == view ? l.ink : l.muted,
                          ),
                        ),
                        if ((counts[view] ?? 0) > 0) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: value == view ? l.green : l.line,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              '${counts[view]}',
                              style: l.text(
                                11.5,
                                weight: FontWeight.w700,
                                color: value == view
                                    ? (l.dark
                                          ? const Color(0xFF06201D)
                                          : Colors.white)
                                    : l.muted,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A small group heading inside a view: "Preparing  3", with an optional
/// quiet note on the right.
class V2GroupTitle extends StatelessWidget {
  const V2GroupTitle(this.title, {super.key, this.count, this.note});
  final String title;
  final int? count;
  final String? note;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: Row(
        children: [
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: l
                  .text(16, weight: FontWeight.w700)
                  .copyWith(letterSpacing: -.2),
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 8),
            Text(
              '$count',
              style: l.text(14, weight: FontWeight.w600, color: l.muted),
            ),
          ],
          if (note != null) ...[
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                note!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: l.text(13, color: l.muted),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The next step for an order in the kitchen, as (label, action route).
(String, String)? orderNextStep(JsonObject order) {
  final shop = order['domain'] == 'SHOP';
  final own =
      order['delivery_responsibility'] == 'VENDOR_OWN_DELIVERY' ||
      order['fulfilment_mode'] == 'PICKUP';
  return switch (order['status']) {
    'ACCEPTED' =>
      shop ? ('Start picking', 'picking') : ('Start cooking', 'preparing'),
    'PREPARING' => shop ? null : ('Mark ready', 'ready-for-pickup'),
    'PICKING' => ('Packed', 'pack'),
    'PACKING' => ('Mark ready', 'ready-for-pickup'),
    'READY' || 'READY_FOR_PICKUP' => own ? ('Handed over', 'pickup') : null,
    _ => null,
  };
}

/// An accepted order on the Orders tab: the dish, who and when, the amount,
/// how long it has been going, and the one next step.
class V2ActiveOrderCard extends StatelessWidget {
  const V2ActiveOrderCard({
    super.key,
    required this.runtime,
    required this.order,
    required this.catalogue,
    required this.onOpen,
    this.onStep,
    this.scheduled = false,
  });
  final VendorRuntime runtime;
  final JsonObject order;
  final List<CatalogueItem> catalogue;
  final VoidCallback onOpen;
  final ValueChanged<String>? onStep;
  final bool scheduled;

  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final (title, rest) = _dishes(order);
    final status = order['status']?.toString() ?? '';
    final customer = order['customer_first_name']?.toString().trim() ?? '';
    final rider = order['rider_name']?.toString().trim() ?? '';
    final eta = (order['rider_eta_minutes'] as num?)?.toInt();
    final pickup = order['fulfilment_mode'] == 'PICKUP';
    final step = scheduled ? null : orderNextStep(order);
    final minutes = DateTime.now()
        .difference(_at(order) ?? DateTime.now())
        .inMinutes;
    final cooking = DashboardController.working.contains(status);
    final late = cooking && minutes > 25;
    final when = orderScheduledFor(order);
    // One line on what is happening now.
    final String? state = scheduled
        ? (when == null ? null : 'Due ${scheduleTimeLabel(when)}')
        : cooking
        ? '${status == 'ACCEPTED' ? 'Accepted' : 'Cooking'} · $minutes min'
        : DashboardController.ready.contains(status)
        ? (rider.isNotEmpty
              ? '$rider arriving${eta == null ? '' : ' · $eta min'}'
              : pickup
              ? 'Waiting for the customer'
              : 'Waiting for a rider')
        : const {'PICKED_UP', 'HANDED_OVER', 'DELIVERING'}.contains(status)
        ? (rider.isNotEmpty ? '$rider is delivering' : 'On the way')
        : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: l.box(),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _OrderThumb(
                        runtime: runtime,
                        order: order,
                        catalogue: catalogue,
                        size: 54,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: l.text(
                                      15.5,
                                      weight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  homeNaira(order['vendor_payable_minor']),
                                  style: l.text(15, weight: FontWeight.w700),
                                ),
                              ],
                            ),
                            if (rest.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                '+ $rest',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: l.text(13, color: l.muted),
                              ),
                            ],
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Icon(
                                  pickup
                                      ? Icons.storefront_outlined
                                      : Icons.delivery_dining_outlined,
                                  size: 15,
                                  color: l.muted,
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    [
                                      if (customer.isNotEmpty) customer,
                                      _number(order),
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: l.text(12.5, color: l.muted),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (state != null || step != null) ...[
                    const SizedBox(height: 12),
                    Divider(height: 1, color: l.line),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        if (state != null) ...[
                          Icon(
                            scheduled
                                ? Icons.event_outlined
                                : cooking
                                ? Icons.timer_outlined
                                : Icons.two_wheeler_outlined,
                            size: 17,
                            color: late ? l.amber : l.green,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: _Ticker(
                              builder: (context) => Text(
                                state,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: l.text(
                                  13.5,
                                  weight: FontWeight.w600,
                                  color: late ? l.amber : l.ink,
                                ),
                              ),
                            ),
                          ),
                        ] else
                          const Spacer(),
                        if (step != null && onStep != null)
                          FilledButton(
                            onPressed: () => onStep!(step.$2),
                            style: FilledButton.styleFrom(
                              backgroundColor: l.green,
                              foregroundColor: l.dark
                                  ? const Color(0xFF06201D)
                                  : Colors.white,
                              minimumSize: const Size(0, 38),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(11),
                              ),
                              textStyle: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            child: Text(step.$1),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One day of finished orders: the day's takings on top, then compact rows
/// in a single white card, like a bank statement.
class V2HistoryDay extends StatelessWidget {
  const V2HistoryDay({
    super.key,
    required this.runtime,
    required this.label,
    required this.orders,
    required this.catalogue,
    required this.onOpen,
  });
  final VendorRuntime runtime;
  final String label;
  final List<JsonObject> orders;
  final List<CatalogueItem> catalogue;
  final ValueChanged<String> onOpen;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final sold = orders.where((o) => !_gone.contains(o['status'])).toList();
    final takings = sold.fold<int>(
      0,
      (s, o) => s + ((o['vendor_payable_minor'] as num?)?.toInt() ?? 0),
    );
    String clock(DateTime t) {
      final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
      return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'am' : 'pm'}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        V2GroupTitle(
          label,
          note: runtime.balancesVisible
              ? '${homeNaira(takings)} · ${sold.length} order${sold.length == 1 ? '' : 's'}'
              : '${sold.length} order${sold.length == 1 ? '' : 's'}',
        ),
        Container(
          decoration: l.box(),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                for (var i = 0; i < orders.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: 74,
                      endIndent: 16,
                      color: l.line,
                    ),
                  InkWell(
                    onTap: () =>
                        onOpen(orders[i]['vendor_order_id'].toString()),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: SizedBox.square(
                              dimension: 46,
                              child: ColoredBox(
                                color: l.tint,
                                child: _photo(
                                  context,
                                  runtime,
                                  orders[i],
                                  catalogue,
                                  18,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _dishes(orders[i]).$1,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: l.text(14.5, weight: FontWeight.w600),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    if ((orders[i]['customer_first_name'] ?? '')
                                        .toString()
                                        .isNotEmpty)
                                      orders[i]['customer_first_name'],
                                    if (_at(orders[i]) != null)
                                      clock(_at(orders[i])!),
                                    _number(orders[i]),
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: l.text(12.5, color: l.muted),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                homeNaira(orders[i]['vendor_payable_minor']),
                                style: l
                                    .text(14.5, weight: FontWeight.w700)
                                    .copyWith(
                                      decoration:
                                          _gone.contains(orders[i]['status'])
                                          ? TextDecoration.lineThrough
                                          : null,
                                      color: _gone.contains(orders[i]['status'])
                                          ? l.muted
                                          : null,
                                    ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _gone.contains(orders[i]['status'])
                                    ? 'Cancelled'
                                    : 'Delivered',
                                style: l.text(
                                  12,
                                  weight: FontWeight.w600,
                                  color: _gone.contains(orders[i]['status'])
                                      ? l.red
                                      : l.up,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// A calm empty view: a soft icon, a short title and one line.
class V2OrdersEmpty extends StatelessWidget {
  const V2OrdersEmpty({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
    this.onAction,
  });
  final IconData icon;
  final String title, message;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: l.tint, shape: BoxShape.circle),
            child: Icon(icon, size: 30, color: l.green),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: l.text(17, weight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: l.text(14, color: l.muted).copyWith(height: 1.45),
          ),
          if (action != null && onAction != null) ...[
            const SizedBox(height: 10),
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(foregroundColor: l.green),
              child: Text(action!),
            ),
          ],
        ],
      ),
    );
  }
}

/// A soft note across the top of the Active view.
class V2OrdersNote extends StatelessWidget {
  const V2OrdersNote(this.text, {super.key, this.action, this.onAction});
  final String text;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: l.amber.withValues(alpha: l.dark ? .16 : .09),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.storefront_outlined, size: 18, color: l.amber),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: l.text(13.5, weight: FontWeight.w500, color: l.ink),
            ),
          ),
          if (action != null && onAction != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                foregroundColor: l.green,
                visualDensity: VisualDensity.compact,
              ),
              child: Text(action!),
            ),
        ],
      ),
    );
  }
}

/// Fades and lifts a new card in once, so arrivals are noticed.
class V2ArriveIn extends StatelessWidget {
  const V2ArriveIn({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 320),
    curve: Curves.easeOutCubic,
    builder: (context, t, child) => Opacity(
      opacity: t,
      child: Transform.translate(offset: Offset(0, (1 - t) * 12), child: child),
    ),
    child: child,
  );
}

// ===================== Orders tab, v3 =====================

/// Text tabs with a sliding teal underline, as on the customer app's
/// Orders screen, each with a quiet count.
class V2OrderTabs extends StatelessWidget {
  const V2OrderTabs({
    super.key,
    required this.tabs,
    required this.value,
    required this.counts,
    required this.onChanged,
  });
  final List<String> tabs;
  final String value;
  final Map<String, int> counts;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: l.line)),
      ),
      child: Row(
        children: [
          for (final tab in tabs)
            Expanded(
              child: InkWell(
                onTap: () => onChanged(tab),
                child: Column(
                  children: [
                    const SizedBox(height: 10),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            tab,
                            style: l.text(
                              14.5,
                              weight: value == tab
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: value == tab ? l.ink : l.muted,
                            ),
                          ),
                          if ((counts[tab] ?? 0) > 0) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: tab == 'Needs action'
                                    ? l.green
                                    : (value == tab
                                          ? l.tint
                                          : l.line.withValues(alpha: .7)),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                '${counts[tab]}',
                                style: l.text(
                                  11.5,
                                  weight: FontWeight.w700,
                                  color: tab == 'Needs action'
                                      ? (l.dark
                                            ? const Color(0xFF06201D)
                                            : Colors.white)
                                      : (value == tab ? l.green : l.muted),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOut,
                      height: 3,
                      margin: const EdgeInsets.symmetric(horizontal: 18),
                      decoration: BoxDecoration(
                        color: value == tab ? l.green : Colors.transparent,
                        borderRadius: BorderRadius.circular(3),
                      ),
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

/// "3 orders need action": a soft teal bar that stays until they are
/// handled; tapping it opens the queue.
class V2NeedsActionBar extends StatelessWidget {
  const V2NeedsActionBar({super.key, required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Material(
        color: l.green,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 13, 12, 13),
            child: Row(
              children: [
                const _PulseDot(),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    count == 1
                        ? '1 new order needs action'
                        : '$count new orders need action',
                    style: l.text(
                      14.5,
                      weight: FontWeight.w700,
                      color: l.dark ? const Color(0xFF06201D) : Colors.white,
                    ),
                  ),
                ),
                Text(
                  'Review',
                  style: l.text(
                    14,
                    weight: FontWeight.w600,
                    color: (l.dark ? const Color(0xFF06201D) : Colors.white)
                        .withValues(alpha: .85),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: (l.dark ? const Color(0xFF06201D) : Colors.white)
                      .withValues(alpha: .85),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A small white dot that breathes, so waiting orders feel alive.
class _PulseDot extends StatefulWidget {
  const _PulseDot();
  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 18,
    child: AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 8 + 10 * _c.value,
            height: 8 + 10 * _c.value,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: .45 * (1 - _c.value)),
            ),
          ),
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
            ),
          ),
        ],
      ),
    ),
  );
}

/// New orders, one at a time, oldest first: what was ordered, by whom, for
/// how much, then Decline or Accept. Swipe to look ahead. Pops with
/// (order id, 'accept' | 'reject') when a decision is made.
class V2NewOrderQueue extends StatefulWidget {
  const V2NewOrderQueue({
    super.key,
    required this.runtime,
    required this.orders,
    required this.catalogue,
  });
  final VendorRuntime runtime;
  final List<JsonObject> orders;
  final List<CatalogueItem> catalogue;
  @override
  State<V2NewOrderQueue> createState() => _V2NewOrderQueueState();
}

class _V2NewOrderQueueState extends State<V2NewOrderQueue> {
  final _pages = PageController();
  int _index = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final orders = widget.orders;
    final order = orders[_index.clamp(0, orders.length - 1)];
    final id = order['vendor_order_id'].toString();
    final height = MediaQuery.sizeOf(context).height;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: (height * .82).clamp(420, 720),
        child: Column(
          children: [
            // Header: live dot, what this is, where we are in the queue.
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 14, 0),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: l.green,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: l.green.withValues(alpha: .35),
                          blurRadius: 8,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'New order',
                    style: l
                        .text(18, weight: FontWeight.w700)
                        .copyWith(letterSpacing: -.3),
                  ),
                  const Spacer(),
                  if (orders.length > 1)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: l.tint,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '${_index + 1} of ${orders.length}',
                        style: l.text(
                          13,
                          weight: FontWeight.w700,
                          color: l.green,
                        ),
                      ),
                    ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close_rounded, color: l.muted),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _pages,
                itemCount: orders.length,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (context, i) => _QueueOrder(
                  runtime: widget.runtime,
                  order: orders[i],
                  catalogue: widget.catalogue,
                ),
              ),
            ),
            if (orders.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < orders.length; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        width: i == _index ? 18 : 6,
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: i == _index ? l.green : l.line,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context, (id, 'reject')),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: l.ink,
                        side: BorderSide(color: l.line, width: 1.2),
                        minimumSize: const Size(0, 54),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: const Text('Decline'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(context, (id, 'accept')),
                      style: FilledButton.styleFrom(
                        backgroundColor: l.green,
                        foregroundColor: l.dark
                            ? const Color(0xFF06201D)
                            : Colors.white,
                        minimumSize: const Size(0, 54),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      child: const Text('Accept order'),
                    ),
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

/// One order inside the queue: the amount large, who and how, then each
/// dish with its photo, quantity and price.
class _QueueOrder extends StatelessWidget {
  const _QueueOrder({
    required this.runtime,
    required this.order,
    required this.catalogue,
  });
  final VendorRuntime runtime;
  final JsonObject order;
  final List<CatalogueItem> catalogue;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final lines = (order['lines'] as List? ?? const [])
        .map(jsonObject)
        .toList();
    final customer = order['customer_first_name']?.toString().trim() ?? '';
    final pickup = order['fulfilment_mode'] == 'PICKUP';
    final count = lines.fold<int>(
      0,
      (s, l) => s + ((l['quantity'] as num?)?.toInt() ?? 1),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 8),
      children: [
        Text(
          homeNaira(order['vendor_payable_minor']),
          style: l
              .text(34, weight: FontWeight.w800)
              .copyWith(letterSpacing: -1, height: 1.1),
        ),
        const SizedBox(height: 6),
        _Ticker(
          builder: (context) => Text(
            [
              if (customer.isNotEmpty) customer,
              '$count item${count == 1 ? '' : 's'}',
              timeAgo(_at(order)),
            ].join(' · '),
            style: l.text(14, color: l.muted),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            _QueueChip(
              icon: pickup
                  ? Icons.storefront_outlined
                  : Icons.delivery_dining_outlined,
              label: pickup ? 'Customer pickup' : 'Delivery',
            ),
            _QueueChip(
              icon: Icons.tag_rounded,
              label: _number(order).substring(1),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Divider(height: 1, color: l.line),
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox.square(
                    dimension: 52,
                    child: ColoredBox(
                      color: l.tint,
                      child: _photo(
                        context,
                        runtime,
                        {
                          'domain': order['domain'],
                          'lines': [line],
                        },
                        catalogue,
                        20,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Text(
                  '${(line['quantity'] as num?)?.toInt() ?? 1}×',
                  style: l.text(15, weight: FontWeight.w800, color: l.green),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    line['item_name']?.toString() ?? '',
                    style: l.text(15, weight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  homeNaira(line['quoted_total_minor']),
                  style: l.text(14.5, color: l.muted),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _QueueChip extends StatelessWidget {
  const _QueueChip({required this.icon, required this.label});
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
      decoration: BoxDecoration(
        color: l.dark ? l.scheme.surfaceContainer : const Color(0xFFF1F4F5),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: l.muted),
          const SizedBox(width: 6),
          Text(label, style: l.text(13, weight: FontWeight.w600)),
        ],
      ),
    );
  }
}

/// History's top: the chosen period and how it went.
class V2HistorySummary extends StatelessWidget {
  const V2HistorySummary({
    super.key,
    required this.range,
    required this.takings,
    required this.orders,
    required this.cancelled,
    required this.visible,
    required this.onRange,
  });
  final String range;
  final int takings, orders, cancelled;
  final bool visible;
  final VoidCallback onRange;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
      decoration: l.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: onRange,
            borderRadius: BorderRadius.circular(8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  range,
                  style: l.text(14, weight: FontWeight.w600, color: l.muted),
                ),
                Icon(Icons.expand_more_rounded, size: 18, color: l.muted),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            visible ? homeNaira(takings) : '₦ ••••••',
            style: l
                .text(28, weight: FontWeight.w800)
                .copyWith(letterSpacing: -.8),
          ),
          const SizedBox(height: 4),
          Text(
            [
              '$orders order${orders == 1 ? '' : 's'}',
              if (cancelled > 0) '$cancelled cancelled',
            ].join(' · '),
            style: l.text(13.5, color: l.muted),
          ),
        ],
      ),
    );
  }
}

/// One day of past orders as a statement: the time on the left, the dish
/// and who ordered it, the amount on the right. Only cancellations are
/// marked. Long days show five rows and a "Show all".
class V2HistoryDay2 extends StatelessWidget {
  const V2HistoryDay2({
    super.key,
    required this.runtime,
    required this.label,
    required this.orders,
    required this.catalogue,
    required this.onOpen,
    required this.expanded,
    required this.onExpand,
  });
  final VendorRuntime runtime;
  final String label;
  final List<JsonObject> orders;
  final List<CatalogueItem> catalogue;
  final ValueChanged<String> onOpen;
  final bool expanded;
  final VoidCallback onExpand;
  @override
  Widget build(BuildContext context) {
    final l = _Look(context);
    final sold = orders.where((o) => !_gone.contains(o['status'])).toList();
    final takings = sold.fold<int>(
      0,
      (s, o) => s + ((o['vendor_payable_minor'] as num?)?.toInt() ?? 0),
    );
    String clock(DateTime t) {
      final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
      return '$h:${t.minute.toString().padLeft(2, '0')}';
    }

    final shown = expanded ? orders : orders.take(5).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        V2GroupTitle(
          label,
          note: runtime.balancesVisible
              ? homeNaira(takings)
              : '${sold.length} order${sold.length == 1 ? '' : 's'}',
        ),
        Container(
          decoration: l.box(),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                for (var i = 0; i < shown.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: l.line,
                    ),
                  InkWell(
                    onTap: () => onOpen(shown[i]['vendor_order_id'].toString()),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 11, 16, 11),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 46,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _at(shown[i]) == null
                                      ? ''
                                      : clock(_at(shown[i])!),
                                  style: l.text(14, weight: FontWeight.w600),
                                ),
                                Text(
                                  _at(shown[i]) == null
                                      ? ''
                                      : (_at(shown[i])!.hour < 12
                                            ? 'am'
                                            : 'pm'),
                                  style: l.text(11.5, color: l.muted),
                                ),
                              ],
                            ),
                          ),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: SizedBox.square(
                              dimension: 38,
                              child: ColoredBox(
                                color: l.tint,
                                child: _photo(
                                  context,
                                  runtime,
                                  shown[i],
                                  catalogue,
                                  16,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _dishes(shown[i]).$1 +
                                      ((shown[i]['lines'] as List? ?? const [])
                                                  .length >
                                              1
                                          ? ' +${(shown[i]['lines'] as List).length - 1}'
                                          : ''),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: l.text(14.5, weight: FontWeight.w600),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  [
                                    if ((shown[i]['customer_first_name'] ?? '')
                                        .toString()
                                        .isNotEmpty)
                                      shown[i]['customer_first_name'],
                                    _number(shown[i]),
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: l.text(12.5, color: l.muted),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                homeNaira(shown[i]['vendor_payable_minor']),
                                style: l
                                    .text(14.5, weight: FontWeight.w700)
                                    .copyWith(
                                      decoration:
                                          _gone.contains(shown[i]['status'])
                                          ? TextDecoration.lineThrough
                                          : null,
                                      color: _gone.contains(shown[i]['status'])
                                          ? l.muted
                                          : null,
                                    ),
                              ),
                              if (_gone.contains(shown[i]['status']))
                                Text(
                                  'Cancelled',
                                  style: l.text(
                                    12,
                                    weight: FontWeight.w600,
                                    color: l.red,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (!expanded && orders.length > 5) ...[
                  Divider(height: 1, color: l.line),
                  InkWell(
                    onTap: onExpand,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      child: Center(
                        child: Text(
                          'Show all ${orders.length}',
                          style: l.text(
                            14,
                            weight: FontWeight.w600,
                            color: l.green,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
