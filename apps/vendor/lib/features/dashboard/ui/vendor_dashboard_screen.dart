import 'package:karryam_chat/karryam_chat.dart';
import '../../orders/ui/reviews_screen.dart';
import '../../catalogue/state/catalogue_controller.dart';
import '../../orders/ui/order_feedback_dialog.dart';
import '../../../core/ui/premium_loading.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/settings_design.dart';
import '../../settings/ui/settings_screen.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../onboarding/ui/business_onboarding_screen.dart';
import '../../onboarding/ui/setup_design.dart';
import '../state/dashboard_controller.dart';
import 'dashboard_catalogue_banner.dart';
import 'home_v2.dart';
import '../../orders/ui/order_detail_screen.dart';
import '../../orders/ui/order_design.dart';
import 'dashboard_empty_state.dart';
import 'dashboard_format.dart';
export 'dashboard_format.dart';
import '../../catalogue/ui/catalogue_screen.dart';
import '../../catalogue/ui/shop_product_form.dart';
import '../state/catalogue_entries.dart';
import 'catalogue_overview.dart';
import '../../catalogue/state/catalogue_resource.dart';
import '../../finance/state/finance_workspace_controller.dart';
import '../../finance/state/withdrawal_attempt_store.dart';
import '../../finance/ui/finance_panel.dart';

class VendorDashboardScreen extends StatefulWidget {
  const VendorDashboardScreen({
    super.key,
    required this.runtime,
    required this.onSettings,
  });
  final VendorRuntime runtime;
  final VoidCallback onSettings;
  @override
  State<VendorDashboardScreen> createState() => _VendorDashboardScreenState();
}

class _VendorDashboardScreenState extends State<VendorDashboardScreen>
    with SingleTickerProviderStateMixin {
  late final c = DashboardController(widget.runtime.backend);
  late final finance = FinanceWorkspaceController(
    widget.runtime.backend,
    attempts: widget.runtime.mode == VendorDataMode.mock
        ? MemoryWithdrawalAttemptStore()
        : SecureWithdrawalAttemptStore(
            Uri.parse(widget.runtime.liveOrigin).origin,
            widget.runtime.backend.scope.vendorId!,
          ),
  );
  late final _tabMotion = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 220),
  );
  int _tab = 0;
  String _filter = 'All';
  String _catalogueType = 'Food';
  @override
  void initState() {
    super.initState();
    unawaited(c.load());
  }

  @override
  void dispose() {
    _tabMotion.dispose();
    c.dispose();
    finance.dispose();
    super.dispose();
  }

  void _select(int tab) {
    if (_tab == tab) return;
    setState(() => _tab = tab);
    if (MediaQuery.disableAnimationsOf(context)) {
      _tabMotion.value = 1;
    } else {
      _tabMotion.forward(from: 0);
    }
    if (tab == 3 && !finance.initialized) unawaited(finance.initialize());
    if (tab == 2 && !c.catalogueLoaded) unawaited(c.loadCatalogue());
  }

  Future<void> _refresh() async {
    await c.load();
    if (_tab == 2) await c.loadCatalogue();
  }

  Future<void> _branches() async {
    final id = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: KarryamColors.canvas.forSurface(context),
      isScrollControlled: true,
      builder: (_) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .7,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          children: [
            const Text(
              'Choose a branch',
              style: TextStyle(
                fontSize: 28,
                letterSpacing: -1,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            const Text('View orders and stock for this branch.'),
            const SizedBox(height: 18),
            for (final branch in c.branches)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.storefront_outlined),
                title: Text(branch['display_name'].toString()),
                subtitle: Text(dashboardLabel(branch['status'])),
                trailing: branch['id'] == c.branchId
                    ? Icon(
                        Icons.check_circle_rounded,
                        color: KarryamColors.tealInk.forInk(context),
                      )
                    : null,
                onTap: () => Navigator.pop(context, branch['id']),
              ),
          ],
        ),
      ),
    );
    if (id != null && mounted) {
      await c.selectBranch(id);
      if (_tab == 2) await c.loadCatalogue();
    }
  }

  Future<void> _setup() async {
    await Navigator.push(
      context,
      setupRoute<void>(
        BusinessOnboardingScreen(
          runtime: widget.runtime,
          onSettings: widget.onSettings,
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _signOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Sign out of Karryam?'),
        content: const Text('You can sign back in whenever you need to.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Stay here'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Sign out',
              style: TextStyle(color: KarryamColors.error.forInk(context)),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) await widget.runtime.signOut();
  }

  Widget _withCalls(Widget child) {
    final hub = widget.runtime.chat, rider = widget.runtime.riderChat;
    if (rider != null) child = IncomingCallListener(hub: rider, child: child);
    return hub == null ? child : IncomingCallListener(hub: hub, child: child);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([c, widget.runtime]),
    builder: (context, _) => _withCalls(
      Scaffold(
        backgroundColor: KarryamColors.canvas.forSurface(context),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 14, 14, 8),
                    child: Row(
                      children: [
                        V2BusinessAvatar(_businessName),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _businessName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -.3,
                                ),
                              ),
                              if (c.branch != null)
                                InkWell(
                                  onTap: c.branches.length > 1
                                      ? _branches
                                      : null,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.location_on_rounded,
                                        size: 17,
                                        color: KarryamColors.teal.forInk(
                                          context,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          _branchShort,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            color: KarryamColors.indigo.forInk(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (c.branches.length > 1)
                                        Icon(
                                          Icons.keyboard_arrow_down_rounded,
                                          size: 20,
                                          color: KarryamColors.teal.forInk(
                                            context,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (widget.runtime.chat case final hub?)
                          Container(
                            margin: const EdgeInsets.only(right: 8),
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFFEFF3F6,
                              ).forSurface(context),
                              shape: BoxShape.circle,
                            ),
                            child: ChatHeaderButton(hub: hub),
                          ),
                        Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF3F6).forSurface(context),
                            shape: BoxShape.circle,
                          ),
                          child: IconButton(
                            onPressed: _activity,
                            tooltip: 'Order activity',
                            icon: Icon(
                              Icons.notifications_none_rounded,
                              color: KarryamColors.tealInk.forInk(context),
                              size: 24,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: FadeTransition(
                      opacity: CurvedAnimation(
                        parent: _tabMotion,
                        curve: Curves.easeOut,
                      ),
                      child: IndexedStack(
                        index: _tab,
                        children: [
                          _page('home', _home()),
                          _page('orders', _orders()),
                          _page('catalogue', _catalogue()),
                          FinancePanel(
                            runtime: widget.runtime,
                            controller: finance,
                            onSetup: _setup,
                            onChanged: c.load,
                          ),
                          _page('more', _more()),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: Color(0xFFE0E6E1).forOutline(context)),
            ),
          ),
          child: NavigationBar(
            height: 76,
            elevation: 0,
            backgroundColor: Colors.white.forSurface(context),
            indicatorColor: Color(0xFFE0F8F1).forSurface(context),
            selectedIndex: _tab,
            onDestinationSelected: _select,
            labelTextStyle: WidgetStateProperty.resolveWith(
              (states) => TextStyle(
                fontSize: 11,
                fontWeight: states.contains(WidgetState.selected)
                    ? FontWeight.w700
                    : FontWeight.w400,
                color:
                    (states.contains(WidgetState.selected)
                            ? KarryamColors.tealInk
                            : const Color(0xFF76858A))
                        .forInk(context),
              ),
            ),
            destinations: [
              NavigationDestination(
                icon: Icon(
                  Icons.home_outlined,
                  color: Color(0xFF76858A).forInk(context),
                ),
                selectedIcon: Icon(
                  Icons.home_rounded,
                  color: KarryamColors.tealInk.forInk(context),
                ),
                label: 'Home',
              ),
              NavigationDestination(
                icon: Icon(
                  Icons.receipt_long_outlined,
                  color: Color(0xFF76858A).forInk(context),
                ),
                selectedIcon: Icon(
                  Icons.receipt_long_rounded,
                  color: KarryamColors.tealInk.forInk(context),
                ),
                label: 'Orders',
              ),
              NavigationDestination(
                icon: Icon(
                  c.food
                      ? Icons.restaurant_menu_outlined
                      : Icons.storefront_outlined,
                  color: Color(0xFF76858A).forInk(context),
                ),
                selectedIcon: Icon(
                  c.food ? Icons.restaurant_menu_rounded : Icons.storefront,
                  color: KarryamColors.tealInk.forInk(context),
                ),
                label: c.food ? 'Menu' : 'Products',
              ),
              NavigationDestination(
                icon: Icon(
                  Icons.payments_outlined,
                  color: Color(0xFF76858A).forInk(context),
                ),
                selectedIcon: Icon(
                  Icons.payments_rounded,
                  color: KarryamColors.tealInk.forInk(context),
                ),
                label: 'Earnings',
              ),
              NavigationDestination(
                icon: Icon(
                  Icons.more_horiz_rounded,
                  color: Color(0xFF76858A).forInk(context),
                ),
                selectedIcon: Icon(
                  Icons.more_horiz_rounded,
                  color: KarryamColors.tealInk.forInk(context),
                ),
                label: 'More',
              ),
            ],
          ),
        ),
      ),
    ),
  );
  Widget _page(String key, List<Widget> children) => RefreshIndicator(
    onRefresh: _refresh,
    color: KarryamColors.tealInk.forInk(context),
    child: ListView(
      key: PageStorageKey(key),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 24),
      children: children,
    ),
  );
  Widget _heading(String title, String caption) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 30,
            height: 1.08,
            letterSpacing: -1.7,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          caption,
          style: TextStyle(
            color: KarryamColors.indigo.forInk(context),
            height: 1.6,
          ),
        ),
      ],
    ),
  );
  Widget _notice(
    String title,
    String text,
    IconData icon, {
    bool error = false,
    VoidCallback? retry,
    String? action,
    EmptyStory? story,
  }) => DashboardEmptyState(
    title: title,
    message: text,
    story: story ?? (error ? EmptyStory.unavailable : EmptyStory.orders),
    action: action ?? 'Try again',
    onAction: retry,
  );
  Widget _resource(String key, Widget content) {
    if (c.loading) return const _LoadingBlock();
    if (c.errors[key] != null) {
      return _notice(
        c.restricted.contains(key)
            ? 'Access required'
            : 'Unable to load ${key == 'wallet' ? 'balance' : key}',
        c.errors[key]!,
        Icons.info_outline_rounded,
        error: true,
        retry: _refresh,
      );
    }
    return content;
  }

  String get _businessName =>
      c.business['trading_name']?.toString().isNotEmpty == true
      ? c.business['trading_name'].toString()
      : c.business['legal_name']?.toString().isNotEmpty == true
      ? c.business['legal_name'].toString()
      : 'Your business';

  void _openReviews() => orderPage<void>(
    context,
    ReviewsScreen(
      runtime: widget.runtime,
      branchId: c.branchId!,
      branchName: c.branch!['display_name']?.toString() ?? 'Your branch',
    ),
  );

  /// "Yaba" from "Karryam Test Kitchen - Yaba": the business name is already
  /// on the line above.
  String get _branchShort {
    final full = c.branch?['display_name']?.toString().trim() ?? '';
    final cut = full.lastIndexOf(' - ');
    return cut > 0 ? full.substring(cut + 3) : full;
  }

  List<Widget> _home() => c.loading
      ? const [PremiumSkeleton(detail: true, rows: 3)]
      : _homeContent();

  List<Widget> _homeContent() => [
    if ({
      'PENDING_VERIFICATION',
      'PENDING_REVIEW',
    }.contains(c.business['status']))
      Padding(
        padding: const EdgeInsets.only(bottom: 22),
        child: Material(
          color: Colors.white.forSurface(context),
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _setup,
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: const Color(
                    0xFFAE781E,
                  ).forOutline(context).withValues(alpha: .25),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: const Color(0xFFAE781E).withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Icon(
                      Icons.fact_check_outlined,
                      color: const Color(0xFFAE781E).forInk(context),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Business under review',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          'Prepare your catalogue while we review your business. Customer ordering becomes available after activation.',
                          style: TextStyle(
                            color: KarryamColors.gray.forInk(context),
                            height: 1.5,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Text(
                              'Track verification',
                              style: TextStyle(
                                color: KarryamColors.tealInk.forInk(context),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Icon(
                              Icons.arrow_forward_rounded,
                              size: 17,
                              color: KarryamColors.tealInk.forInk(context),
                            ),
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
    if (c.business['status'] == 'PAUSED')
      Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: SettingsLink(
          'Business paused',
          Icons.pause_circle_outline,
          color: Color(0xFF986013).forInk(context),
          subtitle: 'Open your profile to resume.',
          onTap: () async {
            await Navigator.push(
              context,
              setupRoute<void>(
                SettingsCollectionScreen(
                  runtime: widget.runtime,
                  kind: SettingsKind.profile,
                ),
              ),
            );
            await c.load();
          },
        ),
      ),
    if (c.errors['business'] != null)
      _notice(
        'Business unavailable',
        c.errors['business']!,
        story: c.restricted.contains('business')
            ? EmptyStory.restricted
            : EmptyStory.unavailable,
        Icons.info_outline,
        error: true,
        retry: _refresh,
      ),
    if (c.errors['branches'] != null)
      _notice(
        'Branches unavailable',
        c.errors['branches']!,
        story: c.restricted.contains('branches')
            ? EmptyStory.restricted
            : EmptyStory.unavailable,
        Icons.info_outline,
        error: true,
        retry: _refresh,
      ),
    if (c.branch != null)
      V2OpenCard(runtime: widget.runtime, branch: c.branch!),
    // New orders first: the one thing a vendor must never miss.
    V2Title(
      'New orders',
      count: _new.length,
      onViewAll: _new.length > 3 ? () => _ordersTab('Incoming') : null,
    ),
    _resource(
      'orders',
      _new.isEmpty
          ? const V2NoLiveOrders()
          : Column(
              children: [
                for (final order in _new.take(3))
                  V2NewOrder(
                    order: order,
                    onOpen: () =>
                        _orderDetails(order['vendor_order_id'].toString()),
                    onAccept: () => _orderDetails(
                      order['vendor_order_id'].toString(),
                      start: 'accept',
                    ),
                    onDecline: () => _orderDetails(
                      order['vendor_order_id'].toString(),
                      start: 'reject',
                    ),
                  ),
              ],
            ),
    ),
    if (_working.isNotEmpty) ...[
      V2Title(
        'In progress',
        count: _working.length,
        onViewAll: _working.length > 4 ? () => _ordersTab('All') : null,
      ),
      for (final order in _working.take(4))
        V2LiveOrder(
          runtime: widget.runtime,
          order: order,
          catalogue: [...c.foodEntries, ...c.shopEntries],
          onOpen: () => _orderDetails(order['vendor_order_id'].toString()),
        ),
    ],
    const V2Title('Today'),
    V2Stats(
      runtime: widget.runtime,
      orders: c.orders,
      branchId: c.branchId,
      onRating: c.branch == null ? null : _openReviews,
    ),
    const SizedBox(height: 10),
    _resource(
      'wallet',
      V2Balance(
        availableMinor: c.wallet['available_kobo'],
        pendingMinor: c.wallet['pending_kobo'],
        visible: widget.runtime.balancesVisible,
        onToggle: widget.runtime.toggleBalances,
        onWithdraw: () => _select(3),
      ),
    ),
    if (_lowStock().isNotEmpty) ...[
      const SizedBox(height: 16),
      _runningLow(_lowStock()),
    ],
    if (_recent.isNotEmpty) ...[
      V2Title('Recent orders', onViewAll: () => _ordersTab('All')),
      for (final order in _recent.take(3))
        V2RecentOrder(
          runtime: widget.runtime,
          order: order,
          catalogue: [...c.foodEntries, ...c.shopEntries],
          onOpen: () => _orderDetails(order['vendor_order_id'].toString()),
        ),
    ],
    // Only while there is nothing to sell yet.
    if (!c.loading &&
        c.errors['capabilities'] == null &&
        (c.food || c.shop) &&
        (c.food ? c.foodEntries.isEmpty : c.shopEntries.isEmpty)) ...[
      const SizedBox(height: 18),
      DashboardCatalogueBanner(
        food: c.food,
        onTap: () => _catalogueWorkspace(
          c.food ? CatalogueKind.menus : CatalogueKind.products,
        ),
      ),
    ],
    const SizedBox(height: 32),
  ];

  void _ordersTab(String filter) {
    _filter = filter;
    _select(1);
  }

  /// Orders waiting for the vendor to accept or decline.
  List<JsonObject> get _new => c.orders
      .where((o) => DashboardController.incoming.contains(o['status']))
      .toList();

  /// Accepted orders still being worked or waiting for the rider.
  List<JsonObject> get _working => c.orders
      .where(
        (o) =>
            DashboardController.working.contains(o['status']) ||
            DashboardController.ready.contains(o['status']),
      )
      .toList();

  /// Orders that are finished one way or another.
  List<JsonObject> get _recent => c.orders
      .where(
        (o) =>
            !DashboardController.incoming.contains(o['status']) &&
            !DashboardController.working.contains(o['status']) &&
            !DashboardController.ready.contains(o['status']),
      )
      .toList();

  /// Counted products at five or fewer, most urgent first. A product the
  /// vendor marked sold out themselves is their choice, not an alert.
  List<CatalogueItem> _lowStock() =>
      c.shopEntries
          .where(
            (e) =>
                (e.tone == EntryTone.low || e.tone == EntryTone.out) &&
                e.status != 'Sold out',
          )
          .toList()
        ..sort(
          (a, b) => a.tone == b.tone ? 0 : (a.tone == EntryTone.out ? -1 : 1),
        );

  Widget _runningLow(List<CatalogueItem> items) {
    const amber = Color(0xFFB27318);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Material(
        color: Colors.white.forSurface(context),
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _select(2),
          child: Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: amber.forOutline(context).withValues(alpha: .3),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: amber.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(
                        Icons.inventory_2_outlined,
                        color: amber.forInk(context),
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            items.length == 1
                                ? '1 product needs restocking'
                                : '${items.length} products need restocking',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            "Customers can't buy more than you have.",
                            style: TextStyle(
                              fontSize: 12,
                              color: KarryamColors.indigo.forInk(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: KarryamColors.tealInk.forInk(context),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                for (final item in items.take(3))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14),
                          ),
                        ),
                        Text(
                          item.status,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color:
                                (item.tone == EntryTone.out
                                        ? KarryamColors.error
                                        : amber)
                                    .forInk(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (items.length > 3)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '+${items.length - 3} more',
                      style: TextStyle(
                        fontSize: 12,
                        color: KarryamColors.indigo.forInk(context),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _quickOpening = false;

  Future<JsonObject?> _quickPick(String title, List<JsonObject> rows) async {
    if (rows.length == 1) return rows.single;
    if (rows.isEmpty) {
      await showOrderFeedback(
        context,
        title: 'Set up your menu first',
        message: 'Create a menu and section before adding food items.',
        warning: true,
      );
      return null;
    }
    return showModalBottomSheet<JsonObject>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: KarryamColors.canvas.forSurface(context),
      builder: (sheetContext) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * .65,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 16),
            for (final row in rows)
              ListTile(
                title: Text(row['name']?.toString() ?? row['id'].toString()),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.pop(sheetContext, row),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _quickAdd({bool? foodOnly}) async {
    if (_quickOpening) return;
    setState(() => _quickOpening = true);
    try {
      var food = foodOnly ?? (c.food && !c.shop);
      if (foodOnly == null && c.food && c.shop) {
        final selection = await _quickPick('What are you adding?', [
          {'id': 'food', 'name': 'Food item'},
          {'id': 'shop', 'name': 'Shop product'},
        ]);
        if (selection == null || !mounted) return;
        food = selection['id'] == 'food';
      }
      var resource = const CatalogueResource(CatalogueKind.products);
      if (food) {
        final menus = CatalogueController(
          widget.runtime.backend,
          CatalogueResource(CatalogueKind.menus, branchId: c.branchId),
        );
        JsonObject? menu;
        try {
          await menus.load();
          if (!mounted) return;
          if (menus.error != null) throw StateError(menus.error!);
          menu = await _quickPick(
            'Choose a menu',
            menus.rows.where((r) => r['status'] == 'ACTIVE').toList(),
          );
        } finally {
          menus.dispose();
        }
        if (menu == null || !mounted) return;
        final sections = CatalogueController(
          widget.runtime.backend,
          CatalogueResource(
            CatalogueKind.sections,
            parameters: {'menuId': menu['id'].toString()},
          ),
        );
        JsonObject? section;
        try {
          await sections.load();
          if (!mounted) return;
          if (sections.error != null) throw StateError(sections.error!);
          section = await _quickPick(
            'Choose a food category',
            sections.rows.where((r) => r['status'] != 'ARCHIVED').toList(),
          );
        } finally {
          sections.dispose();
        }
        if (section == null || !mounted) return;
        resource = CatalogueResource(
          CatalogueKind.items,
          parameters: {
            'menuId': menu['id'].toString(),
            'sectionId': section['id'].toString(),
          },
        );
      }
      if (!mounted) return;
      final editor = CatalogueController(widget.runtime.backend, resource);
      try {
        await editor.load();
        if (!mounted) return;
        if (editor.error != null) throw StateError(editor.error!);
        final choices = await catalogueChoices(widget.runtime, resource, null);
        if (!mounted) return;
        final added = await openCatalogueEditor(
          context,
          runtime: widget.runtime,
          resource: resource,
          currency: c.business['currency']?.toString() ?? 'NGN',
          choices: choices,
          entityLabel: food ? 'food' : 'product',
          onSave: (body) => editor.write(
            'POST',
            resource.collection,
            resource.parameters,
            body,
          ),
          errorMessage: () => editor.error,
          canSave: () => editor.allowed('POST', resource.collection),
        );
        if (mounted && added == true) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(food ? 'Food added to your menu' : 'Product added'),
            ),
          );
        }
      } finally {
        editor.dispose();
      }
      if (mounted) await c.loadCatalogue();
    } catch (e) {
      if (mounted) {
        await showOrderFeedback(
          context,
          title: 'Could not open catalogue',
          message: CatalogueController.message(e),
        );
      }
    } finally {
      if (mounted) setState(() => _quickOpening = false);
    }
  }

  List<Widget> _orders() {
    final allowed = switch (_filter) {
      'Incoming' => DashboardController.incoming,
      'In progress' => DashboardController.working,
      'Ready' => DashboardController.ready,
      'Delivery' => {'HANDED_OVER', 'PICKED_UP', 'DELIVERING', 'DELIVERED'},
      'Completed' => {'COMPLETED'},
      'Cancelled' => {'CANCELLED', 'REJECTED'},
      _ => <String>{},
    };
    final orders = _filter == 'Scheduled'
        ? (c.orders.where(orderWaitingForSlot).toList()..sort(
            (a, b) => orderScheduledFor(a)!.compareTo(orderScheduledFor(b)!),
          ))
        : c.orders
              .where(
                (order) =>
                    (allowed.isEmpty || allowed.contains(order['status'])) &&
                    (_filter != 'Incoming' || !orderWaitingForSlot(order)),
              )
              .toList();
    return [
      _heading(
        'Orders',
        '${c.branch?['display_name'] ?? 'Selected branch'} / Latest 50 orders',
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final filter in [
              'All',
              'Incoming',
              'Scheduled',
              'In progress',
              'Ready',
              'Delivery',
              'Completed',
              'Cancelled',
            ])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(filter),
                  selected: _filter == filter,
                  showCheckmark: false,
                  selectedColor: Color(0xFFE0F8F1).forSurface(context),
                  backgroundColor: Colors.white.forSurface(context),
                  side: BorderSide(
                    color:
                        (_filter == filter
                                ? KarryamColors.teal.withValues(alpha: .4)
                                : const Color(0xFFE1E9E4))
                            .forOutline(context),
                  ),
                  labelStyle: TextStyle(
                    color:
                        (_filter == filter
                                ? KarryamColors.tealInk
                                : KarryamColors.indigo)
                            .forInk(context),
                    fontWeight: FontWeight.w700,
                  ),
                  onSelected: (_) => setState(() => _filter = filter),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 20),
      _resource(
        'orders',
        orders.isEmpty
            ? _notice(
                c.awaitingActivation
                    ? 'Ordering opens after activation'
                    : _filter == 'All'
                    ? 'No orders yet'
                    : 'No ${_filter.toLowerCase()} orders',
                c.awaitingActivation
                    ? 'Your business is not active yet. Prepare your catalogue and track verification while you wait.'
                    : _filter == 'All'
                    ? 'Orders for this branch will appear here when they arrive.'
                    : _filter == 'Scheduled'
                    ? 'Orders customers booked for later show here. Each one moves to Incoming an hour before its delivery time.'
                    : 'There are no orders in this view. Check the full queue for other orders.',
                Icons.receipt_long_outlined,
                story: _filter == 'All'
                    ? EmptyStory.orders
                    : EmptyStory.filtered,
                action: c.awaitingActivation
                    ? 'Track verification'
                    : _filter == 'All'
                    ? 'Refresh orders'
                    : 'Show all orders',
                retry: c.awaitingActivation
                    ? _setup
                    : _filter == 'All'
                    ? _refresh
                    : () => setState(() => _filter = 'All'),
              )
            : Column(children: [for (final order in orders) _order(order)]),
      ),
    ];
  }

  Widget _order(JsonObject order) {
    final id = order['vendor_order_id']?.toString() ?? '';
    final short = id.length > 20 ? id.substring(id.length - 8) : id;
    final color = _orderColor(order['status']);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.white.forSurface(context),
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () => _orderDetails(id),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: Color(0xFFE7F8F3).forSurface(context),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(
                        order['domain'] == 'SHOP'
                            ? Icons.shopping_bag_outlined
                            : Icons.restaurant_rounded,
                        color: KarryamColors.tealInk.forInk(context),
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '#$short',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${dashboardLabel(order['domain'])} / ${dashboardLabel(order['fulfilment_mode'])}',
                            style: TextStyle(
                              fontSize: 11,
                              color: KarryamColors.indigo.forInk(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: KarryamColors.tealInk.forInk(context),
                      size: 21,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Divider(
                  height: 1,
                  color: Color(0xFFEDF1ED).forOutline(context),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: (color.withValues(
                              alpha: .08,
                            )).forSurface(context),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            orderWaitingForSlot(order)
                                ? 'Scheduled · ${scheduleTimeLabel(orderScheduledFor(order)!)}'
                                : dashboardLabel(order['status']),
                            style: TextStyle(
                              fontSize: 10,
                              color: (color).forInk(context),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            'Vendor payable',
                            style: TextStyle(
                              fontSize: 9,
                              color: KarryamColors.indigo.forInk(context),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            dashboardMoney(
                              order['vendor_payable_minor'],
                              order['currency'],
                            ),
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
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

  Future<void> _activity() => showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: KarryamColors.canvas.forSurface(context),
    builder: (_) => AnimatedBuilder(
      animation: c,
      builder: (context, _) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .75,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          children: [
            const Text(
              'Order activity',
              style: TextStyle(
                fontSize: 26,
                letterSpacing: -.8,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '${c.branch?['display_name'] ?? 'Selected branch'} / Recent order states',
            ),
            const SizedBox(height: 18),
            _resource(
              'orders',
              c.orders.isEmpty
                  ? _notice(
                      'No order activity',
                      'Orders will appear here when they reach your business.',
                      Icons.notifications_none_rounded,
                    )
                  : Column(
                      children: [
                        for (final order in c.orders.take(10)) _order(order),
                      ],
                    ),
            ),
            TextButton.icon(
              onPressed: c.loading ? null : _refresh,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Refresh activity'),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> _orderDetails(String id, {String? start}) async {
    var changed = false;
    await orderPage<void>(
      context,
      OrderDetailScreen(
        runtime: widget.runtime,
        id: id,
        startAction: start,
        onChanged: () => changed = true,
      ),
    );
    if (changed && mounted) await _refresh();
  }

  List<Widget> _catalogue() {
    final food = c.food;
    final type = food && c.shop
        ? _catalogueType
        : food
        ? 'Food'
        : 'Shop';
    final isFood = type == 'Food';
    final key = isFood ? 'menus' : 'products';
    final currency = c.business['currency']?.toString() ?? 'NGN';
    if (c.errors['capabilities'] != null) {
      return [
        _notice(
          'Business types unavailable',
          c.errors['capabilities']!,
          story: c.restricted.contains('capabilities')
              ? EmptyStory.restricted
              : EmptyStory.unavailable,
          Icons.info_outline,
          error: true,
          retry: _refresh,
        ),
      ];
    }
    if (c.loading || c.catalogueLoading) return const [_LoadingBlock()];
    if (!food && !c.shop) {
      return [
        _notice(
          'No catalogue available',
          'Review your business types to see your available catalogue.',
          Icons.widgets_outlined,
          retry: _setup,
          action: 'Review business types',
          story: EmptyStory.setup,
        ),
      ];
    }
    if (c.errors[key] != null) {
      return [
        _notice(
          'Catalogue unavailable',
          c.errors[key]!,
          Icons.info_outline,
          error: true,
          retry: c.loadCatalogue,
        ),
      ];
    }
    final entries = isFood ? c.foodEntries : c.shopEntries;
    (String, EntryTone) statusOf(CatalogueItem e) => isFood
        ? (e.status, e.tone)
        : shopStockStatus(c.stock[e.id], c.untracked[e.id]);
    int count(EntryTone tone) =>
        entries.where((e) => statusOf(e).$2 == tone).length;
    return [
      CatalogueOverview(
        key: ValueKey(type),
        runtime: widget.runtime,
        title: isFood ? 'Menu' : 'Products',
        searchHint: isFood ? 'Search your menu' : 'Search products',
        currency: currency,
        entries: entries,
        statusOf: statusOf,
        summaries: [
          CatalogueSummary('Items', entries.length, null),
          if (!isFood)
            CatalogueSummary(
              'Running low',
              count(EntryTone.low),
              EntryTone.low,
            ),
          CatalogueSummary(
            isFood ? 'Unavailable' : 'Sold out',
            count(EntryTone.out),
            EntryTone.out,
          ),
        ],
        actions: isFood
            ? [
                CatalogueMenuAction(
                  'Menus & categories',
                  Icons.menu_book_rounded,
                  () => _catalogueWorkspace(CatalogueKind.menus),
                ),
                CatalogueMenuAction(
                  'Extras & add-ons',
                  Icons.tune_rounded,
                  () => _catalogueWorkspace(CatalogueKind.groups),
                ),
              ]
            : [
                CatalogueMenuAction(
                  'Categories',
                  Icons.category_outlined,
                  () => _catalogueWorkspace(CatalogueKind.categories),
                ),
                if (c.branchId != null)
                  CatalogueMenuAction(
                    'Branch prices',
                    Icons.storefront_rounded,
                    () => _catalogueWorkspace(CatalogueKind.listings),
                  ),
              ],
        onAdd: _quickOpening
            ? null
            : isFood
            ? () => _quickAdd(foodOnly: true)
            : c.branchId == null
            ? null
            : _addShopProduct,
        onOpen: _openEntry,
        emptyTitle: isFood ? 'Your menu is empty' : 'No products yet',
        emptyMessage: isFood
            ? 'Tap Add to put your first dish on the menu.'
            : 'Tap Add to put your first item on sale.',
        typeSwitch: food && c.shop ? _catalogueTypeSwitch() : null,
      ),
    ];
  }

  Widget _catalogueTypeSwitch() => SizedBox(
    width: double.infinity,
    child: SegmentedButton<String>(
      segments: const [
        ButtonSegment(
          value: 'Food',
          label: Text('Food'),
          icon: Icon(Icons.restaurant_rounded),
        ),
        ButtonSegment(
          value: 'Shop',
          label: Text('Shop'),
          icon: Icon(Icons.shopping_bag_outlined),
        ),
      ],
      selected: {_catalogueType},
      showSelectedIcon: false,
      onSelectionChanged: (values) =>
          setState(() => _catalogueType = values.single),
    ),
  );

  Future<void> _openEntry(CatalogueItem entry) async {
    await orderPage<void>(
      context,
      CatalogueDetailScreen(
        runtime: widget.runtime,
        resource: CatalogueResource(
          entry.food ? CatalogueKind.items : CatalogueKind.products,
          parameters: entry.parameters,
          branchId: c.branchId,
        ),
        row: entry.row,
        currency: c.business['currency']?.toString() ?? 'NGN',
      ),
    );
    if (mounted) await c.loadCatalogue();
  }

  Future<void> _catalogueWorkspace(CatalogueKind kind) async {
    await orderPage<void>(
      context,
      CatalogueScreen(
        runtime: widget.runtime,
        resource: CatalogueResource(
          kind,
          branchId: c.branchId,
          parameters: kind == CatalogueKind.listings
              ? {'branchId': c.branchId!}
              : const {},
        ),
        currency: c.business['currency']?.toString() ?? 'NGN',
        subtitle: kind == CatalogueKind.listings
            ? (c.branch?['display_name'])?.toString()
            : null,
      ),
    );
    if (mounted) await c.loadCatalogue();
  }

  Future<void> _addShopProduct() async {
    final id = await openShopProductForm(
      context,
      runtime: widget.runtime,
      branchId: c.branchId!,
      currency: c.business['currency']?.toString() ?? 'NGN',
    );
    if (!mounted || id == null) return;
    await c.loadCatalogue();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Product added. Customers can now buy it.'),
        duration: const Duration(seconds: 5),
        persist: false,
        showCloseIcon: true,
        action: SnackBarAction(
          label: 'Add photo',
          onPressed: () {
            final row = c.products.where((p) => p['id'] == id).firstOrNull;
            if (row == null) return;
            orderPage<void>(
              context,
              CatalogueDetailScreen(
                runtime: widget.runtime,
                resource: CatalogueResource(
                  CatalogueKind.products,
                  branchId: c.branchId,
                ),
                row: row,
                currency: c.business['currency']?.toString() ?? 'NGN',
                openPhotos: true,
              ),
            );
          },
        ),
      ),
    );
  }

  List<Widget> _more() => [
    SettingsHub(
      runtime: widget.runtime,
      business: c.business,
      onSetup: _setup,
      onBranches: _branches,
      onSettings: widget.onSettings,
      onSignOut: _signOut,
      onChanged: c.load,
      branchName: c.branch?['display_name']?.toString(),
      food: c.food,
    ),
  ];
}

Color _orderColor(Object? status) =>
    ['CANCELLED', 'REJECTED', 'SUSPENDED', 'FAILED'].contains(status)
    ? KarryamColors.error
    : [
        'ACTIVE',
        'COMPLETED',
        'READY',
        'READY_FOR_PICKUP',
        'VERIFIED',
      ].contains(status)
    ? KarryamColors.tealInk
    : [
        'PREPARING',
        'PICKING',
        'PACKING',
        'AWAITING_CUSTOMER',
        'SUBSTITUTION_REQUIRED',
      ].contains(status)
    ? const Color(0xFF986000)
    : ['PAID', 'SENT_TO_VENDOR', 'ACCEPTED', 'DELIVERING'].contains(status)
    ? const Color(0xFF2457A6)
    : KarryamColors.indigo;

class _LoadingBlock extends StatelessWidget {
  const _LoadingBlock();
  @override
  Widget build(BuildContext context) => const PremiumSkeleton(rows: 2);
}
