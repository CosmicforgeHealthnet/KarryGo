import 'dart:math' as math;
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
  });
  final int selectedIndex, alertsBadgeCount;
  final ValueChanged<int> onTap;
  final VoidCallback? onServices;

  static const _teal = Color(0xFF00C2A8);

  @override
  Widget build(BuildContext context) {
    final page = customerColor(
      context,
      CustomerFigmaColors.surface,
      role: CustomerColorRole.surface,
    );
    final bar = customerColor(
      context,
      Colors.white,
      role: CustomerColorRole.surface,
    );
    final dark = Theme.of(context).brightness == Brightness.dark;
    final labelLineHeight = MediaQuery.textScalerOf(context).scale(12) * 1.4;
    final barHeight = math.max(72.0, 37 + labelLineHeight * 2);
    return ColoredBox(
      color: page,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
          child: SizedBox(
            height: barHeight,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: bar,
                    borderRadius: BorderRadius.circular(28),
                    border: dark
                        ? Border.all(color: const Color(0x1FFFFFFF))
                        : null,
                    boxShadow: dark
                        ? null
                        : const [
                            BoxShadow(
                              color: Color(0x140B1F44),
                              blurRadius: 24,
                              offset: Offset(0, 8),
                            ),
                          ],
                  ),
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
                          padding: const EdgeInsets.only(bottom: 14),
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
                  top: -22,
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
                              BoxShadow(
                                color: Color(0x5500C2A8),
                                blurRadius: 18,
                                offset: Offset(0, 8),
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
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CustomerIcon(symbol, size: 22, color: color),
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
            ],
          ),
        ),
      ),
    );
  }
}
