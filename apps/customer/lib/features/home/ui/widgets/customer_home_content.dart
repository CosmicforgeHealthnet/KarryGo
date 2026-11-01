import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../profile/ui/customer_profile_tab.dart';
import 'customer_home_bottom_nav.dart';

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
                          fontSize: 26,
                          height: 1.2,
                          letterSpacing: -.6,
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
                      _WhereToField(onTap: () => onServiceTap(0)),
                      if (quickPlaces.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _QuickPlaces(places: quickPlaces),
                      ],
                      const SizedBox(height: 32),
                      Text(
                        'Services',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.2,
                          color: customerColor(
                            context,
                            _ink,
                            role: CustomerColorRole.foreground,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          const services = [
                            (0, 'Ride', CustomerSymbol.car, 'ride'),
                            (1, 'Parcel', CustomerSymbol.parcel, 'parcel'),
                            (3, 'Food', CustomerSymbol.food, 'food'),
                            (4, 'Groceries', CustomerSymbol.shop, 'shop'),
                            (2, 'Truck', CustomerSymbol.truck, 'truck'),
                          ];
                          final columns = large
                              ? 3
                              : constraints.maxWidth < 300
                              ? 4
                              : 5;
                          const gap = 8.0;
                          final width =
                              (constraints.maxWidth - gap * (columns - 1)) /
                              columns;
                          return Wrap(
                            spacing: gap,
                            runSpacing: 16,
                            children: [
                              for (final service in services)
                                SizedBox(
                                  width: width,
                                  child: _ServiceTile(
                                    key: ValueKey('home-service-${service.$4}'),
                                    label: service.$2,
                                    symbol: service.$3,
                                    onTap: () => onServiceTap(service.$1),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 16),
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
class _WhereToField extends StatelessWidget {
  const _WhereToField({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    final ink = customerColor(
      context,
      _ink,
      role: CustomerColorRole.foreground,
    );
    return Semantics(
      button: true,
      label: 'Where to? Book a ride now',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: customerColor(
                context,
                const Color(0x0F092339),
                role: CustomerColorRole.shadow,
              ),
              blurRadius: 12,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Material(
          key: const ValueKey('home-where-to'),
          color: customerColor(
            context,
            Colors.white,
            role: CustomerColorRole.surface,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(
              color: customerColor(
                context,
                const Color(0xFFE1E7E4),
                role: CustomerColorRole.border,
              ),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                child: Row(
                  children: [
                    CustomerIcon(
                      CustomerSymbol.search,
                      size: 22,
                      color: ink,
                      accent: ink,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Where to?',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: customerColor(
                            context,
                            _muted,
                            role: CustomerColorRole.foreground,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: _subtleFill(context),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CustomerIcon(
                            CustomerSymbol.clock,
                            size: 16,
                            color: ink,
                            accent: ink,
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
    super.key,
    required this.label,
    required this.symbol,
    required this.onTap,
  });
  final String label;
  final CustomerSymbol symbol;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final ink = customerColor(
      context,
      _ink,
      role: CustomerColorRole.foreground,
    );
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _subtleFill(context),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: CustomerIcon(
                  symbol,
                  size: 26,
                  color: ink,
                  accent: customerColor(
                    context,
                    const Color(0xFF007C70),
                    role: CustomerColorRole.foreground,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                  color: ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Quiet fill for chips and icon wells; kept distinct from card surfaces in
/// both themes.
Color _subtleFill(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFF2B2E33)
    : const Color(0xFFF1F4F3);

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
    child: Material(
      color: customerColor(
        context,
        const Color(0xFFEDF5F1),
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
              CustomerIcon(
                CustomerSymbol.trips,
                color: customerColor(
                  context,
                  Color(0xFF357463),
                  role: CustomerColorRole.foreground,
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
