import 'dart:math' as math;
import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';

/// Badge text for unread alerts, shared by the bottom nav and the home bell.
String alertBadgeLabel(int count) => count > 9 ? '9+' : '$count';

/// Bottom bar: Home, Orders, the services button, Wallet, Profile.
///
/// Tab indexes match the home shell's pages (0 Home, 1 Orders, 3 Wallet,
/// 4 Profile); alerts (2) are reached from the bell on Home. The centre
/// button calls [onServices], or goes Home when there is none.
class CustomerHomeBottomNav extends StatelessWidget {
  const CustomerHomeBottomNav({
    super.key,
    required this.selectedIndex,
    required this.onTap,
    this.onServices,
    this.alertsBadgeCount = 0,
    this.tourTheme,
    this.tourScope,
    this.servicesTourKey,
    this.ordersTourKey,
    this.walletTourKey,
    this.profileTourKey,
  });
  final int selectedIndex, alertsBadgeCount;
  final ValueChanged<int> onTap;
  final VoidCallback? onServices;

  /// First-login guided tour hooks. When [tourTheme] and a key are supplied the
  /// matching control is wrapped as a spotlight coach-mark target.
  final TourTheme? tourTheme;
  final String? tourScope;
  final GlobalKey? servicesTourKey, ordersTourKey, walletTourKey, profileTourKey;

  static const _teal = Color(0xFF00C2A8);

  @override
  Widget build(BuildContext context) {
    final bar = customerColor(
      context,
      Colors.white,
      role: CustomerColorRole.surface,
    );
    final dark = Theme.of(context).brightness == Brightness.dark;
    final labelLineHeight = MediaQuery.textScalerOf(context).scale(12) * 1.4;
    final barHeight = math.max(64.0, 40 + labelLineHeight);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bar,
        border: Border(
          top: BorderSide(
            color: dark ? const Color(0x1FFFFFFF) : const Color(0xFFE6ECEA),
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: barHeight,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: Row(
                  children: [
                    _NavItem(
                      symbol: CustomerSymbol.home,
                      label: 'Home',
                      index: 0,
                      selected: selectedIndex,
                      onTap: onTap,
                    ),
                    _NavItem(
                      symbol: CustomerSymbol.parcel,
                      label: 'Orders',
                      index: 1,
                      selected: selectedIndex,
                      onTap: onTap,
                      tourTheme: tourTheme,
                      tourScope: tourScope,
                      tourKey: ordersTourKey,
                      tourTitle: 'Your orders',
                      tourDescription:
                          'Track live trips and revisit past orders here.',
                    ),
                    SizedBox(
                      width: 76,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 9),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: ExcludeSemantics(
                            child: Text(
                              'Services',
                              maxLines: 1,
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 12,
                                height: 1.4,
                                fontWeight: FontWeight.w500,
                                color: customerColor(
                                  context,
                                  const Color(0xFF5B677D),
                                  role: CustomerColorRole.foreground,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    _NavItem(
                      symbol: CustomerSymbol.wallet,
                      label: 'Wallet',
                      index: 3,
                      selected: selectedIndex,
                      onTap: onTap,
                      tourTheme: tourTheme,
                      tourScope: tourScope,
                      tourKey: walletTourKey,
                      tourTitle: 'Your wallet',
                      tourDescription:
                          'Top up and pay for rides, deliveries and orders from your Karry wallet.',
                    ),
                    _NavItem(
                      symbol: CustomerSymbol.person,
                      label: 'Profile',
                      index: 4,
                      selected: selectedIndex,
                      onTap: onTap,
                      tourTheme: tourTheme,
                      tourScope: tourScope,
                      tourKey: profileTourKey,
                      tourTitle: 'Your profile',
                      tourDescription:
                          'Manage your details and saved places — and replay this tour anytime.',
                    ),
                  ],
                ),
              ),
              Positioned(
                top: -20,
                child: _maybeTourTarget(
                  tourKey: servicesTourKey,
                  title: 'All services',
                  description:
                      'Book a ride, send a parcel, order food, shop, or hire a truck — all from here.',
                  targetBorderRadius: BorderRadius.circular(40),
                  child: Semantics(
                    button: true,
                    label: 'All services',
                    child: Material(
                      color: _teal,
                      shape: const CircleBorder(),
                      elevation: 0,
                      child: InkWell(
                        key: const ValueKey('nav-services'),
                        customBorder: const CircleBorder(),
                        onTap: onServices ?? () => onTap(0),
                        child: Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: bar, width: 3),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x3300A893),
                                blurRadius: 12,
                                offset: Offset(0, 4),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.grid_view_rounded,
                            color: Colors.white,
                            size: 26,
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
      ),
    );
  }

  /// Wraps [child] as a tour coach-mark when a theme + key are supplied;
  /// otherwise returns [child] untouched (tour disabled).
  Widget _maybeTourTarget({
    required GlobalKey? tourKey,
    required String title,
    required String description,
    required Widget child,
    BorderRadius? targetBorderRadius,
  }) {
    final theme = tourTheme;
    if (theme == null || tourKey == null) return child;
    return TourTarget(
      tourKey: tourKey,
      scope: tourScope,
      theme: theme,
      title: title,
      description: description,
      targetBorderRadius: targetBorderRadius,
      child: child,
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.symbol,
    required this.label,
    required this.index,
    required this.selected,
    required this.onTap,
    this.tourTheme,
    this.tourScope,
    this.tourKey,
    this.tourTitle,
    this.tourDescription,
  });
  final CustomerSymbol symbol;
  final String label;
  final int index, selected;
  final ValueChanged<int> onTap;
  final TourTheme? tourTheme;
  final String? tourScope;
  final GlobalKey? tourKey;
  final String? tourTitle, tourDescription;

  @override
  Widget build(BuildContext context) {
    final active = index == selected;
    final teal = customerColor(
      context,
      const Color(0xFF00A38C),
      role: CustomerColorRole.foreground,
    );
    final muted = customerColor(
      context,
      const Color(0xFF5B677D),
      role: CustomerColorRole.foreground,
    );
    final color = active ? teal : muted;
    final theme = tourTheme;
    final tile = Semantics(
      button: true,
      selected: active,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => onTap(index),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            CustomerIcon(symbol, size: 24, color: color),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 2,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12,
                height: 1.4,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
            const SizedBox(height: 9),
          ],
        ),
      ),
    );
    return Expanded(
      child: (theme == null || tourKey == null)
          ? tile
          : TourTarget(
              tourKey: tourKey!,
              scope: tourScope,
              theme: theme,
              title: tourTitle ?? label,
              description: tourDescription ?? '',
              targetBorderRadius: BorderRadius.circular(16),
              child: tile,
            ),
    );
  }
}
