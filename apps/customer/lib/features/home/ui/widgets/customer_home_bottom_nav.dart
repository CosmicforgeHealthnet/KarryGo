import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';

/// Badge text for unread alerts, shared by the bottom nav and the home bell.
String alertBadgeLabel(int count) => count > 9 ? '9+' : '$count';

class CustomerHomeBottomNav extends StatelessWidget {
  const CustomerHomeBottomNav({
    super.key,
    required this.selectedIndex,
    required this.onTap,
    this.alertsBadgeCount = 0,
  });
  final int selectedIndex, alertsBadgeCount;
  final ValueChanged<int> onTap;
  @override
  Widget build(BuildContext context) => NavigationBar(
    selectedIndex: selectedIndex,
    onDestinationSelected: onTap,
    backgroundColor: customerColor(
      context,
      Colors.white,
      role: CustomerColorRole.surface,
    ),
    surfaceTintColor: customerColor(
      context,
      Colors.transparent,
      role: CustomerColorRole.surface,
    ),
    indicatorColor: customerColor(
      context,
      const Color(0xFFE0F1E9),
      role: CustomerColorRole.surface,
    ),
    height: 72,
    labelTextStyle: WidgetStateProperty.resolveWith(
      (states) => TextStyle(
        fontFamily: 'Inter',
        fontSize: 12,
        color: customerColor(
          context,
          const Color(0xFF092339),
          role: CustomerColorRole.foreground,
        ),
        fontWeight: states.contains(WidgetState.selected)
            ? FontWeight.w700
            : FontWeight.w400,
      ),
    ),
    destinations: [
      const NavigationDestination(
        icon: CustomerIcon(CustomerSymbol.home),
        selectedIcon: CustomerIcon(CustomerSymbol.home),
        label: 'Home',
      ),
      const NavigationDestination(
        icon: CustomerIcon(CustomerSymbol.trips),
        selectedIcon: CustomerIcon(CustomerSymbol.trips),
        label: 'Trips',
      ),
      NavigationDestination(
        icon: Badge(
          isLabelVisible: alertsBadgeCount > 0,
          label: Text(alertBadgeLabel(alertsBadgeCount)),
          child: const CustomerIcon(CustomerSymbol.bell),
        ),
        selectedIcon: const CustomerIcon(CustomerSymbol.bell),
        label: 'Alerts',
      ),
      const NavigationDestination(
        icon: CustomerIcon(CustomerSymbol.wallet),
        selectedIcon: CustomerIcon(CustomerSymbol.wallet),
        label: 'Wallet',
      ),
      const NavigationDestination(
        icon: CustomerIcon(CustomerSymbol.person),
        selectedIcon: CustomerIcon(CustomerSymbol.person),
        label: 'Profile',
      ),
    ],
  );
}
