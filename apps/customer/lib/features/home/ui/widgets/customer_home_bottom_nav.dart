import 'dart:math' as math;
import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_icons.dart';
import 'package:flutter/material.dart';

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
  });
  final int selectedIndex, alertsBadgeCount;
  final ValueChanged<int> onTap;
  final VoidCallback? onServices;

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
                    ),
                    _NavItem(
                      symbol: CustomerSymbol.person,
                      label: 'Profile',
                      index: 4,
                      selected: selectedIndex,
                      onTap: onTap,
                    ),
                  ],
                ),
              ),
              Positioned(
                top: -20,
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
            ],
          ),
        ),
      ),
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
  });
  final CustomerSymbol symbol;
  final String label;
  final int index, selected;
  final ValueChanged<int> onTap;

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
    return Expanded(
      child: Semantics(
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
      ),
    );
  }
}
