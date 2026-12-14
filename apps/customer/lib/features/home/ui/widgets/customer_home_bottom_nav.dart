import 'package:cosmicforge_logistics_ui_kit/cosmicforge_logistics_ui_kit.dart';
import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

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
      const Color(0xFF00783E),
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
              _TabSymbol(
                index: index,
                active: active,
                color: color,
                detail: Theme.of(context).colorScheme.onPrimary,
              ),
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

/// One rounded geometric family; a filled house and a small door echo the reference.
class _TabSymbol extends StatelessWidget {
  const _TabSymbol({
    required this.index,
    required this.active,
    required this.color,
    required this.detail,
  });
  final int index;
  final bool active;
  final Color color, detail;
  @override
  Widget build(BuildContext context) {
    String hex(Color c) => '#${c.toARGB32().toRadixString(16).substring(2)}';
    final ink = hex(color), line = hex(active ? Colors.white : color);
    final fill = active ? ink : 'none';
    final shape = switch (index) {
      0 =>
        '<path d="M4 9.5 10 4.5Q12 3 14 4.5L20 9.5Q21 10.5 20.7 12L19 19Q18.7 21 16.5 21H7.5Q5.3 21 5 19L3.3 12Q3 10.5 4 9.5Z" fill="$fill" stroke="$ink"/><path d="M12 14v3.5" stroke="$line"/>',
      1 =>
        '<rect x="3" y="3" width="18" height="18" rx="4" fill="$fill" stroke="$ink"/><path d="M8 8h8M8 12h8M8 16h5" stroke="$line"/>',
      3 =>
        '<path d="M19 7V4.5L7 3Q4 2.5 4 5.5V8M6 7h12q3 0 3 3v8q0 3-3 3H6q-3 0-3-3v-8q0-3 3-3Z" fill="$fill" stroke="$ink"/><path d="M21 12h-6v5h6" stroke="$line"/><path d="M17.5 14.5h.01" stroke="$line"/>',
      _ =>
        '<circle cx="12" cy="7" r="4" fill="$fill" stroke="$ink"/><path d="M4 21v-2c0-7 16-7 16 0v2Z" fill="$fill" stroke="$ink"/>',
    };
    return SvgPicture.string(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">$shape</g></svg>',
      width: 28,
      height: 28,
      excludeFromSemantics: true,
    );
  }
}
