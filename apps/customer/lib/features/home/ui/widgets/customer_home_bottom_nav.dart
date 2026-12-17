import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';

/// Badge text for unread alerts, shared by the home bell.
String alertBadgeLabel(int count) => count > 9 ? '9+' : '$count';

/// Bottom bar: Home, Orders, Wallet, Profile.
///
/// Tab indexes match the home shell's pages (0 Home, 1 Orders, 3 Wallet,
/// 4 Profile). Services live on Home, and chats and alerts have their own
/// buttons in the header, so none of them repeats down here.
class CustomerHomeBottomNav extends StatelessWidget {
  const CustomerHomeBottomNav({
    super.key,
    required this.selectedIndex,
    required this.onTap,
    this.alertsBadgeCount = 0,
    this.tourTheme,
    this.tourScope,
    this.ordersTourKey,
    this.walletTourKey,
    this.profileTourKey,
  });
  final int selectedIndex, alertsBadgeCount;
  final ValueChanged<int> onTap;

  /// First-login guided tour hooks. When [tourTheme] and a key are supplied the
  /// matching tab is wrapped as a spotlight coach-mark target.
  final TourTheme? tourTheme;
  final String? tourScope;
  final GlobalKey? ordersTourKey, walletTourKey, profileTourKey;

  @override
  Widget build(BuildContext context) {
    final bar = customerColor(
      context,
      Colors.white,
      role: CustomerColorRole.surface,
    );
    final dark = Theme.of(context).brightness == Brightness.dark;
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
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              _NavItem(
                icon: Icons.home_outlined,
                activeIcon: Icons.home_rounded,
                label: 'Home',
                index: 0,
                selected: selectedIndex,
                onTap: onTap,
              ),
              _NavItem(
                icon: Icons.receipt_long_outlined,
                activeIcon: Icons.receipt_long_rounded,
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
              _NavItem(
                icon: Icons.account_balance_wallet_outlined,
                activeIcon: Icons.account_balance_wallet_rounded,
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
                icon: Icons.person_outline_rounded,
                activeIcon: Icons.person_rounded,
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
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.activeIcon,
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
  final IconData icon, activeIcon;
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
      const Color(0xFF7A8798),
      role: CustomerColorRole.foreground,
    );
    final color = active ? teal : muted;
    final theme = tourTheme;
    // Standard tab: a filled icon for the current tab, outline for the rest.
    final tile = Semantics(
      button: true,
      selected: active,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => onTap(index),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(active ? activeIcon : icon, size: 27, color: color),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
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
