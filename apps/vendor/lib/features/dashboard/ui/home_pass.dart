import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter/material.dart';

import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../media/ui/vendor_media_screen.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/branch_settings_screen.dart';
import '../state/catalogue_entries.dart';
import 'dashboard_format.dart';
import 'home_sections.dart' show homeNaira;

/// The vendor home is laid out like a restaurant's pass: the sign over the
/// door, the day so far, the tickets on the rail, the till, the guest book
/// and the dish everyone is ordering.

// A warm paper palette; every colour adapts to dark mode at the call site.
const _paper = Color(0xFFF6F2EA);
const _card = Color(0xFFFFFDF8);
const _ink = Color(0xFF1E1B16);
const _soft = Color(0xFF7A7268);
const _rule = Color(0xFFE6DED0);
const _teal = Color(0xFF0E8C7A);
const _tomato = Color(0xFFD5473A);
const _amber = Color(0xFFC4841A);
const _leaf = Color(0xFF2F8A55);

Color passPaper(BuildContext context) => _paper.forSurface(context);

/// Ambient motion (the breathing light, the ticking clocks) stays still for
/// people who ask the phone to reduce motion, and under automated tests.
final bool _underTest =
    !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
bool _calm(BuildContext context) =>
    _underTest || MediaQuery.disableAnimationsOf(context);

TextStyle _serif(BuildContext context, double size, {Color? color}) =>
    TextStyle(
      fontFamily: 'DMSerif',
      fontSize: size,
      height: 1.1,
      letterSpacing: -.2,
      color: (color ?? _ink).forInk(context),
    );

TextStyle _mono(BuildContext context, double size, {Color? color}) => TextStyle(
  fontFamily: 'PlexMono',
  fontWeight: FontWeight.w500,
  fontSize: size,
  letterSpacing: .4,
  color: (color ?? _soft).forInk(context),
);

TextStyle _sans(
  BuildContext context,
  double size, {
  Color? color,
  FontWeight weight = FontWeight.w400,
}) => TextStyle(
  fontSize: size,
  height: 1.35,
  fontWeight: weight,
  color: (color ?? _ink).forInk(context),
);

DateTime? _at(JsonObject order) =>
    DateTime.tryParse(order['created_at']?.toString() ?? '')?.toLocal();

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

const _gone = {'CANCELLED', 'REJECTED'};

// ─────────────────────────────── The sign ───────────────────────────────

/// Business name over the door, the date, and whether the doors are open.
class PassSign extends StatelessWidget {
  const PassSign({
    super.key,
    required this.runtime,
    required this.business,
    this.branch,
    this.onSwitchBranch,
  });
  final VendorRuntime runtime;
  final String business;
  final JsonObject? branch;
  final VoidCallback? onSwitchBranch;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    const days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
    const months = [
      'JAN',
      'FEB',
      'MAR',
      'APR',
      'MAY',
      'JUN',
      'JUL',
      'AUG',
      'SEP',
      'OCT',
      'NOV',
      'DEC',
    ];
    final service = now.hour < 11
        ? 'BREAKFAST'
        : now.hour < 16
        ? 'LUNCH SERVICE'
        : 'DINNER SERVICE';
    final branchName = branch?['display_name']?.toString();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${days[now.weekday - 1]} ${now.day} ${months[now.month - 1]}  ·  $service',
          style: _mono(context, 11.5),
        ),
        const SizedBox(height: 10),
        Text(business, style: _serif(context, 34)),
        if (branchName != null)
          GestureDetector(
            onTap: onSwitchBranch,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      branchName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _sans(context, 14.5, color: _soft),
                    ),
                  ),
                  if (onSwitchBranch != null)
                    Icon(
                      Icons.unfold_more_rounded,
                      size: 18,
                      color: _soft.forInk(context),
                    ),
                ],
              ),
            ),
          ),
        if (branch != null) ...[
          const SizedBox(height: 16),
          _OpenSign(runtime: runtime, branch: branch!),
        ],
      ],
    );
  }
}

/// "Open for orders" with a breathing light, or "Closed to new orders".
class _OpenSign extends StatefulWidget {
  const _OpenSign({required this.runtime, required this.branch});
  final VendorRuntime runtime;
  final JsonObject branch;

  @override
  State<_OpenSign> createState() => _OpenSignState();
}

class _OpenSignState extends State<_OpenSign>
    with SingleTickerProviderStateMixin {
  late final c = SettingsController(
    widget.runtime.backend,
    SettingsKind.branches,
  );
  late final _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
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
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_calm(context)) {
      _breath.stop();
    } else if (!_breath.isAnimating) {
      _breath.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant _OpenSign old) {
    super.didUpdateWidget(old);
    if (old.branch['id'] != widget.branch['id']) unawaited(_load());
  }

  @override
  void dispose() {
    _breath.dispose();
    c.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await c.load();
      final response = await c.read(_path, parameters: c.params(widget.branch));
      if (mounted) {
        setState(() => _record = response.data == null ? {} : response.object);
      }
    } catch (_) {
      if (mounted) setState(() => _record = {});
    }
  }

  bool get _open =>
      _record != null &&
      (_record!.isEmpty || _record!['accepting_new_orders'] == true);

  Future<void> _toggle() async {
    final record = _record;
    if (record == null || _saving || !c.allowed('PUT', _path)) return;
    final next = !_open;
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
        SnackBar(
          content: Text(c.feedback ?? c.error ?? 'Not changed. Try again.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final known = _record != null;
    final open = _open;
    final tone = !known
        ? _soft
        : open
        ? _leaf
        : _amber;
    return Semantics(
      button: true,
      toggled: open,
      label: open ? 'Open for orders' : 'Closed to new orders',
      child: GestureDetector(
        onTap: known && !_saving ? _toggle : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          decoration: BoxDecoration(
            color: tone.withValues(alpha: .09).forSurface(context),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: tone.withValues(alpha: .28)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 18,
                child: AnimatedBuilder(
                  animation: _breath,
                  builder: (context, _) => Stack(
                    alignment: Alignment.center,
                    children: [
                      if (open)
                        Container(
                          width: 10 + 8 * _breath.value,
                          height: 10 + 8 * _breath.value,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: tone.withValues(
                              alpha: .28 * (1 - _breath.value),
                            ),
                          ),
                        ),
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: tone.forInk(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  !known
                      ? 'Checking the door…'
                      : open
                      ? 'Open for orders'
                      : 'Closed to new orders',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _sans(
                    context,
                    14,
                    color: tone,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: _card.forSurface(context),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: _saving
                    ? const SizedBox.square(
                        dimension: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.6),
                      )
                    : Text(
                        open ? 'Close' : 'Open',
                        style: _sans(
                          context,
                          12.5,
                          color: _ink,
                          weight: FontWeight.w600,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ──────────────────────────── The day so far ────────────────────────────

/// One sentence a manager would say about today, and the takings beside it.
class PassDayStory extends StatelessWidget {
  const PassDayStory({super.key, required this.orders});
  final List<JsonObject> orders;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final yesterday = now.subtract(const Duration(days: 1));
    bool live(JsonObject o) => !_gone.contains(o['status']);
    final today = orders.where((o) {
      final at = _at(o);
      return at != null && _sameDay(at, now) && live(o);
    }).toList();
    // Yesterday up to this time of day, so the comparison is fair.
    final before = orders.where((o) {
      final at = _at(o);
      return at != null &&
          _sameDay(at, yesterday) &&
          at.hour * 60 + at.minute <= now.hour * 60 + now.minute &&
          live(o);
    }).toList();
    int takings(List<JsonObject> list) => list.fold(
      0,
      (sum, o) => sum + ((o['vendor_payable_minor'] as num?)?.toInt() ?? 0),
    );
    final sales = takings(today), past = takings(before);

    final byHour = <int, int>{};
    for (final o in today) {
      byHour.update(_at(o)!.hour, (n) => n + 1, ifAbsent: () => 1);
    }
    final rush = byHour.entries.isEmpty
        ? null
        : byHour.entries.reduce((a, b) => b.value > a.value ? b : a);
    String clock(int h) =>
        '${h % 12 == 0 ? 12 : h % 12} ${h < 12 ? 'AM' : 'PM'}';

    final headline = today.isEmpty
        ? (now.hour < 11
              ? 'A quiet start to the day.'
              : 'No orders in yet today.')
        : rush != null && rush.value >= 3
        ? 'Busiest around ${clock(rush.key)}.'
        : today.length > before.length + 2
        ? 'Busier than yesterday.'
        : before.length > today.length + 2
        ? 'Slower than yesterday.'
        : today.length == 1
        ? 'First order of the day is in.'
        : '${today.length} orders so far today.';
    final diff = sales - past;
    final versus = past == 0 && sales == 0
        ? 'Nothing taken yet'
        : diff == 0
        ? 'level with yesterday'
        : diff > 0
        ? '${homeNaira(diff)} ahead of yesterday'
        : '${homeNaira(-diff)} behind yesterday';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(headline, style: _serif(context, 24)),
        const SizedBox(height: 6),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '${today.length} order${today.length == 1 ? '' : 's'}',
                style: _sans(context, 14.5, weight: FontWeight.w600),
              ),
              TextSpan(
                text: '  ·  ${homeNaira(sales)} taken  ·  $versus',
                style: _sans(context, 14.5, color: _soft),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ──────────────────────────── The ticket rail ────────────────────────────

/// Live orders hanging on the pass, each with its clock running.
class PassTicketRail extends StatefulWidget {
  const PassTicketRail({
    super.key,
    required this.orders,
    required this.onOpen,
    required this.onSeeAll,
  });
  final List<JsonObject> orders;
  final ValueChanged<JsonObject> onOpen;
  final VoidCallback onSeeAll;

  @override
  State<PassTicketRail> createState() => _PassTicketRailState();
}

class _PassTicketRailState extends State<PassTicketRail> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    if (!_underTest) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && widget.orders.isNotEmpty) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tickets = widget.orders;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Flexible(
              child: Text(
                'On the pass',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _serif(context, 22),
              ),
            ),
            const SizedBox(width: 10),
            if (tickets.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text('${tickets.length}', style: _mono(context, 14)),
              ),
            const Spacer(),
            GestureDetector(
              onTap: widget.onSeeAll,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  'All orders',
                  style: _sans(
                    context,
                    14,
                    color: _teal,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 232,
          child: Stack(
            children: [
              // The rail the tickets hang from.
              Positioned(
                left: 0,
                right: 0,
                top: 7,
                child: Container(
                  height: 3,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(2),
                    gradient: LinearGradient(
                      colors: [
                        _ink.withValues(alpha: .10).forInk(context),
                        _ink.withValues(alpha: .22).forInk(context),
                        _ink.withValues(alpha: .10).forInk(context),
                      ],
                    ),
                  ),
                ),
              ),
              if (tickets.isEmpty)
                const _EmptyRail()
              else
                ListView.separated(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  itemCount: tickets.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (context, i) => _Ticket(
                    order: tickets[i],
                    index: i,
                    onTap: () => widget.onOpen(tickets[i]),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EmptyRail extends StatelessWidget {
  const _EmptyRail();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [for (var i = 0; i < 4; i++) _Clip(color: _rule)],
      ),
      const Spacer(),
      Text(
        'Quiet on the pass.',
        textAlign: TextAlign.center,
        style: _serif(
          context,
          22,
          color: _soft,
        ).copyWith(fontStyle: FontStyle.italic),
      ),
      const SizedBox(height: 6),
      Text(
        'New tickets clip on here the moment they arrive.',
        textAlign: TextAlign.center,
        style: _sans(context, 13.5, color: _soft),
      ),
      const Spacer(),
    ],
  );
}

class _Clip extends StatelessWidget {
  const _Clip({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 26,
    height: 16,
    decoration: BoxDecoration(
      color: color.forInk(context),
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(4),
        bottom: Radius.circular(7),
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: .10),
          blurRadius: 2,
          offset: const Offset(0, 1),
        ),
      ],
    ),
  );
}

/// One kitchen ticket: torn edge, typed number, the docket, its clock.
class _Ticket extends StatelessWidget {
  const _Ticket({
    required this.order,
    required this.index,
    required this.onTap,
  });
  final JsonObject order;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final status = order['status']?.toString() ?? '';
    final later = orderWaitingForSlot(order);
    final (tone, label) = later
        ? (_teal, 'LATER')
        : const {'PAID', 'SENT_TO_VENDOR', 'CREATED'}.contains(status)
        ? (_tomato, 'NEW')
        : const {'READY', 'READY_FOR_PICKUP'}.contains(status)
        ? (_leaf, 'READY')
        : (_amber, 'COOKING');
    final id = order['vendor_order_id']?.toString() ?? '';
    final number = id.length > 4
        ? id.substring(id.length - 4).toUpperCase()
        : id;
    final lines = (order['lines'] as List? ?? const [])
        .map(jsonObject)
        .toList();
    final at = _at(order);
    final elapsed = at == null ? Duration.zero : DateTime.now().difference(at);
    final clock = later && orderScheduledFor(order) != null
        ? scheduleTimeLabel(orderScheduledFor(order)!)
        : elapsed.inHours > 0
        ? '${elapsed.inHours}h ${(elapsed.inMinutes % 60).toString().padLeft(2, '0')}m'
        : '${elapsed.inMinutes.toString().padLeft(2, '0')}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}';
    // A slight, fixed tilt so the rail looks hung by hand, not stamped out.
    final tilt = (index.isEven ? 1 : -1) * (0.008 + (index % 3) * 0.004);

    return Semantics(
      button: true,
      label: 'Order $number, $label, ${lines.length} items',
      child: GestureDetector(
        onTap: onTap,
        child: Transform.rotate(
          angle: tilt,
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 172,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.topCenter,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: PhysicalShape(
                    clipper: const _TornEdge(),
                    color: _card.forSurface(context),
                    elevation: 3,
                    shadowColor: Colors.black.withValues(alpha: .25),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 18, 14, 22),
                      child: SizedBox(
                        height: 168,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '#$number',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: _mono(context, 16, color: _ink),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  label,
                                  style: _mono(context, 10.5, color: tone),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            const _Dashes(),
                            const SizedBox(height: 8),
                            for (final line in lines.take(3))
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  '${line['quantity'] ?? 1}× ${line['item_name'] ?? 'Item'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: _sans(context, 13.5),
                                ),
                              ),
                            if (lines.length > 3)
                              Text(
                                '+${lines.length - 3} more',
                                style: _sans(context, 12.5, color: _soft),
                              ),
                            if (lines.isEmpty)
                              Text(
                                'Tap to see the order',
                                style: _sans(context, 13, color: _soft),
                              ),
                            const Spacer(),
                            const _Dashes(),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Icon(
                                  later
                                      ? Icons.event_rounded
                                      : Icons.timer_outlined,
                                  size: 14,
                                  color: tone.forInk(context),
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    clock,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: _mono(context, 12, color: tone),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  homeNaira(order['vendor_payable_minor']),
                                  style: _sans(
                                    context,
                                    13,
                                    weight: FontWeight.w700,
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
                _Clip(color: tone),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Dashes extends StatelessWidget {
  const _Dashes();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Row(
      children: [
        for (var i = 0; i < (box.maxWidth / 7).floor(); i++)
          Container(
            width: 4,
            height: 1,
            margin: const EdgeInsets.only(right: 3),
            color: _rule.forInk(context),
          ),
      ],
    ),
  );
}

/// A paper edge torn in small teeth along the bottom.
class _TornEdge extends CustomClipper<Path> {
  const _TornEdge();

  @override
  Path getClip(Size size) {
    const tooth = 7.0, depth = 5.0;
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height - depth);
    var x = size.width;
    var down = true;
    while (x > 0) {
      x = math.max(0, x - tooth);
      path.lineTo(x, down ? size.height : size.height - depth);
      down = !down;
    }
    return path..close();
  }

  @override
  bool shouldReclip(_TornEdge oldClipper) => false;
}

// ─────────────────────────────── The till ───────────────────────────────

/// What the business can draw now and what is still on its way, as a slip.
class PassTill extends StatelessWidget {
  const PassTill({
    super.key,
    required this.availableMinor,
    required this.pendingMinor,
    required this.visible,
    this.onToggleVisibility,
    this.onWithdraw,
  });
  final Object? availableMinor, pendingMinor;
  final bool visible;
  final VoidCallback? onToggleVisibility, onWithdraw;

  @override
  Widget build(BuildContext context) {
    String money(Object? v) => visible ? homeNaira(v) : '₦ ••••';
    return PhysicalShape(
      clipper: const _TornEdge(),
      color: _card.forSurface(context),
      elevation: 2,
      shadowColor: Colors.black.withValues(alpha: .18),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 16, 26),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('THE TILL', style: _mono(context, 11.5)),
                const Spacer(),
                IconButton(
                  tooltip: visible ? 'Hide balances' : 'Show balances',
                  onPressed: onToggleVisibility,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    visible
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                    color: _soft.forInk(context),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(money(availableMinor), style: _serif(context, 42)),
            const SizedBox(height: 2),
            Text(
              'Ready to withdraw',
              style: _sans(context, 13.5, color: _soft),
            ),
            const SizedBox(height: 14),
            const _Dashes(),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: money(pendingMinor),
                          style: _sans(context, 14, weight: FontWeight.w700),
                        ),
                        TextSpan(
                          text: '  on its way after delivery',
                          style: _sans(context, 14, color: _soft),
                        ),
                      ],
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onWithdraw,
                  style: TextButton.styleFrom(
                    foregroundColor: _teal.forInk(context),
                    textStyle: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  child: const Text('Withdraw  →'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── The guest book ─────────────────────────────

/// The latest thing a customer said, in their words.
class PassGuestBook extends StatefulWidget {
  const PassGuestBook({
    super.key,
    required this.runtime,
    required this.branchId,
    this.onReadAll,
  });
  final VendorRuntime runtime;
  final String? branchId;
  final VoidCallback? onReadAll;

  @override
  State<PassGuestBook> createState() => _PassGuestBookState();
}

class _PassGuestBookState extends State<PassGuestBook> {
  JsonObject? _latest;
  double _average = 0;
  int _count = 0;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant PassGuestBook old) {
    super.didUpdateWidget(old);
    if (old.branchId != widget.branchId) unawaited(_load());
  }

  Future<void> _load() async {
    final branch = widget.branchId;
    if (branch == null) return;
    try {
      final data = (await widget.runtime.backend.ordersApi.request(
        'GET',
        '/api/v1/vendor/commerce/orders/reviews',
        query: {'branch_id': branch, 'limit': '10'},
      )).object;
      final summary = jsonObject(data['summary'] ?? {});
      final items = (data['items'] as List? ?? const []).map(jsonObject);
      if (!mounted) return;
      setState(() {
        _average = (summary['average'] as num?)?.toDouble() ?? 0;
        _count = (summary['count'] as num?)?.toInt() ?? 0;
        // Prefer a review with words; fall back to the latest rating.
        _latest =
            items
                .where(
                  (r) => r['comment']?.toString().trim().isNotEmpty == true,
                )
                .firstOrNull ??
            items.firstOrNull;
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    final review = _latest;
    final words = review == null
        ? null
        : review['comment']?.toString().trim().isNotEmpty == true
        ? review['comment'].toString().trim()
        : (review['tags'] as List? ?? const []).isNotEmpty
        ? (review['tags'] as List).join(' · ')
        : null;
    final stars = (review?['rating'] as num?)?.toInt() ?? 0;
    return GestureDetector(
      onTap: widget.onReadAll,
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
        decoration: BoxDecoration(
          color: _teal.withValues(alpha: .06).forSurface(context),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'THE GUEST BOOK',
                  style: _mono(context, 11.5, color: _teal),
                ),
                const Spacer(),
                if (_count > 0)
                  Text(
                    '★ ${_average.toStringAsFixed(1)}  ·  $_count guest${_count == 1 ? '' : 's'}',
                    style: _sans(context, 13, weight: FontWeight.w600),
                  ),
              ],
            ),
            Text(
              '“',
              style: _serif(context, 56, color: _teal.withValues(alpha: .35)),
            ),
            Transform.translate(
              offset: const Offset(0, -24),
              child: Text(
                review == null
                    ? 'Your first guest’s words will be written here.'
                    : words ?? 'Rated your food $stars out of 5.',
                style: _serif(
                  context,
                  21,
                  color: review == null ? _soft : _ink,
                ).copyWith(fontStyle: FontStyle.italic, height: 1.25),
              ),
            ),
            if (review != null)
              Transform.translate(
                offset: const Offset(0, -14),
                child: Row(
                  children: [
                    for (var i = 1; i <= 5; i++)
                      Icon(
                        i <= stars
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        size: 16,
                        color: const Color(0xFFE0A21B),
                      ),
                    const Spacer(),
                    Text(
                      'Read all  →',
                      style: _sans(
                        context,
                        13.5,
                        color: _teal,
                        weight: FontWeight.w600,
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

// ──────────────────────────── Dish of the week ────────────────────────────

/// What customers ordered most over the last seven days, with its photo.
class PassDishOfTheWeek extends StatelessWidget {
  const PassDishOfTheWeek({
    super.key,
    required this.runtime,
    required this.orders,
    required this.catalogue,
  });
  final VendorRuntime runtime;
  final List<JsonObject> orders;
  final List<CatalogueItem> catalogue;

  @override
  Widget build(BuildContext context) {
    final since = DateTime.now().subtract(const Duration(days: 7));
    final sold = <String, int>{};
    for (final o in orders) {
      final at = _at(o);
      if (at == null || at.isBefore(since) || _gone.contains(o['status'])) {
        continue;
      }
      for (final line in (o['lines'] as List? ?? const []).map(jsonObject)) {
        final name = line['item_name']?.toString().trim() ?? '';
        if (name.isEmpty) continue;
        sold.update(
          name,
          (n) => n + ((line['quantity'] as num?)?.toInt() ?? 1),
          ifAbsent: () => (line['quantity'] as num?)?.toInt() ?? 1,
        );
      }
    }
    if (sold.isEmpty) return const SizedBox.shrink();
    final top = sold.entries.reduce((a, b) => b.value > a.value ? b : a);
    final item = catalogue
        .where((e) => e.name.trim().toLowerCase() == top.key.toLowerCase())
        .firstOrNull;
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: SizedBox.square(
            dimension: 104,
            child: item?.mediaRef != null
                ? MediaPreview(
                    runtime: runtime,
                    targetType: item!.mediaTarget,
                    targetRef: item.id,
                    ref: item.mediaRef!,
                  )
                : Container(
                    color: _amber.withValues(alpha: .14).forSurface(context),
                    alignment: Alignment.center,
                    child: Text(
                      top.key.characters.first.toUpperCase(),
                      style: _serif(context, 44, color: _amber),
                    ),
                  ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'DISH OF THE WEEK',
                style: _mono(context, 11.5, color: _amber),
              ),
              const SizedBox(height: 6),
              Text(
                top.key,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: _serif(context, 23),
              ),
              const SizedBox(height: 4),
              Text(
                '${top.value} sold in the last 7 days',
                style: _sans(context, 13.5, color: _soft),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A thin printed rule between sections of the pass.
class PassRule extends StatelessWidget {
  const PassRule({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 26),
    child: Container(height: 1, color: _rule.forInk(context)),
  );
}
