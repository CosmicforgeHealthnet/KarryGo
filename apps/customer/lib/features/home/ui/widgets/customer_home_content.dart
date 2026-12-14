import 'dart:async';
import 'dart:math' as math;
import 'package:karryam_chat/karryam_chat.dart';
import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../profile/ui/customer_profile_tab.dart';
import 'customer_home_bottom_nav.dart';
import 'home_glass.dart';

const _ink = Color(0xFF092339), _muted = Color(0xFF677784);

class CustomerHomeContent extends StatelessWidget {
  const CustomerHomeContent({
    super.key,
    required this.firstName,
    required this.onServiceTap,
    this.activeBookings = const SizedBox.shrink(),
    this.preview = false,
    this.onPreviewSettings,
    this.onNotifications,
    this.onProfile,
    this.onTrips,
    this.onSavedPlaces,
    this.personalSection,
    this.commerceSection,
    this.onCarts,
    this.onSearch,
    this.onInvite,
    this.onMockMessages,
    this.locationLabel,
    this.onSupport,
    this.cartCount = 0,
    this.alertCount = 0,
    this.profilePhotoUrl,
    this.quickPlaces = const [],
    this.onRefresh,
  });
  final String firstName;
  final String? locationLabel;
  final ValueChanged<int> onServiceTap;
  final Widget activeBookings;
  final Widget? personalSection, commerceSection;
  final bool preview;
  final int cartCount;

  /// Unread alerts, shown as a badge on the header bell (capped at 9+).
  final int alertCount;

  /// Session profile photo; the header falls back to the person symbol.
  final String? profilePhotoUrl;

  /// Saved places offered as one-tap ride destinations under "Where to?".
  final List<HomeQuickPlace> quickPlaces;

  /// Pull down to refresh stores and orders.
  final Future<void> Function()? onRefresh;
  final VoidCallback? onInvite, onSupport, onSearch, onMockMessages;
  final VoidCallback? onPreviewSettings,
      onNotifications,
      onProfile,
      onTrips,
      onSavedPlaces,
      onCarts;
  @override
  Widget build(BuildContext context) =>
      _HomeTheme(child: Builder(builder: _buildContent));

  Widget _buildContent(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(14) > 20;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scaler = MediaQuery.textScalerOf(context);
    final headerExtent =
        (MediaQuery.paddingOf(context).top +
                22 +
                math.max(48.0, scaler.scale(18) * 1.2 + scaler.scale(12) * 1.3))
            .ceilToDouble();
    // Match the status bar to the current theme.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
          .copyWith(statusBarColor: Colors.transparent),
      child: IconButtonTheme(
        // Flat header actions retain accessible touch targets.
        data: IconButtonThemeData(
          style: IconButton.styleFrom(
            backgroundColor: Colors.transparent,
            fixedSize: const Size(48, 48),
            padding: EdgeInsets.zero,
          ),
        ),
        child: Material(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: RefreshIndicator(
                onRefresh: onRefresh ?? () async {},
                child: CustomScrollView(
                  key: const PageStorageKey('customer-home-scroll'),
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _HomeHeaderDelegate(
                        extent: headerExtent,
                        child: HomeGlassSurface(
                          child: Container(
                            key: const ValueKey('home-fixed-header'),
                            color: Colors.transparent,
                            child: SafeArea(
                              bottom: false,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  8,
                                  12,
                                  12,
                                ),
                                child: IconTheme.merge(
                                  data: IconThemeData(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurface,
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          InkWell(
                                            key: const ValueKey(
                                              'home-profile-button',
                                            ),
                                            onTap: onProfile,
                                            customBorder: const CircleBorder(),
                                            child: CustomerProfileAvatar(
                                              key: const ValueKey(
                                                'home-profile-avatar',
                                              ),
                                              photoUrl: profilePhotoUrl,
                                              size: 40,
                                              borderRadius: 20,
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  firstName.trim().isEmpty
                                                      ? 'Hi there'
                                                      : 'Hi, ${firstName.trim()}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 18,
                                                    height: 1.2,
                                                    color: Theme.of(
                                                      context,
                                                    ).colorScheme.onSurface,
                                                    fontWeight: FontWeight.w700,
                                                    letterSpacing: -.6,
                                                  ),
                                                ),
                                                InkWell(
                                                  onTap: onSavedPlaces,
                                                  child: Text(
                                                    locationLabel ??
                                                        'Set location',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .bodySmall
                                                        ?.copyWith(
                                                          fontSize: 12,
                                                          height: 1.3,
                                                        ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (onMockMessages != null)
                                            IconButton(
                                              tooltip: 'Messages',
                                              onPressed: onMockMessages,
                                              icon: Icon(
                                                Icons
                                                    .chat_bubble_outline_rounded,
                                                size: 23,
                                                color: Theme.of(
                                                  context,
                                                ).colorScheme.onSurface,
                                              ),
                                            )
                                          else if (ChatHubScope.maybeOf(context)
                                              case final chat?)
                                            ListenableBuilder(
                                              listenable: chat,
                                              // Only while signed in to chat; the header is tight on small phones.
                                              builder: (_, _) =>
                                                  chat.inbox == null
                                                  ? const SizedBox.shrink()
                                                  : ChatHeaderButton(
                                                      hub: chat,
                                                      color: Theme.of(
                                                        context,
                                                      ).colorScheme.onSurface,
                                                    ),
                                            ),
                                          IconButton(
                                            key: const ValueKey(
                                              'home-alerts-button',
                                            ),
                                            tooltip: 'Notifications',
                                            onPressed: onNotifications,
                                            icon: Badge(
                                              key: const ValueKey(
                                                'home-alerts-badge',
                                              ),
                                              isLabelVisible: alertCount > 0,
                                              label: Text(
                                                alertBadgeLabel(alertCount),
                                              ),
                                              child: CustomerIcon(
                                                CustomerSymbol.bell,
                                                color: Theme.of(
                                                  context,
                                                ).colorScheme.onSurface,
                                                accent: Theme.of(
                                                  context,
                                                ).colorScheme.onSurface,
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Your carts',
                                            onPressed: onCarts,
                                            icon: Badge(
                                              isLabelVisible: cartCount > 0,
                                              label: Text(
                                                cartCount > 99
                                                    ? '99+'
                                                    : '$cartCount',
                                              ),
                                              backgroundColor: const Color(
                                                0xFFBA3B3B,
                                              ),
                                              textColor: Colors.white,
                                              child: CustomerIcon(
                                                CustomerSymbol.cart,
                                                color: Theme.of(
                                                  context,
                                                ).colorScheme.onSurface,
                                                accent: Theme.of(
                                                  context,
                                                ).colorScheme.onSurface,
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
                          ),
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        12,
                        16,
                        MediaQuery.paddingOf(context).bottom + 24,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _HomeCampaignCarousel(
                              large: large,
                              onServiceTap: onServiceTap,
                            ),
                            const SizedBox(height: 16),
                            Material(
                              key: const ValueKey('home-search-field'),
                              color: Theme.of(
                                context,
                              ).colorScheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(28),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(28),
                                onTap: onSearch ?? () => onServiceTap(3),
                                child: IntrinsicHeight(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      const SizedBox(width: 16),
                                      const Icon(
                                        Icons.search_rounded,
                                        size: 23,
                                      ),
                                      const SizedBox(width: 10),
                                      const Expanded(
                                        child: Padding(
                                          padding: EdgeInsets.symmetric(
                                            vertical: 16,
                                          ),
                                          child: Text(
                                            'Search meals, products, stores...',
                                            style: TextStyle(fontSize: 13),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        key: const ValueKey(
                                          'home-search-filter',
                                        ),
                                        width: 56,
                                        constraints: const BoxConstraints(
                                          minHeight: 56,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF009C91),
                                          borderRadius: BorderRadius.circular(
                                            28,
                                          ),
                                        ),
                                        alignment: Alignment.center,
                                        child: const Icon(
                                          Icons.filter_list_rounded,
                                          color: Colors.white,
                                          size: 34,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 24),
                            LayoutBuilder(
                              builder: (context, constraints) => Wrap(
                                spacing: 8,
                                runSpacing: 12,
                                alignment: WrapAlignment.spaceBetween,
                                children: [
                                  for (final service in const [
                                    (0, 'Ride', Icons.directions_car_outlined),
                                    (3, 'Food', Icons.restaurant_outlined),
                                    (
                                      4,
                                      'Groceries',
                                      Icons.shopping_basket_outlined,
                                    ),
                                    (1, 'Parcel', Icons.inventory_2_outlined),
                                    (2, 'Truck', Icons.local_shipping_outlined),
                                  ])
                                    SizedBox(
                                      width:
                                          (constraints.maxWidth -
                                              (large ? 16 : 32)) /
                                          (large ? 3 : 5),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(14),
                                        key: service.$1 == 0
                                            ? const ValueKey('home-book-ride')
                                            : ValueKey(
                                                'home-service-${service.$1}',
                                              ),
                                        onTap: () => onServiceTap(service.$1),
                                        child: Column(
                                          children: [
                                            Container(
                                              height: 56,
                                              alignment: Alignment.center,
                                              decoration: BoxDecoration(
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .primary
                                                    .withValues(alpha: .09),
                                                borderRadius:
                                                    BorderRadius.circular(14),
                                              ),
                                              child: Icon(
                                                service.$3,
                                                color: Theme.of(
                                                  context,
                                                ).colorScheme.primary,
                                                size: 26,
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            Text(
                                              service.$2,
                                              textAlign: TextAlign.center,
                                              style: const TextStyle(
                                                fontSize: 12,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 24),
                            activeBookings,
                            if (commerceSection != null) ...[
                              const SizedBox(height: 12),
                              commerceSection!,
                            ],
                            const SizedBox(height: 24),
                            _HomePromo(
                              title: 'Save on your\nnext delivery.',
                              subtitle:
                                  'Book your next parcel delivery in a few taps.',
                              action: 'Send a Parcel →',
                              asset: 'assets/home/promo-parcel.webp',
                              icon: Icons.inventory_2_outlined,
                              onTap: () => onServiceTap(1),
                            ),
                            if (personalSection != null) ...[
                              const SizedBox(height: 18),
                              personalSection!,
                            ],
                            if (onInvite != null) ...[
                              const SizedBox(height: 16),
                              _HomePromo(
                                title: 'Invite friends',
                                subtitle: 'Good things are better shared.',
                                action: 'Share invite \u2192',
                                asset: 'assets/home/invite-friends.webp',
                                icon: Icons.card_giftcard_outlined,
                                onTap: onInvite!,
                              ),
                            ],
                            if (preview && onPreviewSettings != null)
                              TextButton(
                                onPressed: onPreviewSettings,
                                child: const Text('Mock controls'),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeHeaderDelegate extends SliverPersistentHeaderDelegate {
  _HomeHeaderDelegate({required this.extent, required this.child});
  final double extent;
  final Widget child;
  @override
  double get minExtent => extent;
  @override
  double get maxExtent => extent;
  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => child;
  @override
  bool shouldRebuild(covariant _HomeHeaderDelegate oldDelegate) =>
      oldDelegate.extent != extent || oldDelegate.child != child;
}

/// A saved place offered as a ride destination under "Where to?".
class _HomePromo extends StatelessWidget {
  const _HomePromo({
    required this.title,
    required this.subtitle,
    required this.action,
    required this.asset,
    required this.icon,
    required this.onTap,
  });
  final String title, subtitle, action, asset;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final invite = asset.contains('invite');
    final dark = Theme.of(context).brightness == Brightness.dark;
    final foreground = dark ? colors.onSurface : const Color(0xFF082B24);
    return Material(
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: dark
                  ? [colors.surfaceContainerHigh, colors.surfaceContainer]
                  : invite
                  ? [const Color(0xFFFFF5E5), const Color(0xFFF4E5CD)]
                  : [const Color(0xFFE1F2E9), const Color(0xFFBEDFD0)],
            ),
          ),
          padding: const EdgeInsets.all(20),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final large = MediaQuery.textScalerOf(context).scale(14) > 18;
              final copy = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 21,
                      height: 1.1,
                      letterSpacing: -.6,
                      fontWeight: FontWeight.w800,
                      color: foreground,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: foreground.withValues(alpha: .8),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    action,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: dark ? colors.primary : const Color(0xFF006B39),
                    ),
                  ),
                ],
              );
              final art = Image.asset(
                asset,
                width: large ? 96 : constraints.maxWidth * .38,
                height: large ? 96 : 130,
                fit: BoxFit.contain,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) =>
                    Icon(icon, size: 60, color: colors.primary),
              );
              return large
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        copy,
                        Align(alignment: Alignment.centerRight, child: art),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: copy),
                        const SizedBox(width: 8),
                        art,
                      ],
                    );
            },
          ),
        ),
      ),
    );
  }
}

class HomeQuickPlace {
  const HomeQuickPlace({
    required this.label,
    required this.onTap,
    this.isHome = false,
  });
  final String label;
  final VoidCallback onTap;
  final bool isHome;
}

/// Campaigns share one viewport and retain independent navigation.
class _HomeCampaignCarousel extends StatefulWidget {
  const _HomeCampaignCarousel({
    required this.large,
    required this.onServiceTap,
  });
  final bool large;
  final ValueChanged<int> onServiceTap;
  @override
  State<_HomeCampaignCarousel> createState() => _HomeCampaignCarouselState();
}

class _HomeCampaignCarouselState extends State<_HomeCampaignCarousel> {
  static const campaigns = [
    (
      'Good food,\ndelivered.',
      'Enjoy your favourite meals from top restaurants.',
      'Order Food',
      'hero-jollof-chicken.webp',
      3,
    ),
    (
      'Groceries,\ndelivered.',
      'Shop everyday groceries from nearby stores.',
      'Shop Now',
      'hero-groceries.webp',
      4,
    ),
    (
      'Send with\nconfidence.',
      'Get your parcels where they need to go.',
      'Send a Parcel',
      'hero-parcel.webp',
      1,
    ),
  ];
  final _controller = PageController();
  int _page = 0;
  Timer? _timer;
  void _schedule() {
    _timer?.cancel();
    if (MediaQuery.disableAnimationsOf(context)) return;
    _timer = Timer(const Duration(seconds: 6), () {
      if (!mounted || !_controller.hasClients) return;
      if (ModalRoute.of(context)?.isCurrent != true ||
          !TickerMode.of(context)) {
        _schedule();
        return;
      }
      _controller.animateToPage(
        (_page + 1) % campaigns.length,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeInOut,
      );
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context);
        final textWidth = widget.large
            ? constraints.maxWidth - 36
            : constraints.maxWidth * .49 - 18;
        double measure(String text, TextStyle style, double width) {
          final painter = TextPainter(
            text: TextSpan(
              text: text,
              style: DefaultTextStyle.of(context).style.merge(style),
            ),
            textDirection: Directionality.of(context),
            textScaler: scaler,
          )..layout(maxWidth: width);
          final height = painter.height;
          painter.dispose();
          return height;
        }

        var height = constraints.maxWidth / 1.86;
        for (final campaign in campaigns) {
          final contentHeight =
              measure(
                campaign.$1,
                const TextStyle(
                  fontSize: 22,
                  height: 1.08,
                  fontWeight: FontWeight.w800,
                ),
                textWidth,
              ) +
              measure(
                campaign.$2,
                const TextStyle(fontSize: 11.5, height: 1.4),
                textWidth,
              ) +
              (measure(
                        campaign.$3 + ' \u2192',
                        const TextStyle(
                          fontSize: 13,
                          height: 1.2,
                          fontWeight: FontWeight.w700,
                        ),
                        textWidth - 32,
                      ) +
                      16)
                  .clamp(48.0, double.infinity) +
              56;
          if (contentHeight > height) height = contentHeight;
        }
        return Column(
          children: [
            SizedBox(
              height: height,
              child: PageView.builder(
                controller: _controller,
                itemCount: campaigns.length,
                onPageChanged: (page) {
                  setState(() => _page = page);
                  _schedule();
                },
                itemBuilder: (context, index) {
                  final campaign = campaigns[index];
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: ColoredBox(
                      color: const Color(0xFF075D49),
                      child: Stack(
                        children: [
                          const Positioned.fill(
                            child: CustomPaint(
                              painter: _CampaignBackdropPainter(),
                            ),
                          ),
                          if (!widget.large) ...[
                            Positioned(
                              left: constraints.maxWidth * .52,
                              right: -24,
                              bottom: -18,
                              height: height * .35,
                              child: const DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: RadialGradient(
                                    colors: [
                                      Color(0x40001F1B),
                                      Color(0x00001F1B),
                                    ],
                                    radius: .8,
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              top: 0,
                              bottom: 0,
                              left: constraints.maxWidth * .49,
                              right: -constraints.maxWidth * .23,
                              child: ShaderMask(
                                blendMode: BlendMode.dstIn,
                                shaderCallback: (bounds) =>
                                    const LinearGradient(
                                      colors: [
                                        Colors.transparent,
                                        Colors.white,
                                        Colors.white,
                                      ],
                                      stops: [0, .18, 1],
                                    ).createShader(bounds),
                                child: Image.asset(
                                  'assets/home/${campaign.$4}',
                                  fit: BoxFit.cover,
                                  alignment: Alignment.center,
                                  excludeFromSemantics: true,
                                  errorBuilder: (_, _, _) =>
                                      const SizedBox.shrink(),
                                ),
                              ),
                            ),
                          ],
                          Padding(
                            padding: const EdgeInsets.all(18),
                            child: SizedBox(
                              width: textWidth,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    campaign.$1,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 22,
                                      height: 1.08,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    campaign.$2,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      height: 1.4,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  FilledButton(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: Colors.white,
                                      foregroundColor: const Color(0xFF142222),
                                      minimumSize: const Size(0, 40),
                                      tapTargetSize:
                                          MaterialTapTargetSize.padded,
                                      visualDensity: VisualDensity.standard,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                    ),
                                    onPressed: () =>
                                        widget.onServiceTap(campaign.$5),
                                    child: Text(
                                      campaign.$3 + ' →',
                                      style: const TextStyle(
                                        fontSize: 13,
                                        height: 1.2,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < campaigns.length; i++)
                  Semantics(
                    label: 'Campaign ${i + 1} of ${campaigns.length}',
                    selected: i == _page,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: i == _page ? 16 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        color: i == _page
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// Low-contrast grain and soft light connect the copy and product cutout.
class _CampaignBackdropPainter extends CustomPainter {
  const _CampaignBackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF245F5B), Color(0xFF064F40), Color(0xFF003F30)],
          stops: [0, .55, 1],
        ).createShader(bounds),
    );
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(.52, -.45),
          radius: 1.05,
          colors: [Color(0x2960B79B), Color(0x00004B39)],
        ).createShader(bounds),
    );
    final random = math.Random(23);
    final grain = Paint();
    for (var i = 0; i < 1800; i++) {
      grain.color = i.isEven
          ? const Color(0x0CFFFFFF)
          : const Color(0x0D002C23);
      canvas.drawCircle(
        Offset(
          random.nextDouble() * size.width,
          random.nextDouble() * size.height,
        ),
        .2 + random.nextDouble() * .45,
        grain,
      );
    }
    final thread = Paint()
      ..color = const Color(0x07D2EEE1)
      ..style = PaintingStyle.stroke
      ..strokeWidth = .7;
    for (var i = 0; i < 9; i++) {
      final y = size.height * (i / 7);
      canvas.drawPath(
        Path()
          ..moveTo(-20, y)
          ..cubicTo(
            size.width * .2,
            y - 36,
            size.width * .6,
            y + 24,
            size.width + 20,
            y - 40,
          ),
        thread,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CampaignBackdropPainter oldDelegate) => false;
}

class HomeBookingCard extends StatelessWidget {
  const HomeBookingCard({
    super.key,
    required this.title,
    required this.destination,
    required this.onTap,
    this.status,
    this.progress,
    this.symbol = Icons.schedule_outlined,
  });
  final String title, destination;
  final String? status;
  final int? progress;
  final IconData symbol;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(symbol, color: colors.onPrimaryContainer),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (status != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: colors.primaryContainer,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                status!,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: colors.onPrimaryContainer,
                                ),
                              ),
                            ),
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            destination.isEmpty
                                ? 'View your booking'
                                : destination,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                if (progress != null) ...[
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      for (var i = 0; i < 5; i++)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: Container(
                              height: 4,
                              decoration: BoxDecoration(
                                color: i <= progress!
                                    ? colors.primary
                                    : colors.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.local_shipping_outlined,
                        color: colors.primary,
                        size: 20,
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// Keep the approved home palette local to this screen.
class _HomeTheme extends StatelessWidget {
  const _HomeTheme({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final dark = base.brightness == Brightness.dark;
    final primary = dark ? const Color(0xFF78D6A1) : const Color(0xFF00783E);
    final onPrimary = dark ? const Color(0xFF073A22) : Colors.white;
    final scheme = base.colorScheme.copyWith(
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: dark
          ? const Color(0xFF173D2D)
          : const Color(0xFFE3F1E8),
      onPrimaryContainer: dark
          ? const Color(0xFFC7EFD6)
          : const Color(0xFF123E2A),
      surface: dark ? base.colorScheme.surface : Colors.white,
      surfaceContainerLow: dark
          ? base.colorScheme.surfaceContainerLow
          : Colors.white,
      outlineVariant: dark
          ? base.colorScheme.outlineVariant
          : const Color(0xFFE5EBE7),
    );
    return Theme(
      data: base.copyWith(
        colorScheme: scheme,
        textButtonTheme: TextButtonThemeData(
          style: base.textButtonTheme.style?.copyWith(
            foregroundColor: WidgetStatePropertyAll(primary),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: base.filledButtonTheme.style?.copyWith(
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? primary.withValues(alpha: .12)
                  : primary,
            ),
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? primary.withValues(alpha: .5)
                  : onPrimary,
            ),
          ),
        ),
      ),
      child: child,
    );
  }
}
