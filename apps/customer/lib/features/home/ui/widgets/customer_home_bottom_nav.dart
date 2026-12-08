import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';
import '../../../../shared/widgets/figma_customer_widgets.dart';

/// Badge text for unread alerts, shared by the bottom nav and the home bell.
String alertBadgeLabel(int count) => count > 9 ? '9+' : '$count';

/// Floating bottom bar: Home, Orders, the services button, Wallet, Profile.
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
    final page = customerColor(context, CustomerFigmaColors.surface, role: CustomerColorRole.surface);
    final bar = customerColor(context, Colors.white, role: CustomerColorRole.surface);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      color: page,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
          child: SizedBox(
            height: 72,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: bar,
                    borderRadius: BorderRadius.circular(28),
                    border: dark ? Border.all(color: const Color(0x1FFFFFFF)) : null,
                    boxShadow: dark
                        ? null
                        : const [
                            BoxShadow(color: Color(0x140B1F44), blurRadius: 24, offset: Offset(0, 8)),
                          ],
                  ),
                  child: Row(
                    children: [
                      _NavItem(symbol: CustomerSymbol.home, label: 'Home', index: 0, selected: selectedIndex, onTap: onTap),
                      _NavItem(
                        symbol: CustomerSymbol.trips, label: 'Orders', index: 1, selected: selectedIndex, onTap: onTap,
                        tourTheme: tourTheme, tourScope: tourScope, tourKey: ordersTourKey,
                        tourTitle: 'Your orders', tourDescription: 'Track live trips and revisit past orders here.',
                      ),
                      const SizedBox(width: 76),
                      _NavItem(
                        symbol: CustomerSymbol.wallet, label: 'Wallet', index: 3, selected: selectedIndex, onTap: onTap,
                        tourTheme: tourTheme, tourScope: tourScope, tourKey: walletTourKey,
                        tourTitle: 'Your wallet', tourDescription: 'Top up and pay for rides, deliveries and orders from your Karry wallet.',
                      ),
                      _NavItem(
                        symbol: CustomerSymbol.person, label: 'Profile', index: 4, selected: selectedIndex, onTap: onTap,
                        tourTheme: tourTheme, tourScope: tourScope, tourKey: profileTourKey,
                        tourTitle: 'Your profile', tourDescription: 'Manage your details and saved places — and replay this tour anytime.',
                      ),
                    ],
                  ),
                ),
                Positioned(
                  top: -14,
                  child: _maybeTourTarget(
                    tourKey: servicesTourKey,
                    title: 'All services',
                    description: 'Book a ride, send a parcel, order food, shop, or hire a truck — all from here.',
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
                            width: 62,
                            height: 62,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: page, width: 4),
                              boxShadow: const [
                                BoxShadow(color: Color(0x5500C2A8), blurRadius: 18, offset: Offset(0, 8)),
                              ],
                            ),
                            child: const Icon(Icons.grid_view_rounded, color: Colors.white, size: 26),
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
    final teal = customerColor(context, const Color(0xFF00A38C), role: CustomerColorRole.foreground);
    final muted = customerColor(context, const Color(0xFF5B677D), role: CustomerColorRole.foreground);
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
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CustomerIcon(symbol, size: 22, color: color),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
              const SizedBox(height: 4),
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                height: 3,
                width: active ? 18 : 0,
                decoration: BoxDecoration(color: teal, borderRadius: BorderRadius.circular(2)),
              ),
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
