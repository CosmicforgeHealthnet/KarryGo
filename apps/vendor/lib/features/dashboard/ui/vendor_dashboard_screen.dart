import 'package:karryam_chat/karryam_chat.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart'
    show ApiException;
import '../../orders/ui/reviews_screen.dart';
import '../../catalogue/state/catalogue_controller.dart';
import '../../orders/ui/order_feedback_dialog.dart';
import '../../../core/ui/premium_loading.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/settings_design.dart';
import '../../settings/ui/settings_screen.dart';
import '../../settings/ui/branch_hours_screen.dart';
import '../../settings/ui/branch_settings_screen.dart';
import '../../delivery/ui/delivery_policy_screen.dart';
import '../../delivery/ui/vendor_missions_screen.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../onboarding/ui/business_onboarding_screen.dart';
import '../../onboarding/ui/setup_design.dart';
import '../state/dashboard_controller.dart';
import 'home_v2.dart';
import 'home_sample.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'vendor_tab_bar.dart';
import 'vendor_icons.dart';
import '../../catalogue/ui/menu_v2.dart';
import '../../../core/ui/vendor_toast.dart';
import '../../orders/ui/order_detail_screen.dart';
import '../../orders/ui/order_design.dart';
import 'dashboard_empty_state.dart';
import 'dashboard_format.dart';
import '../../settings/ui/business_verified_screen.dart';
export 'dashboard_format.dart';
import '../../catalogue/ui/catalogue_screen.dart';
import '../state/catalogue_entries.dart';
import '../../catalogue/state/catalogue_resource.dart';
import '../../finance/state/finance_workspace_controller.dart';
import '../../finance/state/withdrawal_attempt_store.dart';
import '../../finance/ui/earnings_tab.dart';
import '../../finance/ui/withdrawal_request_screen.dart';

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

  /// Opens on the screen that matches this person's job: Home for those who
  /// handle orders, Earnings for finance, Orders for the kitchen and stock
  /// room, the menu for catalogue staff, otherwise More.
  late int _tab = () {
    final rt = widget.runtime;
    if (rt.can('vendor.orders.read')) return 0;
    if (rt.can('vendor.finance.read')) return 3;
    if (rt.can('vendor.orders.prepare')) return 1;
    if (rt.canAny(const ['vendor.food.catalogue.read', 'vendor.shop.read'])) {
      return 2;
    }
    return 4;
  }();
  final _status = GlobalKey<V2OpenCardState>();
  bool _scrolled = false;
  final _navVisible = ValueNotifier<bool>(true);

  /// The store's brand, for its logo in the header.
  JsonObject? _brand;
  bool _brandLoaded = false;
  Future<void> _loadBrand() async {
    final brands = SettingsController(
      widget.runtime.backend,
      SettingsKind.brands,
    );
    try {
      await brands.load();
      final branchBrand = c.branch?['brand_id'];
      final brand =
          brands.rows.where((b) => b['id'] == branchBrand).firstOrNull ??
          brands.rows.firstOrNull;
      if (mounted) {
        setState(() {
          _brand = brand;
          _brandLoaded = true;
        });
      }
      await _refreshLogo();
    } catch (_) {
      // No logo: the header shows the initials.
    } finally {
      brands.dispose();
    }
  }

  /// The logo, kept on the phone so it shows at once on every start.
  Uint8List? _logo;

  Future<File?> _logoFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}/vendor-brand-logo.img');
    } catch (_) {
      return null;
    }
  }

  Future<void> _restoreLogo() async {
    try {
      final file = await _logoFile();
      if (file == null || !await file.exists()) return;
      final bytes = await file.readAsBytes();
      if (mounted && _logo == null) setState(() => _logo = bytes);
    } catch (_) {
      // Nothing saved yet: the initials show.
    }
  }

  Future<void> _refreshLogo() async {
    final ref = _logoRef;
    final brandId = _brand?['id']?.toString();
    final file = await _logoFile();
    if (ref == null || brandId == null) {
      if (mounted) setState(() => _logo = null);
      try {
        if (file != null && await file.exists()) await file.delete();
      } catch (_) {}
      return;
    }
    final bytes = await widget.runtime.backend.client.mediaFile(
      ref,
      'BRAND',
      brandId,
    );
    if (!mounted) return;
    setState(() => _logo = bytes);
    try {
      await file?.writeAsBytes(bytes, flush: true);
    } catch (_) {
      // Saving is a nicety; the logo still shows this session.
    }
  }

  String? get _logoRef {
    final refs = (_brand?['media_refs'] as List? ?? const []).map(jsonObject);
    return refs
        .where((e) => e['kind'] == 'LOGO')
        .firstOrNull?['media_ref']
        ?.toString();
  }

  String _filter = 'Needs action';
  String _catalogueType = 'Food';
  @override
  void initState() {
    super.initState();
    unawaited(_restoreLogo());
    HomeSample.mode.addListener(_sampleChanged);
    HomeSample.tick.addListener(_arrivalTick);
    c.addListener(_arrivalTick);
    unawaited(HomeSample.restore(widget.runtime));
    unawaited(_loadHome());
  }

  void _sampleChanged() {
    // A different data set: start watching for arrivals afresh.
    _seenNew = null;
    if (mounted) setState(() {});
  }

  String? _seenBranch;
  void _arrivalTick() {
    if (mounted) setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_seenBranch != c.branchId) {
        _seenBranch = c.branchId;
        _seenNew = null;
      }
      _watchArrivals();
    });
  }

  /// The home screen's orders: live, or sample data in test builds.
  List<JsonObject> get _homeOrders =>
      HomeSample.on ? HomeSample.orders(c.branchId) : c.orders;

  /// Home also needs the catalogue (low stock, sold out, empty menu) and
  /// whether a payout account exists.
  Future<void> _loadHome() async {
    await c.load();
    if (!mounted) return;
    unawaited(c.loadCatalogue());
    unawaited(_loadBrand());
    unawaited(_loadChecks());
  }

  // Setup and problem checks for Get started and Needs your attention. Each
  // is read on its own; one that fails simply shows nothing.
  bool? _hasHours, _hasArea, _hasDelivery;
  bool _docRejected = false, _withdrawalFailed = false;
  int _unassigned = 0;
  JsonObject? _lowReview;

  Future<void> _loadChecks() async {
    final branchId = c.branchId;
    final businessId = c.business['id']?.toString();
    if (branchId == null || businessId == null || HomeSample.on) return;
    final app = widget.runtime.backend;
    final params = {'businessId': businessId, 'branchId': branchId};
    final settings = SettingsController(app, SettingsKind.branches);
    Future<T?> attempt<T>(Future<T> Function() read) async {
      try {
        return await read();
      } catch (_) {
        return null;
      }
    }

    Future<bool?> exists(Future<Object?> Function() read) async {
      try {
        await read();
        return true;
      } on ApiException catch (e) {
        return e.statusCode == 404 ? false : null;
      } catch (_) {
        return null;
      }
    }

    final results = await Future.wait<Object?>([
      attempt(
        () async => SettingsController.objects(
          (await settings.read(
            '$branchSettingsBase/hours',
            parameters: params,
          )).data,
        ).isNotEmpty,
      ),
      exists(
        () => settings.read(
          '$branchSettingsBase/service-area',
          parameters: params,
        ),
      ),
      exists(
        () => app.deliveryApi.request(
          'GET',
          '/api/v1/vendor/delivery/branches/{branchId}/policy',
          pathParameters: {'branchId': branchId},
        ),
      ),
      attempt(
        () async => SettingsController.objects(
          (await settings.read('/api/v1/vendor/onboarding/verifications')).data,
        ).any((v) => v['status'] == 'REJECTED'),
      ),
      attempt(() async {
        final rows =
            (await app.deliveryApi.request(
                  'GET',
                  '/api/v1/vendor/fulfilment/vendor-missions',
                  query: {'limit': '50'},
                )).object['vendor_missions']
                as List? ??
            const [];
        return rows
            .map(jsonObject)
            .where(
              (m) =>
                  m['assigned_staff_id'] == null &&
                  const {'PLANNED', 'ASSIGNED'}.contains(m['status']),
            )
            .length;
      }),
      attempt(() async {
        final rows =
            ((await app.financeApi.getFinanceWithdrawals()).data as List)
                .map(jsonObject)
                .toList()
              ..sort(
                (a, b) => '${b['created_at']}'.compareTo('${a['created_at']}'),
              );
        final latest = rows.firstOrNull;
        final when = DateTime.tryParse('${latest?['created_at']}');
        return latest != null &&
            const {'failed', 'reversed'}.contains('${latest['status']}') &&
            when != null &&
            DateTime.now().difference(when).inDays < 7;
      }),
      attempt<Object?>(() async {
        final items =
            (await app.ordersApi.request(
                  'GET',
                  '/api/v1/vendor/commerce/orders/reviews',
                  query: {'branch_id': branchId, 'limit': '5'},
                )).object['items']
                as List? ??
            const [];
        final latest = items.map(jsonObject).firstOrNull;
        final when = DateTime.tryParse('${latest?['created_at']}');
        return latest != null &&
                ((latest['rating'] as num?) ?? 5) <= 2 &&
                when != null &&
                DateTime.now().difference(when).inDays < 3
            ? latest
            : null;
      }),
    ]);
    settings.dispose();
    if (!mounted || c.branchId != branchId) return;
    setState(() {
      _hasHours = results[0] as bool?;
      _hasArea = results[1] as bool?;
      // A branch with no saved delivery settings delivers with Karryam
      // riders by default, so it is set either way; only an unreadable
      // answer stays unknown.
      _hasDelivery = results[2] == null ? null : true;
      _docRejected = results[3] == true;
      _unassigned = (results[4] as int?) ?? 0;
      _withdrawalFailed = results[5] == true;
      _lowReview = results[6] as JsonObject?;
    });
  }

  /// Opens a setup screen, then checks again so its card can go.
  Future<void> _openStep(Widget screen) async {
    await Navigator.push(context, setupRoute<void>(screen));
    if (!mounted) return;
    await c.load();
    await _loadBrand();
    await _loadChecks();
  }

  /// The store profile, where the logo is added.
  Future<void> _addLogo() => _openStep(
    _brand == null
        ? SettingsCollectionScreen(
            runtime: widget.runtime,
            kind: SettingsKind.brands,
          )
        : SettingsRecordScreen(
            runtime: widget.runtime,
            kind: SettingsKind.brands,
            record: _brand!,
          ),
  );

  bool get _underReview => const {
    'PENDING_VERIFICATION',
    'PENDING_REVIEW',
  }.contains(c.business['status']);

  @override
  void dispose() {
    _tabMotion.dispose();
    HomeSample.mode.removeListener(_sampleChanged);
    HomeSample.tick.removeListener(_arrivalTick);
    c.removeListener(_arrivalTick);
    _navVisible.dispose();
    c.dispose();
    finance.dispose();
    super.dispose();
  }

  void _select(int tab) {
    _navVisible.value = true;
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
    await c.loadCatalogue();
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
      // Each branch can belong to a different brand: reload its logo.
      unawaited(_loadBrand());
      if (_tab == 2) await c.loadCatalogue();
    }
  }

  Future<void> _setup() async {
    // A live business sees a calm "Verified" summary, not setup steps.
    if ('${c.business['status']}'.toUpperCase() == 'ACTIVE') {
      final name = c.business['trading_name']?.toString().isNotEmpty == true
          ? c.business['trading_name'].toString()
          : c.business['legal_name']?.toString() ?? 'your store';
      await Navigator.push(
        context,
        setupRoute<void>(
          BusinessVerifiedScreen(
            businessName: name,
            onDetails: () => Navigator.push(
              context,
              setupRoute<void>(
                BusinessOnboardingScreen(
                  runtime: widget.runtime,
                  onSettings: widget.onSettings,
                ),
              ),
            ),
          ),
        ),
      );
      if (mounted) await _refresh();
      return;
    }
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
        // The page runs under the tab bar, so nothing is left behind when
        // the bar slides away.
        body: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                children: [
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: FadeTransition(
                            opacity: CurvedAnimation(
                              parent: _tabMotion,
                              curve: Curves.easeOut,
                            ),
                            child: NotificationListener<ScrollNotification>(
                              onNotification: (n) {
                                if (n.metrics.axis == Axis.vertical &&
                                    n.depth == 0) {
                                  if (n.metrics.pixels <=
                                      n.metrics.minScrollExtent + 2) {
                                    _navVisible.value = true;
                                  } else if (n is ScrollUpdateNotification &&
                                      n.dragDetails != null) {
                                    final delta = n.scrollDelta ?? 0;
                                    if (delta < -2) _navVisible.value = true;
                                    if (delta > 2 && n.metrics.pixels > 24) {
                                      _navVisible.value = false;
                                    }
                                  }
                                }
                                final scrolled =
                                    n.depth == 0 && n.metrics.pixels > 4;
                                if (_tab == 0 &&
                                    n.metrics.axis == Axis.vertical &&
                                    scrolled != _scrolled) {
                                  setState(() => _scrolled = scrolled);
                                }
                                return false;
                              },
                              child: IndexedStack(
                                index: _tab,
                                children: [
                                  _page(
                                    'home',
                                    _home(),
                                    top: _headerHeight + 12,
                                  ),
                                  _page('orders', _orders()),
                                  _page('catalogue', _catalogue()),
                                  EarningsTab(
                                    runtime: widget.runtime,
                                    controller: finance,
                                    onChanged: c.load,
                                  ),
                                  // Settings, team, branches and tools.
                                  _page('more', [
                                    ..._more(),
                                    if (!kReleaseMode) _sampleSwitch(),
                                  ]),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (_tab == 0)
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: ClipRect(
                              child: BackdropFilter(
                                filter: ImageFilter.blur(
                                  sigmaX: 9,
                                  sigmaY: 9,
                                  tileMode: TileMode.mirror,
                                ),
                                child: ColoredBox(
                                  color: KarryamColors.canvas
                                      .forSurface(context)
                                      .withValues(alpha: _scrolled ? .9 : 1),
                                  child: _header(),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        extendBody: true,
        bottomNavigationBar: ValueListenableBuilder<bool>(
          valueListenable: _navVisible,
          builder: (context, visible, child) => IgnorePointer(
            ignoring: !visible,
            child: AnimatedSlide(
              offset: visible ? Offset.zero : const Offset(0, 1.1),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: child,
            ),
          ),
          child: VendorTabBar(
            selectedIndex: _tab,
            onTap: _select,
            food: c.food,
            hidden: {
              // Home shows sales; someone who only prepares orders gets the
              // Orders tab alone.
              if (!widget.runtime.can('vendor.orders.read')) 0,
              if (!widget.runtime.canAny(const [
                'vendor.orders.read',
                'vendor.orders.prepare',
              ]))
                1,
              if (!widget.runtime.canAny(const [
                'vendor.food.catalogue.read',
                'vendor.shop.read',
              ]))
                2,
              if (!widget.runtime.can('vendor.finance.read')) 3,
            },
          ),
        ),
      ),
    ),
  );
  // The header's real height, so the page starts just below it.
  final _headerKey = GlobalKey();
  double _headerHeight = 66;
  void _measureHeader() {
    final box = _headerKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.size.height != _headerHeight) {
      setState(() => _headerHeight = box.size.height);
    }
  }

  Widget _page(String key, List<Widget> children, {double top = 12}) =>
      RefreshIndicator(
        edgeOffset: top - 12,
        onRefresh: _refresh,
        color: KarryamColors.tealInk.forInk(context),
        child: ListView(
          key: PageStorageKey(key),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            20,
            top,
            20,
            112 + MediaQuery.paddingOf(context).bottom,
          ),
          children: children,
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
    if (c.errors[key] != null && !HomeSample.on) {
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
  /// The branch's city only; tapping it shows the full branch list.
  String get _branchShort {
    final full = c.branch?['display_name']?.toString().trim() ?? '';
    final cut = full.lastIndexOf(' - ');
    return cut > 0 ? full.substring(cut + 3) : full;
  }

  List<Widget> _home() => c.loading
      ? const [PremiumSkeleton(detail: true, rows: 3)]
      : _homeContent();

  List<Widget> _homeContent() {
    final attention = _attention();
    final catalogue = [...c.foodEntries, ...c.shopEntries];
    return [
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
      // Only while paused: a soft bar with Resume. Open shows nothing.
      if (c.branch != null)
        V2OpenCard(
          key: _status,
          runtime: widget.runtime,
          branch: c.branch!,
          banner: true,
          onChanged: () {
            if (mounted) setState(() {});
          },
        ),
      // 1. How the day is going: on the open page, no box.
      V2SalesOverview(
        key: ValueKey('sales-${HomeSample.mode.value}'),
        runtime: widget.runtime,
        orders: _homeOrders,
        branchId: c.branchId,
        closed: _status.currentState?.isOpen == false,
        menuEmpty:
            c.catalogueLoaded && c.foodEntries.isEmpty && c.shopEntries.isEmpty,
        onRating: c.branch == null ? null : _openReviews,
        onAddMenu: _quickActions().any((a) => a.onTap == _addAction)
            ? _addAction
            : null,
      ),
      const V2Rule(),
      // 2. Everyday jobs.
      if (_quickActions() case final actions when actions.isNotEmpty)
        V2ActionRow(actions),
      const V2Rule(),
      // 3. New requests need a decision now; live orders are under way.
      if (_new.isNotEmpty) ...[
        V2Title(
          'New requests',
          top: 4,
          count: _new.length,
          onViewAll: _new.length > 2 ? () => _ordersTab('Needs action') : null,
        ),
        for (final order
            in (_new.toList()..sort(
                  (a, b) =>
                      '${b['created_at']}'.compareTo('${a['created_at']}'),
                ))
                .take(2))
          V2NewOrderCard(
            runtime: widget.runtime,
            order: order,
            catalogue: catalogue,
            onOpen: () => _orderDetails(order['vendor_order_id'].toString()),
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
      V2Title(
        'Live orders',
        top: _new.isEmpty ? 4 : 28,
        count: _working.length,
        onViewAll: _working.length > 2 ? () => _ordersTab('Active') : null,
      ),
      _resource(
        'orders',
        _working.isEmpty
            ? const V2EmptyCard(
                icon: Icons.room_service_outlined,
                title: 'No orders in progress',
                message: 'Orders you accept show here until they’re delivered.',
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final order in _working.take(2))
                    V2OrderRow(
                      runtime: widget.runtime,
                      order: order,
                      catalogue: catalogue,
                      divider: false,
                      onOpen: () =>
                          _orderDetails(order['vendor_order_id'].toString()),
                    ),
                ],
              ),
      ),
      // A new shop's settings that decide whether customers can order, each
      // in its own section until it is set.
      if (!HomeSample.on && c.branch != null && _hasHours == false) ...[
        const V2Title('Opening hours'),
        V2SetupCard(
          icon: Icons.schedule_rounded,
          title: 'When are you open?',
          message: 'Customers can only order during your opening hours.',
          action: 'Set opening hours',
          onAction: () => _openStep(
            BranchHoursScreen(runtime: widget.runtime, branch: c.branch!),
          ),
        ),
      ],
      if (!HomeSample.on &&
          c.branch != null &&
          (_hasDelivery == false || _hasArea == false)) ...[
        const V2Title('Delivery'),
        V2SetupCard(
          icon: Icons.delivery_dining_outlined,
          title: 'How orders reach customers',
          message: 'Choose who delivers and where customers can find you.',
          rows: [
            V2SetupRow(
              'Who delivers',
              subtitle: 'Karryam riders or your own team',
              done: _hasDelivery == true,
              onTap: () => _openStep(
                DeliveryPolicyScreen(
                  runtime: widget.runtime,
                  branch: c.branch!,
                ),
              ),
            ),
            V2SetupRow(
              'Service area',
              subtitle: 'Where customers can find you',
              done: _hasArea == true,
              onTap: () => _openStep(
                BranchSettingsScreen(
                  runtime: widget.runtime,
                  record: c.branch!,
                ),
              ),
            ),
          ],
        ),
      ],
      // 4. Orders that never finished, for checking.
      if (_stuck.isNotEmpty) ...[
        V2Title(
          'Needs checking',
          onViewAll: _stuck.length > 3 ? () => _ordersTab('All') : null,
        ),
        V2ListCard(
          children: [
            for (var i = 0; i < _stuck.take(3).length; i++)
              V2OrderRow(
                runtime: widget.runtime,
                order: _stuck[i],
                catalogue: catalogue,
                overdue: true,
                divider: i < _stuck.take(3).length - 1,
                onOpen: () =>
                    _orderDetails(_stuck[i]['vendor_order_id'].toString()),
              ),
          ],
        ),
      ],
      // 5. Important, not urgent.
      if (attention.isNotEmpty) ...[
        const V2Title('Needs your attention'),
        V2AttentionCard(attention),
      ],
      // 6. Good to know.
      if (V2TopSellers.rank(_homeOrders).isNotEmpty) ...[
        const V2Title('Top sellers today'),
        V2TopSellers(
          runtime: widget.runtime,
          orders: _homeOrders,
          catalogue: catalogue,
        ),
      ],
      V2LatestReviews(
        key: ValueKey('reviews-${HomeSample.mode.value}'),
        runtime: widget.runtime,
        branchId: c.branchId,
        orders: _homeOrders,
        onAll: c.branch == null ? null : _openReviews,
      ),
      // 7. History.
      if (_recent.isNotEmpty) ...[
        V2Title('Recent orders', onViewAll: () => _ordersTab('All')),
        V2ListCard(
          children: [
            for (var i = 0; i < _recent.take(3).length; i++)
              V2OrderRow(
                runtime: widget.runtime,
                order: _recent[i],
                catalogue: catalogue,
                divider: i < _recent.take(3).length - 1,
                onOpen: () =>
                    _orderDetails(_recent[i]['vendor_order_id'].toString()),
              ),
          ],
        ),
      ],
      const SizedBox(height: 32),
    ];
  }

  /// The small tasks for "Needs your attention", most important first.
  /// Each appears only when it applies.
  List<V2Attention> _attention() {
    final status = c.business['status'];
    final scheduled = _homeOrders.where(orderWaitingForSlot).toList()
      ..sort(
        (a, b) => (orderScheduledFor(a) ?? DateTime(0)).compareTo(
          orderScheduledFor(b) ?? DateTime(0),
        ),
      );
    final waiting = _homeOrders
        .where(
          (o) => const {
            'SUBSTITUTION_REQUIRED',
            'AWAITING_CUSTOMER',
          }.contains(o['status']),
        )
        .length;
    final low = _lowStock();
    final soldOut = [
      ...c.foodEntries,
      ...c.shopEntries,
    ].where((e) => e.status == 'Sold out').length;
    String plural(int n, String one) => '$n $one${n == 1 ? '' : 's'}';
    final first = scheduled.isEmpty ? null : orderScheduledFor(scheduled.first);
    return [
      if (_docRejected)
        V2Attention(
          icon: Icons.description_outlined,
          title: 'Document rejected',
          subtitle: 'Upload a new one to go live',
          warning: true,
          onTap: _setup,
        ),
      if (_unassigned > 0)
        V2Attention(
          icon: Icons.delivery_dining_outlined,
          title: _unassigned == 1
              ? '1 delivery without a rider'
              : '$_unassigned deliveries without a rider',
          subtitle: 'Choose a rider so it leaves on time',
          warning: true,
          onTap: () => _openStep(VendorMissionsScreen(runtime: widget.runtime)),
        ),
      if (_withdrawalFailed)
        V2Attention(
          icon: Icons.error_outline_rounded,
          title: 'Withdrawal didn\u2019t go through',
          subtitle: 'The money is back in your balance',
          warning: true,
          onTap: () => _select(3),
        ),
      if (_lowReview case final review?)
        V2Attention(
          icon: Icons.star_outline_rounded,
          title: 'New ${review['rating']}\u2605 review',
          subtitle: '${review['comment'] ?? ''}'.trim().isEmpty
              ? 'See what the customer said'
              : '${review['comment']}'.trim(),
          onTap: c.branch == null ? null : _openReviews,
        ),
      if (status == 'PAUSED')
        V2Attention(
          icon: Icons.pause_circle_outline_rounded,
          title: 'Business paused',
          subtitle: "Customers can't see you. Tap to resume",
          warning: true,
          onTap: _openProfile,
        ),
      if (waiting > 0)
        V2Attention(
          icon: Icons.hourglass_top_rounded,
          title: '${plural(waiting, 'order')} waiting on customer',
          subtitle: 'A replacement needs their answer',
          warning: true,
          onTap: () => _ordersTab('All'),
        ),
      if (scheduled.isNotEmpty)
        V2Attention(
          icon: Icons.event_outlined,
          title: plural(scheduled.length, 'scheduled order'),
          subtitle: first == null
              ? null
              : 'First for ${scheduleTimeLabel(first)}',
          onTap: () => _ordersTab('All'),
        ),
      if (low.isNotEmpty)
        V2Attention(
          icon: Icons.inventory_2_outlined,
          title: '${plural(low.length, 'item')} running low',
          subtitle: low.take(3).map((e) => e.name).join(', '),
          warning: true,
          onTap: () => _select(2),
        ),
      if (soldOut > 0)
        V2Attention(
          icon: Icons.remove_shopping_cart_outlined,
          title: '${plural(soldOut, 'item')} sold out',
          subtitle: 'Turn them back on when you restock',
          onTap: () => _select(2),
        ),
    ];
  }

  Future<void> _openProfile() async {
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
  }

  /// Who you are on the left (logo, name, branch under it); on the right
  /// only the two things needed at any moment: open status and alerts.
  Widget _header() {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF2F2F3) : const Color(0xFF092339);
    final switchable = c.branches.length > 1;
    // Ready once the branch (or its error) is known; until then, shapes.
    final named = c.branch != null || !c.loading;
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: dark ? scheme.outlineVariant : const Color(0xFFE5EBE7),
        borderRadius: BorderRadius.circular(6),
      ),
    );
    // As the customer app: logo, name and place on the left; status and
    // one round button on the right.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measureHeader();
    });
    return KeyedSubtree(
      key: _headerKey,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: Row(
          children: [
            if (_brandLoaded && _logoRef == null && !HomeSample.on)
              Tooltip(
                message: 'Add your logo',
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _addLogo,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      V2BusinessAvatar(named ? _businessName : ''),
                      Positioned(
                        right: -3,
                        bottom: -3,
                        child: Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: const Color(0xFF00A3A3),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: KarryamColors.canvas.forSurface(context),
                              width: 2,
                            ),
                          ),
                          child: const Icon(
                            Icons.photo_camera_rounded,
                            size: 11,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              V2BusinessAvatar(named ? _businessName : '', logo: _logo),
            const SizedBox(width: 12),
            Expanded(
              child: !named
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        bar(150, 16),
                        const SizedBox(height: 8),
                        bar(90, 12),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Like the customer app's "Hi, name": a short, warm
                        // line. The business name lives on the Account page.
                        Text(
                          greeting(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.4,
                            color: ink,
                          ),
                        ),
                        if (c.branch != null) ...[
                          const SizedBox(height: 2),
                          InkWell(
                            onTap: switchable ? _branches : null,
                            borderRadius: BorderRadius.circular(8),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.location_on,
                                  size: 16,
                                  color: dark
                                      ? const Color(0xFF00A3A3)
                                      : const Color(0xFF009595),
                                ),
                                const SizedBox(width: 3),
                                Flexible(
                                  child: Text(
                                    _branchShort,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      height: 1.3,
                                      fontWeight: FontWeight.w500,
                                      color: ink,
                                    ),
                                  ),
                                ),
                                if (switchable)
                                  Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    size: 18,
                                    color: ink,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
            if (widget.runtime.chat case final hub?) ...[
              const SizedBox(width: 8),
              ListenableBuilder(
                listenable: hub,
                builder: (context, _) => Tooltip(
                  message: hub.unread > 0
                      ? 'Messages, ${hub.unread} unread'
                      : 'Messages',
                  child: Material(
                    color: scheme.surface,
                    shape: CircleBorder(
                      side: BorderSide(
                        color: dark
                            ? scheme.outlineVariant
                            : const Color(0xFFE2E8E5),
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: hub.inbox == null
                          ? null
                          : () => Navigator.push(
                              context,
                              chatRoute<void>(ChatListScreen(hub: hub)),
                            ),
                      child: SizedBox.square(
                        dimension: 40,
                        child: Center(
                          child: Badge(
                            isLabelVisible: hub.unread > 0,
                            label: Text(
                              hub.unread > 99 ? '99+' : '${hub.unread}',
                            ),
                            backgroundColor: const Color(0xFFE5484D),
                            textColor: Colors.white,
                            child: const V2Chat(size: 21),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(width: 8),
            Semantics(
              button: true,
              label: 'Order activity',
              child: Tooltip(
                message: 'Order activity',
                child: Material(
                  color: scheme.surface,
                  shape: CircleBorder(
                    side: BorderSide(
                      color: dark
                          ? scheme.outlineVariant
                          : const Color(0xFFE2E8E5),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: _activity,
                    child: SizedBox.square(
                      dimension: 40,
                      child: Center(
                        child: Badge(
                          // Sample mode shows what unread activity looks like.
                          isLabelVisible: HomeSample.on,
                          label: const Text('4'),
                          backgroundColor: const Color(0xFFE5484D),
                          textColor: Colors.white,
                          child: const V2Bell(size: 21),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Test builds only: show the home screen with sample data.
  Widget _sampleSwitch() => ValueListenableBuilder<HomeSampleKind?>(
    valueListenable: HomeSample.mode,
    builder: (context, current, _) => Padding(
      padding: const EdgeInsets.only(top: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Home sample data (test builds only)',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (label, kind) in [
                ('Live', null),
                for (final k in HomeSampleKind.values) (k.label, k),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: current == kind,
                  onSelected: (_) => HomeSample.select(widget.runtime, kind),
                ),
            ],
          ),
          if (current != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                Future<void>.delayed(
                  const Duration(milliseconds: 500),
                  HomeSample.simulate,
                );
              },
              icon: const Icon(Icons.notifications_active_outlined),
              label: const Text('Simulate 2 new orders'),
            ),
          ],
        ],
      ),
    ),
  );

  /// The four jobs a vendor does most, done right here.
  /// Adds a dish or product: the first quick action and the empty chart's
  /// "Add your menu" link.
  VoidCallback get _addAction => c.branchId == null
      ? () {}
      : !c.food
      ? _addShopProduct
      : c.shop
      ? _addItem
      : _addDish;

  /// The everyday jobs, each only for staff whose role can do it.
  List<V2QuickAction> _quickActions() {
    final rt = widget.runtime;
    return [
      if (c.food
          ? rt.can('vendor.food.catalogue.manage')
          : rt.canAny(const [
              'vendor.shop.catalogue.manage',
              'vendor.shop.listings.manage',
            ]))
        V2QuickAction(
          Icons.add_circle_outline_rounded,
          c.food ? 'Add item' : 'Add product',
          _addAction,
        ),
      if (c.food && rt.can('vendor.food.operations.manage'))
        V2QuickAction(Icons.no_food_outlined, 'Sold out', _soldOut)
      else if (!c.food && rt.can('vendor.shop.inventory.read'))
        V2QuickAction(Icons.inventory_2_outlined, 'Stock', _stockSheet),
      if (!_underReview && rt.can('vendor.branch.settings.manage'))
        _status.currentState?.isOpen == false
            ? V2QuickAction(
                Icons.play_circle_outline_rounded,
                'Resume',
                () => _status.currentState?.resume(),
              )
            : V2QuickAction(
                Icons.pause_circle_outline_rounded,
                'Pause',
                () => _status.currentState?.openSheet(),
              ),
      if (rt.can('vendor.finance.withdraw'))
        V2QuickAction(
          Icons.account_balance_wallet_outlined,
          'Withdraw',
          _withdraw,
        ),
    ];
  }

  Future<void> _soldOut() async {
    if (!c.catalogueLoaded) await c.loadCatalogue();
    if (!mounted) return;
    if (c.foodEntries.isEmpty) {
      // Nothing to mark yet: go where dishes are added, not to an empty sheet.
      _select(2);
      showVendorToast(
        context,
        'Add your first dish, then you can mark it sold out.',
      );
      return;
    }
    await showSoldOutSheet(
      context,
      runtime: widget.runtime,
      items: c.foodEntries,
      onChanged: c.loadCatalogue,
    );
  }

  Future<void> _stockSheet() async {
    if (!c.catalogueLoaded) await c.loadCatalogue();
    if (!mounted) return;
    await showStockSheet(
      context,
      runtime: widget.runtime,
      items: c.shopEntries,
      stock: c.stock,
      change: c.changeStock,
    );
  }

  Future<void> _withdraw() async {
    if (!finance.initialized) await finance.initialize();
    if (!mounted) return;
    await Navigator.push<String>(
      context,
      setupRoute<String>(
        WithdrawalRequestScreen(runtime: widget.runtime, controller: finance),
      ),
    );
    await c.load();
  }

  void _ordersTab(String filter) {
    _filter = filter;
    _select(1);
  }

  /// Orders waiting for the vendor to accept or decline.
  List<JsonObject> get _new => _homeOrders
      .where(
        (o) =>
            DashboardController.incoming.contains(o['status']) &&
            !orderWaitingForSlot(o),
      )
      .toList();

  /// Accepted orders not finished yet: being made, ready, or out with the
  /// rider.
  List<JsonObject> get _working {
    int urgency(JsonObject o) => switch (o['status']) {
      'READY' || 'READY_FOR_PICKUP' => 0,
      'PREPARING' || 'ACCEPTED' => 1,
      _ => 2,
    };
    return _unfinished.where((o) => !_overdue(o)).toList()
      ..sort((a, b) => urgency(a).compareTo(urgency(b)));
  }

  /// Accepted orders left unfinished for over a day: shown for checking,
  /// not as live work.
  List<JsonObject> get _stuck => _unfinished.where(_overdue).toList();

  List<JsonObject> get _unfinished => _homeOrders
      .where(
        (o) =>
            !DashboardController.incoming.contains(o['status']) &&
            !_finished.contains(o['status']) &&
            !orderWaitingForSlot(o),
      )
      .toList();

  static bool _overdue(JsonObject o) {
    final at = DateTime.tryParse(o['created_at']?.toString() ?? '')?.toLocal();
    return at != null &&
        DateTime.now().difference(at) > const Duration(hours: 24);
  }

  static const _finished = {
    'DELIVERED',
    'COMPLETED',
    'CANCELLED',
    'REJECTED',
    'FAILED',
    'EXPIRED',
    'REFUNDED',
  };

  /// Orders that are finished one way or another.
  List<JsonObject> get _recent =>
      _homeOrders.where((o) => _finished.contains(o['status'])).toList();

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

  // Old setup flow, kept until the shop path moves to Add product.
  // ignore: unused_element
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

  String _historyRange = 'This week';
  String _orderSearch = '';
  bool _searching = false;
  final _openDays = <String>{};

  /// New orders waiting for a decision, oldest first.
  List<JsonObject> get _freshOrders =>
      _homeOrders
          .where(
            (o) =>
                DashboardController.incoming.contains(o['status']) &&
                !orderWaitingForSlot(o),
          )
          .toList()
        ..sort((a, b) => '${a['created_at']}'.compareTo('${b['created_at']}'));

  // Orders already seen, so only real arrivals open the queue.
  Set<String>? _seenNew;

  void _watchArrivals() {
    if (c.loading) return;
    final ids = {for (final o in _freshOrders) '${o['vendor_order_id']}'};
    final seen = _seenNew;
    _seenNew = {...?seen, ...ids};
    if (seen == null) return;
    if (ids.difference(seen).isEmpty) return;
    // A new order: a sound and a buzz; the teal bar shows it everywhere.
    HapticFeedback.heavyImpact();
    SystemSound.play(SystemSoundType.alert);
  }

  Future<void> _pickRange() async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final r in const ['Today', 'This week', 'This month'])
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text(
                  r,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                trailing: r == _historyRange
                    ? Icon(
                        Icons.check_rounded,
                        color: KarryamColors.tealInk.forInk(context),
                      )
                    : null,
                onTap: () => Navigator.pop(context, r),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (pick != null && mounted) setState(() => _historyRange = pick);
  }

  List<Widget> _orders() {
    final view = const {'Active', 'Scheduled', 'History'}.contains(_filter)
        ? _filter
        : 'Needs action';
    final q = _orderSearch.trim().toLowerCase();
    bool hit(JsonObject o) =>
        q.isEmpty ||
        [
          o['vendor_order_id'],
          o['customer_first_name'],
          for (final line in (o['lines'] as List? ?? const []))
            jsonObject(line)['item_name'],
        ].any((v) => '${v ?? ''}'.toLowerCase().contains(q));
    final orders = _homeOrders.where(hit).toList();
    final catalogue = [...c.foodEntries, ...c.shopEntries];
    const riding = {'PICKED_UP', 'HANDED_OVER', 'DELIVERING'};
    final fresh = _freshOrders.where(hit).toList();
    final scheduled = orders.where(orderWaitingForSlot).toList()
      ..sort((a, b) => orderScheduledFor(a)!.compareTo(orderScheduledFor(b)!));
    final live = orders
        .where(
          (o) =>
              !DashboardController.incoming.contains(o['status']) &&
              !_finished.contains(o['status']),
        )
        .toList();
    final cooking = live
        .where(
          (o) =>
              DashboardController.working.contains(o['status']) && !_overdue(o),
        )
        .toList();
    final ready = live
        .where(
          (o) =>
              DashboardController.ready.contains(o['status']) && !_overdue(o),
        )
        .toList();
    final onRoad = live
        .where((o) => riding.contains(o['status']) && !_overdue(o))
        .toList();
    final stuck = live.where(_overdue).toList();
    final activeCount =
        cooking.length + ready.length + onRoad.length + stuck.length;
    final closed = V2OpenCardState.openFor(c.branchId) == false;

    // History for the chosen period, newest first.
    const gone = {'CANCELLED', 'REJECTED', 'FAILED', 'EXPIRED', 'REFUNDED'};
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final from = switch (_historyRange) {
      'Today' => today,
      'This month' => DateTime(now.year, now.month),
      _ => today.subtract(Duration(days: now.weekday - 1)),
    };
    final history =
        orders.where((o) {
          final at = DateTime.tryParse('${o['created_at']}')?.toLocal();
          return _finished.contains(o['status']) &&
              at != null &&
              !at.isBefore(from);
        }).toList()..sort(
          (a, b) => '${b['created_at']}'.compareTo('${a['created_at']}'),
        );
    final cancelled = history.where((o) => gone.contains(o['status'])).length;
    final takings = history
        .where((o) => !gone.contains(o['status']))
        .fold<int>(
          0,
          (s, o) => s + ((o['vendor_payable_minor'] as num?)?.toInt() ?? 0),
        );
    String dayLabel(DateTime d) {
      final days = today.difference(DateTime(d.year, d.month, d.day)).inDays;
      if (days == 0) return 'Today';
      if (days == 1) return 'Yesterday';
      const w = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      const m = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      return '${w[d.weekday - 1]} ${d.day} ${m[d.month - 1]}';
    }

    final byDay = <String, List<JsonObject>>{};
    for (final o in history) {
      final at = DateTime.tryParse('${o['created_at']}')!.toLocal();
      byDay.putIfAbsent(dayLabel(at), () => []).add(o);
    }

    void open(String id, {String? start}) =>
        unawaited(_orderDetails(id, start: start));
    Widget card(JsonObject o) => V2ArriveIn(
      key: ValueKey('order-${o['vendor_order_id']}'),
      child: V2ActiveOrderCard(
        runtime: widget.runtime,
        order: o,
        catalogue: catalogue,
        onOpen: () => open(o['vendor_order_id'].toString()),
        onStep: (route) => open(o['vendor_order_id'].toString(), start: route),
      ),
    );

    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF2F2F3) : const Color(0xFF092339);
    final border = dark ? const Color(0xFF43464D) : const Color(0xFFE3E4E8);
    final history_ = view == 'History';

    return [
      // Title, branch, search and history.
      Row(
        children: [
          if (history_) ...[
            IconButton(
              tooltip: 'Back to orders',
              onPressed: () => setState(() => _filter = 'Needs action'),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(Icons.arrow_back_rounded, color: ink),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                'Order history',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.3,
                  color: ink,
                ),
              ),
            ),
          ] else
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Orders',
                    style: TextStyle(
                      fontSize: 28,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.8,
                      color: ink,
                    ),
                  ),
                ],
              ),
            ),
          IconButton(
            tooltip: _searching ? 'Close search' : 'Search orders',
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) _orderSearch = '';
            }),
            icon: VendorIcon(
              _searching ? VendorSymbol.close : VendorSymbol.search,
              size: 27,
              weight: 1.8,
            ),
          ),
          if (!history_)
            IconButton(
              tooltip: 'Order history',
              onPressed: () => setState(() => _filter = 'History'),
              icon: const VendorIcon(
                VendorSymbol.history,
                size: 27,
                weight: 1.8,
              ),
            ),
        ],
      ),
      if (_searching) ...[
        const SizedBox(height: 12),
        TextField(
          autofocus: true,
          onChanged: (v) => setState(() => _orderSearch = v),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Dish, customer or order code',
            prefixIcon: const Padding(
              padding: EdgeInsets.all(12),
              child: VendorIcon(VendorSymbol.search, size: 22),
            ),
            filled: true,
            fillColor: dark ? const Color(0xFF202124) : Colors.white,
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: border),
            ),
          ),
        ),
      ],
      if (!history_) ...[
        const SizedBox(height: 10),
        V2OrderTabs(
          tabs: const ['Needs action', 'Active', 'Scheduled'],
          value: view,
          counts: {
            'Needs action': fresh.length,
            'Active': activeCount,
            'Scheduled': scheduled.length,
          },
          onChanged: (v) => setState(() => _filter = v),
        ),
      ],
      if (closed &&
          view != 'History' &&
          !(view == 'Needs action' && fresh.isEmpty))
        V2OrdersNote(
          'You’re closed, so new orders won’t come in.',
          action: 'Open',
          onAction: () {
            _select(0);
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _status.currentState?.openSheet(),
            );
          },
        ),
      _resource(
        'orders',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (view == 'Needs action') ...[
              if (fresh.isEmpty)
                q.isNotEmpty
                    ? V2OrdersEmpty(
                        icon: VendorSymbol.search,
                        title: 'No matches',
                        message: 'No new order matches “$_orderSearch”.',
                      )
                    : closed
                    ? V2OrdersEmpty(
                        icon: VendorSymbol.bell,
                        title: 'You’re closed',
                        message:
                            'Customers can’t order right now. Open when you’re ready.',
                        action: 'Open now',
                        onAction: () {
                          _select(0);
                          WidgetsBinding.instance.addPostFrameCallback(
                            (_) => _status.currentState?.openSheet(),
                          );
                        },
                      )
                    : _homeOrders.isEmpty
                    ? V2OrdersEmpty(
                        icon: VendorSymbol.bell,
                        title: 'Waiting for your first order',
                        message:
                            'It shows here with a sound the moment a customer orders.',
                        action: 'Check your menu',
                        onAction: () => _select(2),
                      )
                    : const V2OrdersEmpty(
                        icon: VendorSymbol.bell,
                        title: 'You’re all caught up',
                        message:
                            'New orders show here with a sound the moment they arrive.',
                      )
              else ...[
                const SizedBox(height: 16),
                for (final o in fresh)
                  V2ArriveIn(
                    key: ValueKey('new-${o['vendor_order_id']}'),
                    child: V2NewOrderCard(
                      runtime: widget.runtime,
                      order: o,
                      catalogue: catalogue,
                      onOpen: () => open(o['vendor_order_id'].toString()),
                      onAccept: () => open(
                        o['vendor_order_id'].toString(),
                        start: 'accept',
                      ),
                      onDecline: () => open(
                        o['vendor_order_id'].toString(),
                        start: 'reject',
                      ),
                    ),
                  ),
              ],
            ],
            if (view == 'Active') ...[
              if (activeCount == 0)
                V2OrdersEmpty(
                  icon: q.isEmpty ? VendorSymbol.cloche : VendorSymbol.search,
                  action: q.isEmpty ? 'View history' : null,
                  onAction: () => setState(() => _filter = 'History'),
                  title: q.isEmpty ? 'Nothing cooking right now' : 'No matches',
                  message: q.isEmpty
                      ? 'Orders you accept show here until they’re delivered.'
                      : 'No active order matches “$_orderSearch”.',
                )
              else ...[
                if (ready.isNotEmpty) ...[
                  V2GroupTitle('Ready', count: ready.length),
                  for (final o in ready) card(o),
                ],
                if (cooking.isNotEmpty) ...[
                  V2GroupTitle('Preparing', count: cooking.length),
                  for (final o in cooking) card(o),
                ],
                if (onRoad.isNotEmpty) ...[
                  V2GroupTitle('With rider', count: onRoad.length),
                  for (final o in onRoad) card(o),
                ],
                if (stuck.isNotEmpty) ...[
                  V2GroupTitle(
                    'Needs checking',
                    count: stuck.length,
                    note: 'Over a day old',
                  ),
                  for (final o in stuck) card(o),
                ],
              ],
            ],
            if (view == 'Scheduled') ...[
              if (scheduled.isEmpty)
                V2OrdersEmpty(
                  icon: q.isEmpty ? VendorSymbol.calendar : VendorSymbol.search,
                  title: q.isEmpty ? 'No orders booked ahead' : 'No matches',
                  message: q.isEmpty
                      ? 'Orders booked for later show here, and move to Needs action an hour before they’re due.'
                      : 'No scheduled order matches “$_orderSearch”.',
                )
              else ...[
                const SizedBox(height: 16),
                for (final o in scheduled)
                  V2ActiveOrderCard(
                    runtime: widget.runtime,
                    order: o,
                    catalogue: catalogue,
                    scheduled: true,
                    onOpen: () => open(o['vendor_order_id'].toString()),
                  ),
              ],
            ],
            if (history_) ...[
              V2HistorySummary(
                range: _historyRange,
                takings: takings,
                orders: history.length - cancelled,
                cancelled: cancelled,
                visible: widget.runtime.balancesVisible,
                onRange: _pickRange,
              ),
              if (history.isEmpty)
                V2OrdersEmpty(
                  icon: q.isEmpty ? VendorSymbol.receipt : VendorSymbol.search,
                  action: q.isEmpty ? 'Change period' : null,
                  onAction: _pickRange,
                  title: q.isEmpty ? 'No orders in this period' : 'No matches',
                  message: q.isEmpty
                      ? 'Finished orders are listed here by day.'
                      : 'No past order matches “$_orderSearch”.',
                )
              else
                for (final day in byDay.entries)
                  V2HistoryDay2(
                    runtime: widget.runtime,
                    label: day.key,
                    orders: day.value,
                    catalogue: catalogue,
                    onOpen: open,
                    expanded: _openDays.contains(day.key) || q.isNotEmpty,
                    onExpand: () => setState(() => _openDays.add(day.key)),
                  ),
            ],
          ],
        ),
      ),
    ];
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
                        for (final order in c.orders.take(10))
                          V2OrderRow(
                            runtime: widget.runtime,
                            order: order,
                            catalogue: [...c.foodEntries, ...c.shopEntries],
                            onOpen: () => _orderDetails(
                              order['vendor_order_id'].toString(),
                            ),
                          ),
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
    final food = c.food || HomeSample.on;
    final both = (c.food && c.shop) || HomeSample.on;
    final type = both
        ? _catalogueType
        : food
        ? 'Food'
        : 'Shop';
    final isFood = type == 'Food';
    final key = isFood ? 'menus' : 'products';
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
    final entries = isFood
        ? (HomeSample.on ? HomeSample.menu() : c.foodEntries)
        : _shopHere;
    // Only what this person's role allows: adding and arranging items needs
    // catalogue access; switching an item on or off also suits the kitchen.
    final rt = widget.runtime;
    final canEdit =
        HomeSample.on ||
        rt.can(
          isFood
              ? 'vendor.food.catalogue.manage'
              : 'vendor.shop.catalogue.manage',
        );
    final canSwitch =
        HomeSample.on ||
        rt.canAny(
          isFood
              ? const [
                  'vendor.food.catalogue.manage',
                  'vendor.food.operations.manage',
                ]
              : const [
                  'vendor.shop.catalogue.manage',
                  'vendor.shop.inventory.adjust',
                ],
        );
    return [
      MenuListView(
        key: ValueKey(type),
        runtime: widget.runtime,
        food: isFood,
        entries: entries,
        typeSwitch: both ? _catalogueTypeSwitch() : null,
        onAdd: !canEdit
            ? null
            : isFood
            ? (c.branchId == null ? null : _addDish)
            : (_quickOpening || (c.branchId == null && !HomeSample.on)
                  ? null
                  : _addShopProduct),
        onOpen: isFood ? _openDish : _openProduct,
        isCounted: (entry) =>
            entry.row['sample_counted'] == true ||
            c.stock.containsKey(entry.id),
        onToggle: !canSwitch
            ? null
            : !isFood
            ? (entry, on) async =>
                  HomeSample.on ||
                  (await c.setProductSoldOut(entry.id, !on)) == null
            : (entry, on) async {
                if (HomeSample.on) return true;
                try {
                  await MenuKit(widget.runtime).setAvailable(entry.id, on);
                  unawaited(c.loadCatalogue());
                  return true;
                } catch (_) {
                  return false;
                }
              },
        onStockTap:
            isFood || !(HomeSample.on || rt.can('vendor.shop.inventory.read'))
            ? null
            : _stockFor,
        onCategories:
            canEdit && (HomeSample.on || !isFood || c.menus.isNotEmpty)
            ? () => _categories(isFood, entries)
            : null,
        onExtras: isFood && canEdit ? _extrasLibrary : null,
        tools: [
          if (isFood &&
              (HomeSample.on || c.menus.isNotEmpty) &&
              (HomeSample.on || rt.can('vendor.branch.hours.manage')))
            ('Opening hours', _openingHours),
          if (!isFood && !HomeSample.on) ('Find by barcode', _findByBarcode),
        ],
      ),
    ];
  }

  JsonObject get _activeMenu =>
      c.menus.where((m) => m['status'] == 'ACTIVE').firstOrNull ??
      c.menus.first;

  Future<void> _categories(bool food, List<CatalogueItem> entries) async {
    final counts = <String, int>{};
    for (final e in entries) {
      counts[e.section] = (counts[e.section] ?? 0) + 1;
    }
    final changed = await orderPage<bool>(
      context,
      CategoriesScreen(
        runtime: widget.runtime,
        food: food,
        menuId: food && !HomeSample.on ? '${_activeMenu['id']}' : null,
        counts: counts,
      ),
    );
    if (changed == true && mounted) await c.loadCatalogue();
  }

  Future<void> _extrasLibrary() async {
    if (HomeSample.on) {
      showVendorToast(context, 'Sample menu. Extras live on each dish.');
      return;
    }
    final changed = await orderPage<bool>(
      context,
      DishExtrasScreen(runtime: widget.runtime, name: 'All your extras'),
    );
    if (changed == true && mounted) await c.loadCatalogue();
  }

  Future<void> _findByBarcode() async {
    final id = await orderPage<String>(
      context,
      BarcodeLookupScreen(runtime: widget.runtime),
    );
    if (id == null || !mounted) return;
    final entry = c.shopEntries.where((e) => e.id == id).firstOrNull;
    if (entry == null) {
      showVendorToast(context, 'That product isn’t sold at this branch.');
      return;
    }
    await _openProduct(entry);
  }

  Future<void> _openingHours() => orderPage<void>(
    context,
    OpeningHoursScreen(
      runtime: widget.runtime,
      menuId: HomeSample.on ? 'sample' : '${_activeMenu['id']}',
    ),
  );

  /// A business that sells both food and products says which it is adding.
  Future<void> _addItem() async {
    final kind = await settingsSheet<String>(
      context,
      Builder(
        builder: (context) {
          final st = SettingsStyle(context);
          Widget choice(String key, IconData icon, String title, String text) =>
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(22),
                    onTap: () => Navigator.pop(context, key),
                    child: Ink(
                      padding: const EdgeInsets.all(16),
                      decoration: st.box(),
                      child: Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color: st.tint,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Icon(icon, color: st.teal, size: 26),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  style: st.t(17, w: FontWeight.w600),
                                ),
                                const SizedBox(height: 3),
                                Text(text, style: st.t(13, c: st.muted)),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, color: st.muted),
                        ],
                      ),
                    ),
                  ),
                ),
              );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('What are you adding?', style: st.t(20, w: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('Choose one to get started.', style: st.t(14, c: st.muted)),
              const SizedBox(height: 20),
              choice(
                'dish',
                Icons.restaurant_rounded,
                'Dish',
                'Something your kitchen makes',
              ),
              choice(
                'product',
                Icons.shopping_bag_outlined,
                'Product',
                'Something you stock and sell',
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || kind == null || kind.isEmpty) return;
    await (kind == 'dish' ? _addDish() : _addShopProduct());
  }

  Future<void> _addDish() async {
    final added = await showAddDishSheet(
      context,
      runtime: widget.runtime,
      branchId: c.branchId!,
      menus: c.menus,
    );
    if (!mounted || !added) return;
    showVendorToast(context, 'Added to your menu');
    await c.loadCatalogue();
  }

  Future<void> _stockFor(CatalogueItem entry) async {
    final current = c.stock[entry.id]?.available;
    if (current == null || HomeSample.on) return _openProduct(entry);
    final next = await showStockCountSheet(
      context,
      name: entry.name,
      current: current,
    );
    if (next == null || next == current || !mounted) return;
    final error = await c.changeStock(entry.id, next - current);
    if (!mounted) return;
    showVendorToast(context, error ?? 'Stock saved');
  }

  Future<void> _openProduct(CatalogueItem entry) async {
    final changed = await orderPage<bool>(
      context,
      ProductScreen(
        runtime: widget.runtime,
        entry: entry,
        branchId: c.branchId ?? '',
      ),
    );
    if (mounted && changed == true) await c.loadCatalogue();
  }

  Future<void> _openDish(CatalogueItem entry) async {
    final changed = await orderPage<bool>(
      context,
      DishScreen(runtime: widget.runtime, entry: entry),
    );
    if (mounted && changed == true) await c.loadCatalogue();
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

  /// All shop products, live or sample.
  List<CatalogueItem> get _shopAll =>
      HomeSample.on ? HomeSample.shop() : c.shopEntries;

  /// What this branch sells; the rest is sold only at other branches.
  List<CatalogueItem> get _shopHere =>
      _shopAll.where((e) => e.section != notSoldHere).toList();

  Future<void> _addShopProduct() async {
    final elsewhere = _shopAll.where((e) => e.section == notSoldHere).toList();
    if (elsewhere.isNotEmpty) {
      final choice = await showAddChoice(context, elsewhere: elsewhere.length);
      if (!mounted || choice == null) return;
      if (choice == 'existing') {
        final added = await showBringInSheet(
          context,
          runtime: widget.runtime,
          branchId: c.branchId ?? 'sample',
          items: elsewhere,
        );
        if (!mounted || added == 0) return;
        showVendorToast(
          context,
          added == 1 ? 'Now on sale here' : '$added products now on sale here',
        );
        await c.loadCatalogue();
        return;
      }
    }
    final added = await showAddProductSheet(
      context,
      runtime: widget.runtime,
      branchId: c.branchId ?? 'sample',
    );
    if (!mounted || !added) return;
    showVendorToast(context, 'Added to your shop');
    await c.loadCatalogue();
  }

  List<Widget> _more() => [
    SettingsHub(
      runtime: widget.runtime,
      business: c.business,
      onSetup: _setup,
      onBranches: _branches,
      onSettings: widget.onSettings,
      onSignOut: _signOut,
      // Store profile can change the logo: load it again with the rest.
      onChanged: () async {
        await c.load();
        await _loadBrand();
        await _loadChecks();
      },
      branchName: c.branch?['display_name']?.toString(),
      food: c.food,
      logo: _logo,
      brandId: c.branch?['brand_id']?.toString(),
      onReviews: c.branch == null ? null : _openReviews,
    ),
  ];
}

class _LoadingBlock extends StatelessWidget {
  const _LoadingBlock();
  @override
  Widget build(BuildContext context) => const PremiumSkeleton(rows: 2);
}
