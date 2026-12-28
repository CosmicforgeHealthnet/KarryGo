import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'home_v2.dart';

/// Bottom bar: Home, Orders, Menu (or Products), Earnings.
///
/// The same bar as the customer app: frosted glass, one rounded symbol
/// family drawn filled for the current tab and outlined for the rest.
class VendorTabBar extends StatelessWidget {
  const VendorTabBar({
    super.key,
    required this.selectedIndex,
    required this.onTap,
    this.hidden = const {},
    required this.food,
  });
  final int selectedIndex;
  final ValueChanged<int> onTap;

  /// Tabs this person has no access to.
  final Set<int> hidden;
  final bool food;

  @override
  Widget build(BuildContext context) => VendorGlass(
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            for (final (i, label) in [
              (0, 'Home'),
              (1, 'Orders'),
              (2, food ? 'Menu' : 'Products'),
              (3, 'Earnings'),
              (4, 'More'),
            ])
              if (!hidden.contains(i))
                VendorTabItem(
                  index: i,
                  label: label,
                  food: food,
                  selected: selectedIndex,
                  onTap: onTap,
                ),
          ],
        ),
      ),
    ),
  );
}

/// The rider app's bar: Home, Jobs, Account, drawn like the vendor bar.
class RiderTabBar extends StatelessWidget {
  const RiderTabBar({super.key, required this.selected, required this.onTap});
  final int selected;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) => VendorGlass(
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            for (final (i, label) in [(0, 'Home'), (1, 'Jobs'), (2, 'Account')])
              VendorTabItem(
                index: i,
                label: label,
                food: false,
                rider: true,
                selected: selected,
                onTap: onTap,
              ),
          ],
        ),
      ),
    ),
  );
}

class VendorTabItem extends StatelessWidget {
  const VendorTabItem({
    super.key,
    required this.index,
    required this.label,
    required this.food,
    required this.selected,
    required this.onTap,
    this.rider = false,
  });
  final int index, selected;
  final String label;
  final bool food;

  /// The rider app's symbols: house, parcel, person.
  final bool rider;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final active = index == selected;
    final teal = dark ? const Color(0xFF00A3A3) : const Color(0xFF009595);
    final muted = dark ? const Color(0xFF9AA4AE) : const Color(0xFF7A8798);
    final color = active ? teal : muted;
    return Expanded(
      child: Semantics(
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
                  food: food,
                  rider: rider,
                  active: active,
                  color: color,
                  detail: dark ? const Color(0xFF141517) : Colors.white,
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: color,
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

/// The customer app's tab family: a filled house with a small door, a
/// rounded list, and matching menu, products and wallet shapes.
class _TabSymbol extends StatelessWidget {
  const _TabSymbol({
    required this.index,
    required this.food,
    required this.active,
    required this.color,
    required this.detail,
    this.rider = false,
  });
  final int index;
  final bool food, active, rider;
  final Color color, detail;
  @override
  Widget build(BuildContext context) {
    String hex(Color c) => '#${c.toARGB32().toRadixString(16).substring(2)}';
    final ink = hex(color), line = hex(active ? detail : color);
    final fill = active ? ink : 'none';
    final shape = switch (index) {
      1 when rider =>
        // A parcel: the job.
        '<path d="M3.5 7.5 12 3l8.5 4.5v9L12 21l-8.5-4.5Z" fill="$fill" stroke="$ink"/><path d="M3.5 7.5 12 12l8.5-4.5M12 12v9" fill="none" stroke="$line"/>',
      2 when rider =>
        // A person: the rider's account.
        '<circle cx="12" cy="8" r="4" fill="$fill" stroke="$ink"/><path d="M4.5 20.5Q5 15 12 15q7 0 7.5 5.5Z" fill="$fill" stroke="$ink"/>',
      0 =>
        '<path d="M4 9.5 10 4.5Q12 3 14 4.5L20 9.5Q21 10.5 20.7 12L19 19Q18.7 21 16.5 21H7.5Q5.3 21 5 19L3.3 12Q3 10.5 4 9.5Z" fill="$fill" stroke="$ink"/><path d="M12 14v3.5" fill="none" stroke="$line"/>',
      1 =>
        '<rect x="3" y="3" width="18" height="18" rx="4" fill="$fill" stroke="$ink"/><path d="M8 8h8M8 12h8M8 16h5" fill="none" stroke="$line"/>',
      2 when food =>
        // A serving cloche on its tray.
        '<path d="M2.5 18a9.5 9.5 0 0 1 19 0Z" fill="$fill" stroke="$ink"/><path d="M12 8.5V5m-2 0h4M1.5 21h21" fill="none" stroke="$ink"/><path d="M6.8 15q1.4-3 4.7-3.8" fill="none" stroke="$line"/>',
      2 =>
        // A shopping bag.
        '<path d="M4.5 8h15l-1.2 11Q18 21 16 21H8Q6 21 5.7 19Z" fill="$fill" stroke="$ink"/><path d="M8.5 8V6.5a3.5 3.5 0 0 1 7 0V8" fill="none" stroke="$ink"/><path d="M9.5 13.5q2.5 2 5 0" fill="none" stroke="$line"/>',
      3 =>
        '<path d="M19 7V4.5L7 3Q4 2.5 4 5.5V8M6 7h12q3 0 3 3v8q0 3-3 3H6q-3 0-3-3v-8q0-3 3-3Z" fill="$fill" stroke="$ink"/><path d="M21 12h-6v5h6" fill="none" stroke="$line"/><path d="M17.5 14.5h.01" fill="none" stroke="$line"/>',
      _ =>
        // Four rounded tiles: everything else lives here.
        '<rect x="3.5" y="3.5" width="7" height="7" rx="2" fill="$fill" stroke="$ink"/><rect x="13.5" y="3.5" width="7" height="7" rx="2" fill="$fill" stroke="$ink"/><rect x="3.5" y="13.5" width="7" height="7" rx="2" fill="$fill" stroke="$ink"/><rect x="13.5" y="13.5" width="7" height="7" rx="2" fill="$fill" stroke="$ink"/>',
    };
    return SvgPicture.string(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">$shape</g></svg>',
      width: 28,
      height: 28,
      excludeFromSemantics: true,
    );
  }
}
