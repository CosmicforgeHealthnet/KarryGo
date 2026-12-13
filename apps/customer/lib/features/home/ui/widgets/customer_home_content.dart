import 'dart:async';
import 'package:karryam_chat/karryam_chat.dart';
import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../profile/ui/customer_profile_tab.dart';
import 'customer_home_bottom_nav.dart';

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
  final VoidCallback? onInvite, onSupport, onSearch;
  final VoidCallback? onPreviewSettings,
      onNotifications,
      onProfile,
      onTrips,
      onSavedPlaces,
      onCarts;
  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(14) > 20;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Match the status bar to the current theme.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: IconButtonTheme(
        // Flat header actions retain accessible touch targets.
        data: IconButtonThemeData(
          style: IconButton.styleFrom(
            backgroundColor: Colors.transparent,
            fixedSize: const Size(48, 48),
            padding: EdgeInsets.zero,
          ),
        ),
        child: ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Column(
            children: [
              // Fixed personalized header.
              Container(
                key: const ValueKey('home-fixed-header'),
                color: Theme.of(context).scaffoldBackgroundColor,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 12, 12),
                    child: IconTheme.merge(
                      data: IconThemeData(color: Theme.of(context).colorScheme.onSurface),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              InkWell(
                                key: const ValueKey('home-profile-button'),
                                onTap: onProfile,
                                customBorder: const CircleBorder(),
                                child: CustomerProfileAvatar(
                                  key: const ValueKey('home-profile-avatar'),
                                  photoUrl: profilePhotoUrl,
                                  size: 40,
                                  borderRadius: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [Text(
                                  firstName.trim().isEmpty
                                      ? 'Hi there'
                                      : 'Hi, ${firstName.trim()}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 18,
                                    color: Theme.of(context).colorScheme.onSurface,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -.6,
                                  ),
                                ),
                                InkWell(onTap: onSavedPlaces, child: Text(locationLabel ?? 'Set location', maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall)),
                                ],),
                              ),
                              if (ChatHubScope.maybeOf(context)
                                  case final chat?)
                                ListenableBuilder(
                                  listenable: chat,
                                  // Only while signed in to chat; the header is tight on small phones.
                                  builder: (_, _) => chat.inbox == null
                                      ? const SizedBox.shrink()
                                      : ChatHeaderButton(
                                          hub: chat,
                                          color: Theme.of(context).colorScheme.onSurface,
                                        ),
                                ),
                              IconButton(
                                key: const ValueKey('home-alerts-button'),
                                tooltip: 'Notifications',
                                onPressed: onNotifications,
                                icon: Badge(
                                  key: const ValueKey('home-alerts-badge'),
                                  isLabelVisible: alertCount > 0,
                                  label: Text(alertBadgeLabel(alertCount)),
                                  child: CustomerIcon(
                                    CustomerSymbol.bell,
                                    color: Theme.of(context).colorScheme.onSurface,
                                    accent: Theme.of(context).colorScheme.onSurface,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Your carts',
                                onPressed: onCarts,
                                icon: Badge(
                                  isLabelVisible: cartCount > 0,
                                  label: Text(
                                    cartCount > 99 ? '99+' : '$cartCount',
                                  ),
                                  backgroundColor: const Color(0xFFBA3B3B),
                                  textColor: Colors.white,
                                  child: CustomerIcon(
                                    CustomerSymbol.cart,
                                    color: Theme.of(context).colorScheme.onSurface,
                                    accent: Theme.of(context).colorScheme.onSurface,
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
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: RefreshIndicator(
                      onRefresh: onRefresh ?? () async {},
                      child: ListView(
                        key: const PageStorageKey('customer-home-scroll'),
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                        children: [
                          _HomeCampaignCarousel(
                            large: large,
                            onServiceTap: onServiceTap,
                          ),
                          const SizedBox(height: 16),
                          Material(
                            color: Theme.of(context).colorScheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(14),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: onSearch ?? () => onServiceTap(3),
                              child: const Padding(padding: EdgeInsets.all(14), child: Row(children: [Icon(Icons.search), SizedBox(width: 12), Expanded(child: Text('Search meals, products, stores...')), SizedBox(width: 8), Icon(Icons.tune_rounded)])),
                            ),
                          ),
                          const SizedBox(height: 24),
                          LayoutBuilder(builder: (context, constraints) => Wrap(
                            spacing: 8,
                            runSpacing: 12,
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              for (final service in const [
                                (0, 'Ride', Icons.directions_car_outlined),
                                (3, 'Food', Icons.restaurant_outlined),
                                (4, 'Groceries', Icons.shopping_basket_outlined),
                                (1, 'Parcel', Icons.inventory_2_outlined),
                                (2, 'Truck', Icons.local_shipping_outlined),
                              ])
                                SizedBox(
                                  width: (constraints.maxWidth - (large ? 16 : 32)) / (large ? 3 : 5),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(14),
                                    onTap: () => onServiceTap(service.$1),
                                    child: Column(
                                      children: [
                                        Container(
                                          height: 56,
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: Theme.of(context).colorScheme.primary.withValues(alpha: .09),
                                            borderRadius: BorderRadius.circular(14),
                                          ),
                                          child: Icon(service.$3, color: Theme.of(context).colorScheme.primary, size: 26),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(service.$2, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          )),
                          const SizedBox(height: 24),
                          activeBookings,
                          if (commerceSection != null) ...[
                            const SizedBox(height: 12),
                            commerceSection!,
                          ],
                          const SizedBox(height: 24),
                          _HomePromo(
                            title: 'Save on your next delivery.',
                            subtitle: 'Explore parcel delivery options.',
                            action: 'Send a Parcel →',
                            asset: 'assets/home/promo-parcel.webp',
                            icon: Icons.inventory_2_outlined,
                            onTap: () => onServiceTap(1),
                          ),
                          if (personalSection != null) ...[
                            const SizedBox(height: 6),
                            personalSection!,
                          ],
                          if (onInvite != null) ...[
                            const SizedBox(height: 16),
                            _HomePromo(
                              title: 'Invite friends',
                              subtitle: 'Share Karryam with your friends.',
                              action: 'Invite now',
                              asset: 'assets/home/invite-friends.webp',
                              icon: Icons.card_giftcard_outlined,
                              onTap: onInvite!,
                            ),
                          ],
                          if (onSupport != null) ...[
                            const SizedBox(height: 16),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.shield_outlined),
                              title: const Text('Safety and support'),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: onSupport,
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
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A saved place offered as a ride destination under "Where to?".
class _HomePromo extends StatelessWidget {
  const _HomePromo({required this.title, required this.subtitle, required this.action, required this.asset, required this.icon, required this.onTap});
  final String title, subtitle, action, asset;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.primaryContainer,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: colors.onPrimaryContainer)),
              const SizedBox(height: 4),
              Text(subtitle, style: TextStyle(color: colors.onPrimaryContainer)),
              const SizedBox(height: 8),
              Text(action, style: TextStyle(fontWeight: FontWeight.w700, color: colors.onPrimaryContainer)),
            ])),
            const SizedBox(width: 12),
            Image.asset(asset, width: 88, height: 88, fit: BoxFit.contain, errorBuilder: (_, _, _) => Icon(icon, size: 48, color: colors.onPrimaryContainer)),
          ]),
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
  const _HomeCampaignCarousel({required this.large, required this.onServiceTap});
  final bool large;
  final ValueChanged<int> onServiceTap;
  @override
  State<_HomeCampaignCarousel> createState() => _HomeCampaignCarouselState();
}

class _HomeCampaignCarouselState extends State<_HomeCampaignCarousel> {
  static const campaigns = [
    ('Good food,\ndelivered.', 'Enjoy your favourite meals from top restaurants.', 'Order Food', 'hero-jollof-chicken.webp', 3),
    ('Fresh essentials,\ndelivered.', 'Shop everyday groceries from nearby stores.', 'Shop Now', 'hero-groceries.webp', 4),
    ('Send with\nconfidence.', 'Get your parcels where they need to go.', 'Send a Parcel', 'hero-parcel.webp', 1),
  ];
  final _controller = PageController();
  int _page = 0;
  Timer? _timer;
  void _schedule() {
    _timer?.cancel();
    if (MediaQuery.disableAnimationsOf(context)) return;
    _timer = Timer(const Duration(seconds: 6), () {
      if (!mounted || !_controller.hasClients) return;
      if (ModalRoute.of(context)?.isCurrent != true || !TickerMode.of(context)) {
        _schedule();
        return;
      }
      _controller.animateToPage((_page + 1) % campaigns.length,
        duration: const Duration(milliseconds: 350), curve: Curves.easeInOut);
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
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return Column(children: [
      SizedBox(
        height: widget.large ? 220 + (scale - 1) * 110 : 190,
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
                child: Stack(children: [
                  Positioned.fill(child: Image.asset('assets/home/${campaign.$4}',
                    fit: BoxFit.cover, alignment: Alignment.centerRight,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink())),
                  const Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [Color(0xFF075D49), Color(0xDD075D49), Color(0x00075D49)], stops: [0, .48, .85])))),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: FractionallySizedBox(
                      widthFactor: widget.large ? 1 : .64,
                      alignment: Alignment.centerLeft,
                      child: Column(mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(campaign.$1, style: const TextStyle(color: Colors.white, fontSize: 24, height: 1.08, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 6),
                          Text(campaign.$2, style: const TextStyle(color: Colors.white, fontSize: 12)),
                          const SizedBox(height: 10),
                          FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: const Color(0xFF075D49), minimumSize: const Size(0, 48), padding: const EdgeInsets.symmetric(horizontal: 12)),
                            onPressed: () => widget.onServiceTap(campaign.$5),
                            child: Text(campaign.$3 + ' →', style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                        ]),
                    ),
                  ),
                ]),
              ),
            );
          },
        ),
      ),
      const SizedBox(height: 10),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < campaigns.length; i++)
          Semantics(label: 'Campaign ${i + 1} of ${campaigns.length}', selected: i == _page,
            child: AnimatedContainer(duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: i == _page ? 16 : 6, height: 6,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(8),
                color: i == _page ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outlineVariant))),
      ]),
    ]);
  }
}

class HomeBookingCard extends StatelessWidget {
  const HomeBookingCard({
    super.key,
    required this.title,
    required this.destination,
    required this.onTap,
  });
  final String title, destination;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    // In-progress work: a neutral card with a blue status icon. Green is
    // kept for things that are done.
    child: Material(
      color: customerColor(
        context,
        Colors.white,
        role: CustomerColorRole.surface,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: customerColor(
            context,
            const Color(0xFFDDE5EC),
            role: CustomerColorRole.border,
          ),
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFF2F6FDE).withValues(alpha: .12),
                  shape: BoxShape.circle,
                ),
                child: CustomerIcon(
                  CustomerSymbol.clock,
                  size: 20,
                  color: customerColor(
                    context,
                    const Color(0xFF2F6FDE),
                    role: CustomerColorRole.foreground,
                  ),
                  accent: customerColor(
                    context,
                    const Color(0xFF2F6FDE),
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: customerColor(
                          context,
                          _ink,
                          role: CustomerColorRole.foreground,
                        ),
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      destination.isEmpty ? 'View your booking' : destination,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: customerColor(
                          context,
                          _muted,
                          role: CustomerColorRole.foreground,
                        ),
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
              CustomerIcon(
                CustomerSymbol.arrow,
                color: customerColor(
                  context,
                  _ink,
                  role: CustomerColorRole.foreground,
                ),
                size: 19,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
