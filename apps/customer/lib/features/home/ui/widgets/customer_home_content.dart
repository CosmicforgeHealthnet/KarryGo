import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_icons.dart';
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
  });
  final String firstName;
  final ValueChanged<int> onServiceTap;
  final Widget activeBookings;
  final Widget? personalSection, commerceSection;
  final bool preview;
  final int cartCount;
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
                    tooltip: 'Notifications',
                    onPressed: onNotifications,
                    icon: const CustomerIcon(CustomerSymbol.bell),
                  ),
                  IconButton(
                    tooltip: 'Profile',
                    onPressed: onProfile,
                    icon: const CustomerIcon(CustomerSymbol.person),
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
                      const SizedBox(height: 22),
                      activeBookings,
                      Material(
                        color: customerColor(
                          context,
                          const Color(0xFFE5F1EC),
                          role: CustomerColorRole.brandSurface,
                        ),
                        borderRadius: BorderRadius.circular(24),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => onServiceTap(0),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 18, 12, 18),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Where to?',
                                        style: TextStyle(
                                          fontSize: 26,
                                          fontWeight: FontWeight.w700,
                                          color: customerColor(
                                            context,
                                            _ink,
                                            role: CustomerColorRole.foreground,
                                          ),
                                          letterSpacing: -.6,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          Text(
                                            'Book a ride',
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w600,
                                              color: customerColor(
                                                context,
                                                _ink,
                                                role: CustomerColorRole
                                                    .foreground,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          const CustomerIcon(
                                            CustomerSymbol.arrow,
                                            size: 19,
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                HomeServiceArt('car', width: large ? 90 : 125),
                              ],
                            ),
                          ),
                        ),
                      ),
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
