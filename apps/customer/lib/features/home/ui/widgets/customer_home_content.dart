import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../profile/ui/customer_profile_tab.dart';
import '../../../../shared/design/customer_journey.dart' show journeyTeal;
import 'customer_home_bottom_nav.dart';
import 'home_service_art.dart';

const _ink = Color(0xFF092339),
    _paper = Color(0xFFF8FAF8),
    _muted = Color(0xFF677784);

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
    this.cartCount = 0,
    this.alertCount = 0,
    this.profilePhotoUrl,
    this.quickPlaces = const [],
  });
  final String firstName;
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
  final VoidCallback? onPreviewSettings,
      onNotifications,
      onProfile,
      onTrips,
      onSavedPlaces,
      onCarts;
  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(14) > 20;
    return ColoredBox(
      color: customerColor(context, _paper, role: CustomerColorRole.surface),
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Container(
              key: const ValueKey('home-fixed-header'),
              padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
              color: customerColor(
                context,
                _paper,
                role: CustomerColorRole.surface,
              ),
              child: Row(
                children: [
                  ClipRect(
                    child: SizedBox(
                      width: 30,
                      height: 30 * 304 / 371,
                      child: OverflowBox(
                        alignment: Alignment.centerLeft,
                        minWidth: 30 * 1221 / 371,
                        maxWidth: 30 * 1221 / 371,
                        child: Image.asset(
                          'assets/branding/karryam-logo.png',
                          width: 30 * 1221 / 371,
                          excludeFromSemantics: true,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      'Karryam',
                      style: TextStyle(
                        fontSize: 22,
                        color: customerColor(
                          context,
                          _ink,
                          role: CustomerColorRole.foreground,
                        ),
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.6,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Your carts',
                    onPressed: onCarts,
                    icon: Badge(
                      isLabelVisible: cartCount > 0,
                      label: Text(cartCount > 99 ? '99+' : '$cartCount'),
                      backgroundColor: customerColor(
                        context,
                        const Color(0xFFBA3B3B),
                        role: CustomerColorRole.surface,
                      ),
                      textColor: customerColor(
                        context,
                        Colors.white,
                        role: CustomerColorRole.foreground,
                      ),
                      child: const CustomerIcon(CustomerSymbol.cart),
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
                      child: const CustomerIcon(CustomerSymbol.bell),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('home-profile-button'),
                    tooltip: 'Profile',
                    onPressed: onProfile,
                    icon: CustomerProfileAvatar(
                      key: const ValueKey('home-profile-avatar'),
                      photoUrl: profilePhotoUrl,
                      size: 32,
                      borderRadius: 16,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: ListView(
                    key: const PageStorageKey('customer-home-scroll'),
                    padding: const EdgeInsets.fromLTRB(20, 22, 20, 28),
                    children: [
                      Text(
                        firstName.trim().isEmpty
                            ? 'Welcome to Karryam.'
                            : 'Good to see you, ${firstName.trim()}.',
                        style: TextStyle(
                          fontSize: 14,
                          color: customerColor(
                            context,
                            _muted,
                            role: CustomerColorRole.foreground,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'What do you need today?',
                        style: TextStyle(
                          fontSize: 29,
                          height: 1.17,
                          letterSpacing: -.9,
                          color: customerColor(
                            context,
                            _ink,
                            role: CustomerColorRole.foreground,
                          ),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 24),
                      activeBookings,
                      _WhereToCard(large: large, onTap: () => onServiceTap(0)),
                      if (quickPlaces.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _QuickPlaces(places: quickPlaces),
                      ],
                      const SizedBox(height: 22),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          const services = [
                            (1, 'Send a parcel', 'Door to door', 'parcel'),
                            (3, 'Order food', 'Find your favourites', 'food'),
                            (
                              4,
                              'Shop groceries',
                              'Your everyday essentials',
                              'shop',
                            ),
                            (
                              2,
                              'Book a truck',
                              'Room for bigger things',
                              'truck',
                            ),
                          ];
                          return Column(
                            children: [
                              for (
                                var i = 0;
                                i < services.length;
                                i += large ? 1 : 2
                              )
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        for (
                                          var j = i;
                                          j < (large ? i + 1 : i + 2);
                                          j++
                                        ) ...[
                                          if (j > i) const SizedBox(width: 12),
                                          Expanded(
                                            child: _ServiceTile(
                                              title: services[j].$2,
                                              subtitle: services[j].$3,
                                              kind: services[j].$4,
                                              onTap: () =>
                                                  onServiceTap(services[j].$1),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                      if (commerceSection != null) ...[
                        const SizedBox(height: 10),
                        commerceSection!,
                      ],
                      const SizedBox(height: 18),
                      if (personalSection != null)
                        personalSection!
                      else
                        _Shortcut(
                          title: 'Your saved places',
                          subtitle: 'Keep your usual stops close.',
                          symbol: CustomerSymbol.pin,
                          onTap: onSavedPlaces ?? onProfile,
                        ),
                      const SizedBox(height: 16),
                      _Shortcut(
                        title: 'Your activity',
                        subtitle: 'Track, review or book again.',
                        symbol: CustomerSymbol.trips,
                        onTap: onTrips,
                      ),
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
          ],
        ),
      ),
    );
  }
}

/// A saved place offered as a ride destination under "Where to?".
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
/// The ride entry at the top of home: a photo hero with the title and a
/// destination bar laid over a navy fade.
class _WhereToCard extends StatelessWidget {
  const _WhereToCard({required this.large, required this.onTap});
  final bool large;
  final VoidCallback onTap;

  static const _navy = Color(0xFF092339);

  @override
  Widget build(BuildContext context) {
    final ink = customerColor(
      context,
      _navy,
      role: CustomerColorRole.foreground,
    );
    final bar = customerColor(
      context,
      Colors.white,
      role: CustomerColorRole.surface,
    );
    final chip = customerColor(
      context,
      const Color(0xFFEFF3F6),
      role: CustomerColorRole.brandSurface,
    );
    final teal = customerColor(
      context,
      journeyTeal,
      role: CustomerColorRole.foreground,
    );
    return Semantics(
      button: true,
      label: 'Book a ride. Where to?',
      child: ClipRRect(
        key: const ValueKey('home-where-to'),
        borderRadius: BorderRadius.circular(22),
        child: Material(
          color: _navy,
          child: InkWell(
            onTap: onTap,
            child: Stack(
              children: [
                Positioned.fill(
                  child: Image.asset(
                    'assets/onboarding/ride.png',
                    fit: BoxFit.cover,
                    alignment: const Alignment(0, -0.85),
                    excludeFromSemantics: true,
                  ),
                ),
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0, .35, 1],
                        colors: [
                          Color(0x00092339),
                          Color(0x33092339),
                          Color(0xF2092339),
                        ],
                      ),
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: large ? 200 : 236),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 18, 14, 14),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(height: large ? 40 : 96),
                        const Text(
                          'Book a ride',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.5,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'A driver at your door in minutes.',
                          style: TextStyle(
                            fontSize: 14,
                            color: Color(0xE6FFFFFF),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Container(
                          constraints: const BoxConstraints(minHeight: 52),
                          padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                          decoration: BoxDecoration(
                            color: bar,
                            border:
                                Theme.of(context).brightness == Brightness.dark
                                ? Border.all(color: const Color(0x2EFFFFFF))
                                : null,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            children: [
                              CustomerIcon(
                                CustomerSymbol.pin,
                                size: 22,
                                color: teal,
                                accent: teal,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Where to?',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w600,
                                    color: ink,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: chip,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CustomerIcon(
                                      CustomerSymbol.clock,
                                      size: 16,
                                      color: ink,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'Now',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: ink,
                                      ),
                                    ),
                                  ],
                                ),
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
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
          decoration: BoxDecoration(
            border: Border.all(
              color: customerColor(
                context,
                const Color(0xFFE6ECE8),
                role: CustomerColorRole.border,
              ),
            ),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: HomeServiceArt(kind, width: 112),
              ),
              const SizedBox(height: 4),
              Text(
                title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: customerColor(
                    context,
                    _ink,
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
              const SizedBox(height: 7),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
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

class _Shortcut extends StatelessWidget {
  const _Shortcut({
    required this.title,
    required this.subtitle,
    required this.symbol,
    this.onTap,
  });
  final String title, subtitle;
  final CustomerSymbol symbol;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: customerColor(
      context,
      Colors.white,
      role: CustomerColorRole.surface,
    ),
    borderRadius: BorderRadius.circular(20),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            CustomerIcon(symbol),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: customerColor(
                        context,
                        _ink,
                        role: CustomerColorRole.foreground,
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 14,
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
            const CustomerIcon(CustomerSymbol.arrow, size: 20),
          ],
        ),
      ),
    ),
  );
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
