import 'dart:async';
import 'dart:math' as math;
import 'package:karryam_chat/karryam_chat.dart';
import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../profile/ui/customer_profile_tab.dart';
import 'customer_home_bottom_nav.dart';
import 'home_glass.dart';
import 'home_header_icons.dart';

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
                24 +
                math.max(
                  52.0,
                  scaler.scale(19) * 1.2 +
                      2 +
                      math.max(scaler.scale(14) * 1.3, 18),
                ))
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
                        extent: headerExtent + _HeaderFade.height,
                        // Frosted glass that fades out at the bottom: no line.
                        child: Column(
                          children: [
                            Expanded(
                              child: HomeGlassSurface(
                                showLine: false,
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
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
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
                                                  customBorder:
                                                      const CircleBorder(),
                                                  child: CustomerProfileAvatar(
                                                    key: const ValueKey(
                                                      'home-profile-avatar',
                                                    ),
                                                    photoUrl: profilePhotoUrl,
                                                    size: 46,
                                                    borderRadius: 23,
                                                  ),
                                                ),
                                                const SizedBox(width: 12),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Text(
                                                        firstName.trim().isEmpty
                                                            ? 'Hi there'
                                                            : 'Hi, ${firstName.trim()}',
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 19,
                                                          height: 1.2,
                                                          color:
                                                              Theme.of(context)
                                                                  .colorScheme
                                                                  .onSurface,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          letterSpacing: -.4,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 2),
                                                      InkWell(
                                                        onTap: onSavedPlaces,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              8,
                                                            ),
                                                        child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            const Icon(
                                                              Icons.location_on,
                                                              size: 16,
                                                              color: Color(
                                                                0xFF1E9E5A,
                                                              ),
                                                            ),
                                                            const SizedBox(
                                                              width: 3,
                                                            ),
                                                            Flexible(
                                                              child: Text(
                                                                locationLabel ??
                                                                    'Set location',
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style: TextStyle(
                                                                  fontSize: 14,
                                                                  height: 1.3,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w500,
                                                                  color: Theme.of(
                                                                    context,
                                                                  ).colorScheme.onSurface,
                                                                ),
                                                              ),
                                                            ),
                                                            Icon(
                                                              Icons
                                                                  .keyboard_arrow_down_rounded,
                                                              size: 18,
                                                              color:
                                                                  Theme.of(
                                                                        context,
                                                                      )
                                                                      .colorScheme
                                                                      .onSurface,
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                if (onMockMessages != null)
                                                  _HeaderAction(
                                                    child: IconButton(
                                                      tooltip: 'Messages',
                                                      onPressed: onMockMessages,
                                                      icon: const HeaderGlyph(
                                                        HeaderGlyphKind.chat,
                                                      ),
                                                    ),
                                                  )
                                                else if (ChatHubScope.maybeOf(
                                                      context,
                                                    )
                                                    case final chat?)
                                                  ListenableBuilder(
                                                    listenable: chat,
                                                    // Only while signed in to chat; the header is tight on small phones.
                                                    builder: (_, _) =>
                                                        chat.inbox == null
                                                        ? const SizedBox.shrink()
                                                        : _HeaderAction(
                                                            child: ChatHeaderButton(
                                                              hub: chat,
                                                              glyph: const HeaderGlyph(
                                                                HeaderGlyphKind
                                                                    .chat,
                                                              ),
                                                              color:
                                                                  Theme.of(
                                                                        context,
                                                                      )
                                                                      .colorScheme
                                                                      .onSurface,
                                                            ),
                                                          ),
                                                  ),
                                                _HeaderAction(
                                                  child: IconButton(
                                                    key: const ValueKey(
                                                      'home-alerts-button',
                                                    ),
                                                    tooltip: alertCount > 0
                                                        ? 'Notifications, ${alertBadgeLabel(alertCount)} unread'
                                                        : 'Notifications',
                                                    onPressed: onNotifications,
                                                    icon: Badge(
                                                      key: const ValueKey(
                                                        'home-alerts-badge',
                                                      ),
                                                      isLabelVisible:
                                                          alertCount > 0,
                                                      smallSize: 8,
                                                      backgroundColor:
                                                          const Color(
                                                            0xFFE5484D,
                                                          ),
                                                      child: const HeaderGlyph(
                                                        HeaderGlyphKind.bell,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                _HeaderAction(
                                                  child: IconButton(
                                                    tooltip: 'Your carts',
                                                    onPressed: onCarts,
                                                    icon: Badge(
                                                      isLabelVisible:
                                                          cartCount > 0,
                                                      label: Text(
                                                        cartCount > 99
                                                            ? '99+'
                                                            : '$cartCount',
                                                      ),
                                                      backgroundColor:
                                                          const Color(
                                                            0xFFE5484D,
                                                          ),
                                                      textColor: Colors.white,
                                                      child: const HeaderGlyph(
                                                        HeaderGlyphKind.cart,
                                                      ),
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
                            const _HeaderFade(),
                          ],
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        0,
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
                            DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(28),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x14000000),
                                    blurRadius: 18,
                                    offset: Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Material(
                                key: const ValueKey('home-search-field'),
                                color: Theme.of(context).colorScheme.surface,
                                borderRadius: BorderRadius.circular(28),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(28),
                                  onTap: onSearch ?? () => onServiceTap(3),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.search,
                                          size: 24,
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurface,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 17,
                                            ),
                                            child: Text(
                                              'Search meals, products, stores...',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 14,
                                                color: Theme.of(
                                                  context,
                                                ).colorScheme.onSurfaceVariant,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Icon(
                                          key: const ValueKey(
                                            'home-search-filter',
                                          ),
                                          Icons.tune_rounded,
                                          size: 24,
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurface,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 24),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final dark =
                                    Theme.of(context).brightness ==
                                    Brightness.dark;
                                // Colours sampled from the approved reference.
                                final tile = dark
                                    ? const Color(0xFF15281F)
                                    : const Color(0xFFEBF4EF);
                                final ink = dark
                                    ? const Color(0xFF4CC38A)
                                    : const Color(0xFF037A3D);
                                final label = dark
                                    ? Theme.of(context).colorScheme.onSurface
                                    : const Color(0xFF0B0D0C);
                                final perRow = large ? 3 : 5;
                                const gap = 10.0;
                                final width =
                                    (constraints.maxWidth -
                                        gap * (perRow - 1)) /
                                    perRow;
                                return Wrap(
                                  spacing: gap,
                                  runSpacing: gap,
                                  children: [
                                    for (final service in const [
                                      (0, 'Ride', Icons.directions_car),
                                      (3, 'Food', Icons.restaurant),
                                      (4, 'Groceries', Icons.shopping_basket),
                                      (
                                        1,
                                        'Parcel',
                                        CupertinoIcons.cube_box_fill,
                                      ),
                                      (2, 'Truck', Icons.local_shipping),
                                    ])
                                      SizedBox(
                                        width: width,
                                        child: Material(
                                          color: tile,
                                          borderRadius: BorderRadius.circular(
                                            18,
                                          ),
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(
                                              18,
                                            ),
                                            key: service.$1 == 0
                                                ? const ValueKey(
                                                    'home-book-ride',
                                                  )
                                                : ValueKey(
                                                    'home-service-${service.$1}',
                                                  ),
                                            onTap: () =>
                                                onServiceTap(service.$1),
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                    4,
                                                    14,
                                                    4,
                                                    12,
                                                  ),
                                              child: Column(
                                                children: [
                                                  Icon(
                                                    service.$3,
                                                    color: ink,
                                                    size: 30,
                                                  ),
                                                  const SizedBox(height: 8),
                                                  FittedBox(
                                                    fit: BoxFit.scaleDown,
                                                    child: Text(
                                                      service.$2,
                                                      maxLines: 1,
                                                      style: TextStyle(
                                                        fontSize: 13,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                        color: label,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                );
                              },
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

/// A white round button with a soft shadow, as in the home header.
class _HeaderAction extends StatelessWidget {
  const _HeaderAction({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surface,
          shape: BoxShape.circle,
          boxShadow: const [
            BoxShadow(
              color: Color(0x14000000),
              blurRadius: 14,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: SizedBox.square(
          dimension: 46,
          child: IconTheme.merge(
            data: IconThemeData(color: scheme.onSurface),
            child: Center(child: child),
          ),
        ),
      ),
    );
  }
}

/// A soft fade under the home header, in place of a hard line.
class _HeaderFade extends StatelessWidget {
  const _HeaderFade();
  static const height = 12.0;

  @override
  Widget build(BuildContext context) {
    final tint = Theme.of(context).scaffoldBackgroundColor;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                tint.withValues(alpha: dark ? .82 : .86),
                tint.withValues(alpha: 0),
              ],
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
        // Text owns the left half and the photo the right half, so the two
        // never overlap. With large text the photo steps aside entirely.
        const pad = 20.0;
        final textWidth = widget.large
            ? constraints.maxWidth - pad * 2
            : constraints.maxWidth * .5 - pad;
        const titleStyle = TextStyle(
          color: Colors.white,
          fontSize: 28,
          height: 1.08,
          fontWeight: FontWeight.w800,
          letterSpacing: -.4,
        );
        const bodyStyle = TextStyle(
          color: Color(0xE6FFFFFF),
          fontSize: 13.5,
          height: 1.4,
        );
        const buttonStyle = TextStyle(
          fontSize: 14.5,
          height: 1.2,
          fontWeight: FontWeight.w700,
        );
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

        var height = constraints.maxWidth / 1.85;
        for (final campaign in campaigns) {
          final contentHeight =
              measure(campaign.$1, titleStyle, textWidth) +
              8 +
              measure(campaign.$2, bodyStyle, textWidth) +
              14 +
              (measure(campaign.$3, buttonStyle, textWidth - 60) + 20).clamp(
                48.0,
                double.infinity,
              ) +
              pad * 2;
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
                    borderRadius: BorderRadius.circular(22),
                    child: Stack(
                      children: [
                        const Positioned.fill(
                          child: CustomPaint(
                            painter: _CampaignBackdropPainter(),
                          ),
                        ),
                        if (!widget.large)
                          // The plate's top rim stays inside the card; only its
                          // right side and bottom run off the edge.
                          Positioned(
                            top: height * .05,
                            bottom: -height * .2,
                            left: constraints.maxWidth * .54,
                            right: -constraints.maxWidth * .6,
                            child: Image.asset(
                              'assets/home/${campaign.$4}',
                              fit: BoxFit.contain,
                              alignment: Alignment.centerLeft,
                              excludeFromSemantics: true,
                              errorBuilder: (_, _, _) =>
                                  const SizedBox.shrink(),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.all(pad),
                          child: SizedBox(
                            width: textWidth,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(campaign.$1, style: titleStyle),
                                const SizedBox(height: 8),
                                Text(campaign.$2, style: bodyStyle),
                                const SizedBox(height: 14),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: const Color(0xFF10201C),
                                    minimumSize: const Size(0, 44),
                                    shape: const StadiumBorder(),
                                    elevation: 0,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                    ),
                                  ),
                                  onPressed: () =>
                                      widget.onServiceTap(campaign.$5),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          campaign.$3,
                                          style: buttonStyle,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      const Icon(
                                        Icons.arrow_forward_rounded,
                                        size: 18,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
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

/// The banner's deep-green gradient with one soft light at the top left.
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
          colors: [Color(0xFF13664F), Color(0xFF0B5642), Color(0xFF074536)],
          stops: [0, .5, 1],
        ).createShader(bounds),
    );
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-.55, -.6),
          radius: .9,
          colors: [Color(0x1FFFFFFF), Color(0x00FFFFFF)],
        ).createShader(bounds),
    );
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
