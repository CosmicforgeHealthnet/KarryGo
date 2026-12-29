import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/branch_settings_screen.dart';
import '../../settings/ui/settings_design.dart';

/// "₦3,600" from minor units: naira only, no kobo, no currency code.
/// An order's amount, or nothing when this person only prepares orders and
/// the server hid the money.
String orderAmount(Map<String, dynamic> order) => order['prices_hidden'] == true
    ? ''
    : homeNaira(order['vendor_payable_minor']);

String homeNaira(Object? minor) {
  if (minor is! int) return '₦0';
  final whole = (minor.abs() ~/ 100).toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
    (m) => '${m[1]},',
  );
  return '${minor < 0 ? '-' : ''}₦$whole';
}

/// One card style for the whole home screen: white, soft border, 20px.
BoxDecoration homeCard(BuildContext context) => BoxDecoration(
  color: Colors.white.forSurface(context),
  borderRadius: BorderRadius.circular(20),
  border: Border.all(color: const Color(0xFFE4E9EC).forOutline(context)),
);

/// A section title with an optional "See all" on the same line.
class HomeSectionTitle extends StatelessWidget {
  const HomeSectionTitle(this.title, {super.key, this.onSeeAll});
  final String title;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 26, bottom: 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
        ),
        if (onSeeAll != null)
          GestureDetector(
            onTap: onSeeAll,
            child: Text(
              'See all',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: KarryamColors.tealInk.forInk(context),
              ),
            ),
          ),
      ],
    ),
  );
}

/// "Good morning" over the business name, and the branch to switch.
class HomeGreeting extends StatelessWidget {
  const HomeGreeting({
    super.key,
    required this.business,
    this.branch,
    this.onSwitchBranch,
  });
  final String business;
  final String? branch;
  final VoidCallback? onSwitchBranch;

  @override
  Widget build(BuildContext context) {
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? 'Good morning'
        : hour < 17
        ? 'Good afternoon'
        : 'Good evening';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          greeting,
          style: TextStyle(fontSize: 14, color: settingsMuted(context)),
        ),
        const SizedBox(height: 2),
        Text(
          business,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            letterSpacing: -.5,
          ),
        ),
        if (branch != null)
          InkWell(
            onTap: onSwitchBranch,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      branch!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: settingsMuted(context),
                      ),
                    ),
                  ),
                  if (onSwitchBranch != null)
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: settingsMuted(context),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// The branch's "taking orders" switch: the one thing a vendor must know.
class HomeOpenSwitch extends StatefulWidget {
  const HomeOpenSwitch({
    super.key,
    required this.runtime,
    required this.branch,
  });
  final VendorRuntime runtime;
  final JsonObject branch;

  @override
  State<HomeOpenSwitch> createState() => _HomeOpenSwitchState();
}

class _HomeOpenSwitchState extends State<HomeOpenSwitch> {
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
  void didUpdateWidget(covariant HomeOpenSwitch old) {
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
      final response = await c.read(_path, parameters: c.params(widget.branch));
      if (mounted) {
        setState(() => _record = response.data == null ? {} : response.object);
      }
    } catch (_) {
      if (mounted) setState(() => _record = {});
    }
  }

  Future<void> _toggle(bool open) async {
    final record = _record;
    if (record == null || _saving || !c.allowed('PUT', _path)) return;
    setState(() => _saving = true);
    final saved = await c.mutate('PUT', _path, {
      'schema_version': 1,
      'accepting_new_orders': open,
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
    final record = _record;
    // No saved setting means the branch takes orders by default.
    final open =
        record != null &&
        (record.isEmpty || record['accepting_new_orders'] == true);
    final color = open ? KarryamColors.tealInk : const Color(0xFF986013);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      decoration: homeCard(context),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: record == null
                  ? const Color(0xFFB8C3C7)
                  : color.forInk(context),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  record == null
                      ? 'Checking…'
                      : open
                      ? 'Open · taking orders'
                      : 'Paused · not taking orders',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  open
                      ? 'Customers can order from you now'
                      : 'Turn on when you are ready for orders',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: settingsMuted(context),
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: open,
            activeTrackColor: KarryamColors.teal.forInk(context),
            onChanged: record == null || _saving ? null : _toggle,
          ),
        ],
      ),
    );
  }
}

/// Orders today, sales today and the store rating, side by side.
class HomeTodayStats extends StatefulWidget {
  const HomeTodayStats({
    super.key,
    required this.runtime,
    required this.orders,
    required this.branchId,
    this.onReviews,
  });
  final VendorRuntime runtime;
  final List<JsonObject> orders;
  final String? branchId;
  final VoidCallback? onReviews;

  @override
  State<HomeTodayStats> createState() => _HomeTodayStatsState();
}

class _HomeTodayStatsState extends State<HomeTodayStats> {
  ({double average, int count})? _rating;

  @override
  void initState() {
    super.initState();
    unawaited(_loadRating());
  }

  @override
  void didUpdateWidget(covariant HomeTodayStats old) {
    super.didUpdateWidget(old);
    if (old.branchId != widget.branchId) unawaited(_loadRating());
  }

  Future<void> _loadRating() async {
    final branch = widget.branchId;
    if (branch == null) return;
    try {
      final data = (await widget.runtime.backend.ordersApi.request(
        'GET',
        '/api/v1/vendor/commerce/orders/reviews',
        query: {'branch_id': branch, 'limit': '1'},
      )).object;
      final summary = jsonObject(data['summary'] ?? {});
      if (mounted) {
        setState(
          () => _rating = (
            average: (summary['average'] as num?)?.toDouble() ?? 0,
            count: (summary['count'] as num?)?.toInt() ?? 0,
          ),
        );
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = widget.orders.where((o) {
      final at = DateTime.tryParse(
        o['created_at']?.toString() ?? '',
      )?.toLocal();
      return at != null &&
          at.year == now.year &&
          at.month == now.month &&
          at.day == now.day &&
          !const {'CANCELLED', 'REJECTED'}.contains(o['status']);
    }).toList();
    final sales = today.fold<int>(
      0,
      (sum, o) => sum + ((o['vendor_payable_minor'] as num?)?.toInt() ?? 0),
    );
    final rating = _rating;
    return Container(
      decoration: homeCard(context),
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: IntrinsicHeight(
        child: Row(
          children: [
            _stat(context, '${today.length}', 'Orders today'),
            _divider(context),
            _stat(context, homeNaira(sales), 'Sales today'),
            _divider(context),
            _stat(
              context,
              rating == null || rating.count == 0
                  ? 'New'
                  : '★ ${rating.average.toStringAsFixed(1)}',
              rating == null || rating.count == 0
                  ? 'No ratings yet'
                  : '${rating.count} rating${rating.count == 1 ? '' : 's'}',
              onTap: widget.onReviews,
            ),
          ],
        ),
      ),
    );
  }

  Widget _divider(BuildContext context) => VerticalDivider(
    width: 1,
    color: const Color(0xFFEDF1F2).forOutline(context),
  );

  Widget _stat(
    BuildContext context,
    String value,
    String label, {
    VoidCallback? onTap,
  }) => Expanded(
    child: InkWell(
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -.3,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: TextStyle(fontSize: 12, color: settingsMuted(context)),
          ),
        ],
      ),
    ),
  );
}

/// The balance, what is on the way, and one clear Withdraw action.
class HomeMoneyCard extends StatelessWidget {
  const HomeMoneyCard({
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
    final hidden = '₦ • • • •';
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFF0B3B4A).forSurface(context),
            const Color(0xFF0E5A5A).forSurface(context),
          ],
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Your balance',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.white.withValues(alpha: .8),
                      ),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: onToggleVisibility,
                      child: Icon(
                        visible
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 16,
                        color: Colors.white.withValues(alpha: .8),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  visible ? homeNaira(availableMinor) : hidden,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.6,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  visible
                      ? '${homeNaira(pendingMinor)} on the way · paid after delivery'
                      : 'More on the way after delivery',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Colors.white.withValues(alpha: .75),
                  ),
                ),
              ],
            ),
          ),
          FilledButton(
            onPressed: onWithdraw,
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFF0B3B4A),
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 16),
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
    );
  }
}

/// The live queue: counts with coloured dots, or one calm line when empty.
class HomeQueue extends StatelessWidget {
  const HomeQueue({
    super.key,
    required this.counts,
    required this.onSelect,
    this.scheduled = 0,
  });
  final List<int> counts;
  final ValueChanged<int> onSelect;
  final int scheduled;

  static const _labels = ['New', 'Preparing', 'Ready'];
  static const _colors = [
    Color(0xFF2457A6),
    Color(0xFF986013),
    KarryamColors.tealInk,
  ];

  @override
  Widget build(BuildContext context) {
    final empty = counts.every((n) => n == 0);
    return Container(
      decoration: homeCard(context),
      child: Column(
        children: [
          if (empty)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
              child: Row(
                children: [
                  Icon(
                    Icons.notifications_active_outlined,
                    color: settingsMuted(context),
                    size: 22,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'No orders right now. New orders will ring here.',
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        color: settingsMuted(context),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            IntrinsicHeight(
              child: Row(
                children: [
                  for (var i = 0; i < 3; i++) ...[
                    if (i > 0)
                      VerticalDivider(
                        width: 1,
                        color: const Color(0xFFEDF1F2).forOutline(context),
                      ),
                    Expanded(
                      child: InkWell(
                        onTap: () => onSelect(i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Column(
                            children: [
                              Text(
                                '${counts[i]}',
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: _colors[i].forInk(context),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _labels[i],
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: settingsMuted(context),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (scheduled > 0) ...[
            Divider(
              height: 1,
              color: const Color(0xFFEDF1F2).forOutline(context),
            ),
            InkWell(
              onTap: () => onSelect(3),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.event_outlined,
                      size: 18,
                      color: settingsMuted(context),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '$scheduled scheduled for later',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: settingsMuted(context),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
