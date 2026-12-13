import 'package:karryam_chat/karryam_chat.dart';
import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../profile/ui/customer_profile_tab.dart';
import 'customer_home_bottom_nav.dart';
import 'home_service_art.dart';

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
    // The header is teal in both themes, so the status bar is always light.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: IconButtonTheme(
        // Header actions sit in soft round backgrounds on the teal.
        data: IconButtonThemeData(
          style: IconButton.styleFrom(
            backgroundColor: Colors.transparent,
            fixedSize: const Size(48, 48),
            padding: EdgeInsets.zero,
          ),
        ),
        child: ColoredBox(
          color: customerColor(
            context,
            Colors.white,
            role: CustomerColorRole.surface,
          ),
          child: Column(
            children: [
              // Teal header with a soft curved bottom; text and icons are white
              // on it in both themes.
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
                                if (locationLabel != null) InkWell(onTap: onSavedPlaces, child: Text(locationLabel!, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall)),
                                ],),
                              ),
                              IconButton(
                                tooltip: 'Your carts',
                                onPressed: onCarts,
                                icon: Badge(
                                  isLabelVisible: cartCount > 0,
                                  label: Text(
                                    cartCount > 99 ? '99+' : '$cartCount',
                                  ),
                                  backgroundColor: customerColor(
                                    context,
                                    const Color(0xFFBA3B3B),
                                    role: CustomerColorRole.surface,
                                  ),
                                  textColor: customerColor(
                                    context,
                                    Theme.of(context).colorScheme.onSurface,
                                    role: CustomerColorRole.foreground,
                                  ),
                                  child: CustomerIcon(
                                    CustomerSymbol.cart,
                                    color: Theme.of(context).colorScheme.onSurface,
                                    accent: Theme.of(context).colorScheme.onSurface,
                                  ),
                                ),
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
                          _WhereToCard(
                            large: large,
                            onTap: () => onServiceTap(3),
                          ),
                          const SizedBox(height: 16),
                          Material(
                            color: Theme.of(context).colorScheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(14),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: onSearch ?? () => onServiceTap(3),
                              child: const Padding(padding: EdgeInsets.all(14), child: Row(children: [Icon(Icons.search), SizedBox(width: 12), Expanded(child: Text('Search food and groceries'))])),
                            ),
                          ),
                          const SizedBox(height: 24),
                          Wrap(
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
                                  width: large ? 100 : 58,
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
                          ),
                          const SizedBox(height: 24),
                          activeBookings,
                          if (commerceSection != null) ...[
                            const SizedBox(height: 12),
                            commerceSection!,
                          ],
                          if (personalSection != null) ...[
                            const SizedBox(height: 6),
                            personalSection!,
                          ],
                          const SizedBox(height: 24),
                          _HomePromo(
                            title: 'Send a parcel',
                            subtitle: 'Deliver something with care.',
                            action: 'Send now',
                            asset: 'assets/home/promo-parcel.webp',
                            icon: Icons.inventory_2_outlined,
                            onTap: () => onServiceTap(1),
                          ),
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

/// Search-style entry to the ride flow: one calm field, not a hero banner.
/// The banner at the top of home: brand message on the left, the lifestyle
/// photo on the right, and a Order food button that opens ride booking.
class _WhereToCard extends StatelessWidget {
  const _WhereToCard({required this.large, required this.onTap});
  final bool large;
  final VoidCallback onTap;

  static const _navy = Color(0xFF0B1F44);
  static const _mint = Color(0xFFDCF8F4);

  @override
  Widget build(BuildContext context) {
    // The photo is light in both themes, so the text stays navy on it.
    return Semantics(
      container: true,
      label: 'Good food, delivered. Order food.',
      child: ClipRRect(
        key: const ValueKey('home-where-to'),
        borderRadius: BorderRadius.circular(22),
        child: ColoredBox(
          color: _mint,
          child: Stack(
            children: [
              Positioned.fill(
                child: Image.asset(
                  'assets/home/hero-jollof-chicken.webp',
                  fit: BoxFit.cover,
                  alignment: Alignment.centerRight,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
              // Keeps the copy readable where it meets the photo.
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      stops: [0, .45, .62],
                      colors: [
                        Color(0xE6DCF8F4),
                        Color(0x99DCF8F4),
                        Color(0x00DCF8F4),
                      ],
                    ),
                  ),
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: large ? 200 : 176),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 18, 14, 18),
                  child: FractionallySizedBox(
                    widthFactor: large ? 1 : .62,
                    alignment: Alignment.centerLeft,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: 'Good food,\n'),
                              TextSpan(
                                text: 'delivered.',
                                style: TextStyle(color: Color(0xFF00A38C)),
                              ),
                            ],
                          ),
                          style: TextStyle(
                            fontSize: 26,
                            height: 1.12,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.6,
                            color: _navy,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Your favourite meals.',
                          style: TextStyle(fontSize: 14, color: _navy),
                        ),
                        const SizedBox(height: 16),
                        Material(
                          color: _navy,
                          borderRadius: BorderRadius.circular(999),
                          child: InkWell(
                            key: const ValueKey('home-book-ride'),
                            onTap: onTap,
                            borderRadius: BorderRadius.circular(999),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 12,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Book a ride',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                  SizedBox(width: 8),
                                  Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 18,
                                    color: Colors.white,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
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

class _QuickPlaces extends StatelessWidget {
  const _QuickPlaces({required this.places});
  final List<HomeQuickPlace> places;
  @override
  Widget build(BuildContext context) {
    final border = customerColor(
      context,
      const Color(0xFFE1E7E4),
      role: CustomerColorRole.border,
    );
    final ink = customerColor(
      context,
      _ink,
      role: CustomerColorRole.foreground,
    );
    return SingleChildScrollView(
      key: const ValueKey('home-quick-places'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Text(
              'Ride to',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: customerColor(
                  context,
                  _muted,
                  role: CustomerColorRole.foreground,
                ),
              ),
            ),
          ),
          for (var i = 0; i < places.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Material(
              color: customerColor(
                context,
                Colors.white,
                role: CustomerColorRole.surface,
              ),
              shape: StadiumBorder(side: BorderSide(color: border)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: places[i].onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CustomerIcon(
                        places[i].isHome
                            ? CustomerSymbol.home
                            : CustomerSymbol.pin,
                        size: 18,
                        color: ink,
                        accent: ink,
                      ),
                      const SizedBox(width: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 160),
                        child: Text(
                          places[i].label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: ink,
                          ),
                        ),
                      ),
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

/// One service entry: a quiet tinted square with a line icon and a short
/// label underneath. Every tile shares one size so the row reads as a menu.
class _ServiceTile extends StatelessWidget {
  const _ServiceTile({
    required this.title,
    required this.subtitle,
    required this.kind,
    required this.onTap,
  });
  final String title, subtitle, kind;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return Material(
      color: customerColor(
        context,
        Colors.white,
        role: CustomerColorRole.surface,
      ),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 14),
          decoration: BoxDecoration(
            border: Border.all(
              color: customerColor(
                context,
                const Color(0xFFE6ECE8),
                role: CustomerColorRole.border,
              ),
            ),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 76,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: customerColor(
                    context,
                    const Color(0xFFF1F7F5),
                    role: CustomerColorRole.surface,
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Image.asset(
                  'assets/home/$kind.png',
                  width: 56,
                  height: 56,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => HomeServiceArt(kind, width: 72),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: customerColor(
                    context,
                    _ink,
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.35,
                  color: customerColor(
                    context,
                    _muted,
                    role: CustomerColorRole.foreground,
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
            role: CustomerColorRole.foreground,
          ).withValues(alpha: .6),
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
