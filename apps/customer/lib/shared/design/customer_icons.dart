import '../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Customer's own rounded, open-stroke symbol family. No platform glyphs.
enum CustomerSymbol {
  home,
  trips,
  bell,
  person,
  back,
  arrow,
  close,
  search,
  pin,
  car,
  parcel,
  truck,
  food,
  shop,
  wallet,
  shield,
  clock,
  plus,
  check,
  alert,
  bike,
  phone,
  star,
  cart,
  edit,
  chat,
  signOut,
  trash,
  send,
  appearance,
  info,
  error,
  success,
}

class CustomerIcon extends StatelessWidget {
  const CustomerIcon(
    this.symbol, {
    super.key,
    this.size = 24,
    this.color,
    this.accent = const Color(0xFF00BFAE),
  });
  final CustomerSymbol symbol;
  final double size;
  final Color? color;
  final Color accent;
  @override
  Widget build(BuildContext context) {
    final stroke =
        '#${(color ?? Theme.of(context).colorScheme.onSurface).toARGB32().toRadixString(16).substring(2)}';
    final tint = '#${accent.toARGB32().toRadixString(16).substring(2)}';
    final path = switch (symbol) {
      CustomerSymbol.home =>
        '<path d="M4 10 12 3l8 7v10H5V10m5 10v-6h5v6"/><path d="M8 8h8" stroke="$tint"/>',
      CustomerSymbol.trips =>
        '<path d="M6 5v9c0 5 12 5 12 0V9M6 5l-3 3m3-3 3 3"/><circle cx="18" cy="5" r="2" fill="$tint" stroke="none"/><circle cx="6" cy="19" r="2" fill="$tint" stroke="none"/>',
      CustomerSymbol.bell =>
        '<path d="M5 16h14l-2-3V9a5 5 0 0 0-10 0v4Zm5 4h4"/><path d="M12 2v2" stroke="$tint"/>',
      CustomerSymbol.person =>
        '<circle cx="12" cy="8" r="4"/><path d="M4 21v-2c0-6 16-6 16 0v2"/><path d="M9 20h6" stroke="$tint"/>',
      CustomerSymbol.back => '<path d="m13 5-7 7 7 7M6 12h15"/>',
      CustomerSymbol.arrow => '<path d="M3 12h17m-6-6 6 6-6 6"/>',
      CustomerSymbol.close => '<path d="m6 6 12 12M6 18 18 6"/>',
      CustomerSymbol.search =>
        '<circle cx="10" cy="10" r="6"/><path d="m15 15 6 6" stroke="$tint"/>',
      CustomerSymbol.pin =>
        '<path d="M19 10c0 6-7 11-7 11S5 16 5 10a7 7 0 1 1 14 0Z"/><circle cx="12" cy="10" r="2" stroke="$tint"/>',
      CustomerSymbol.car =>
        '<path d="m5 10 2-6h10l2 6M3 11h18v7H3Zm2 7v3m14-3v3M7 14h2m6 0h2"/><path d="M9 7h6" stroke="$tint"/>',
      CustomerSymbol.parcel =>
        '<path d="m3 7 9-4 9 4v12l-9 3-9-3Zm0 0 9 4 9-4M12 11v11"/><path d="m8 5 9 4v5" stroke="$tint"/>',
      CustomerSymbol.truck =>
        '<path d="M2 5h12v13H2Zm12 6h5l3 4v3h-8M17 11v4h5"/><circle cx="6" cy="19" r="2" fill="$tint"/><circle cx="18" cy="19" r="2" fill="$tint"/>',
      CustomerSymbol.food =>
        '<path d="M3 12h18a9 9 0 0 1-18 0Zm5 9h8M8 8c-2-2 2-3 0-5m5 5c-2-2 2-3 0-5m5 5c-2-2 2-3 0-5"/><path d="M7 15h10" stroke="$tint"/>',
      CustomerSymbol.shop =>
        '<path d="M4 8h16l-1 13H5Zm4 0V6a4 4 0 0 1 8 0v2"/><path d="m9 15 2 2 4-4" stroke="$tint"/>',
      CustomerSymbol.wallet =>
        '<path d="M20 8V5H5a2 2 0 0 1 0-4h13v4M3 3v17h18V8H5m16 4h-7v5h7"/><circle cx="17" cy="14.5" r=".8" fill="$tint" stroke="none"/>',
      CustomerSymbol.shield =>
        '<path d="m12 2 8 3v7c0 5-8 10-8 10S4 17 4 12V5Z"/><path d="m8 11 3 3 5-6" stroke="$tint"/>',
      CustomerSymbol.clock =>
        '<path d="M4 8a9 9 0 1 1-1 7M4 3v5H0"/><path d="M12 7v6l4 2" stroke="$tint"/>',
      CustomerSymbol.plus => '<path d="M12 4v16M4 12h16"/>',
      CustomerSymbol.bike =>
        '<circle cx="5" cy="17" r="4"/><circle cx="19" cy="17" r="4"/><path d="m5 17 5-9 5 9H5m5-9h6l3 9M8 5h4m4 3-1-4h3" stroke="$tint"/>',
      CustomerSymbol.phone =>
        '<path d="m7 2 3 5-3 3c1 3 3 5 6 6l3-3 5 3-1 5C9 23 1 14 2 4Z"/>',
      CustomerSymbol.alert =>
        '<path d="M10 3a2 2 0 0 1 4 0l8 16a2 2 0 0 1-2 3H4a2 2 0 0 1-2-3Z"/><path d="M12 8v6m0 4h.01" stroke="$tint"/>',
      CustomerSymbol.cart =>
        '<path d="M2 3h3l3 12h11l3-9H6m2 9-1 3h13"/><circle cx="9" cy="21" r="1" fill="$tint"/><circle cx="18" cy="21" r="1" fill="$tint"/>',
      CustomerSymbol.star =>
        '<path d="m12 2 3 6 7 1-5 5 1 7-6-3-6 3 1-7-5-5 7-1Z" fill="$tint"/>',
      CustomerSymbol.appearance =>
        '<path d="M19 14A8 8 0 0 1 10 3a9 9 0 1 0 9 11Z"/><path d="M18 2v4m-2-2h4" stroke="$tint"/>',
      CustomerSymbol.send =>
        '<path d="m3 10 18-7-7 18-3-8-8-3Z"/><path d="m11 13 10-10" stroke="$tint"/>',
      CustomerSymbol.edit =>
        '<path d="m4 16 1 4 4-1L20 8a2 2 0 0 0-4-4Zm10-10 4 4M4 21h16"/>',
      CustomerSymbol.chat =>
        '<path d="M20 11a8 8 0 0 1-8 8H8l-5 3 1-6a8 8 0 1 1 16-5Z"/><path d="M8 9h8m-8 4h5" stroke="$tint"/>',
      CustomerSymbol.signOut =>
        '<path d="M10 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h5m-1-9h13m-5-5 5 5-5 5"/>',
      CustomerSymbol.trash =>
        '<path d="M3 6h18M9 6V3h6v3M5 6l1 15h12l1-15M10 10v7m4-7v7"/>',
      CustomerSymbol.check => '<path d="m4 12 5 5L20 6"/>',
      CustomerSymbol.info =>
        '<circle cx="12" cy="12" r="9"/><path d="M12 11v5m0-8h.01" stroke="$tint"/>',
      CustomerSymbol.error =>
        '<circle cx="12" cy="12" r="9"/><path d="m9 9 6 6m0-6-6 6" stroke="$tint"/>',
      CustomerSymbol.success =>
        '<circle cx="12" cy="12" r="9"/><path d="m8 12 3 3 5-6" stroke="$tint"/>',
    };
    return ExcludeSemantics(
      child: SvgPicture.string(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g fill="none" stroke="$stroke" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round">$path</g></svg>',
        width: size,
        height: size,
      ),
    );
  }
}

class CustomerBackButton extends StatelessWidget {
  const CustomerBackButton({super.key, required this.onPressed});
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Back',
    onPressed: onPressed,
    icon: const CustomerIcon(CustomerSymbol.back),
  );
}

PreferredSizeWidget customerAppBar(
  BuildContext context,
  String title, {
  VoidCallback? onBack,
  List<Widget>? actions,
}) => AppBar(
  backgroundColor: customerColor(
    context,
    const Color(0xFFF8FAF8),
    role: CustomerColorRole.surface,
  ),
  surfaceTintColor: customerColor(
    context,
    Colors.transparent,
    role: CustomerColorRole.surface,
  ),
  scrolledUnderElevation: 0,
  leading: CustomerBackButton(
    onPressed: onBack ?? () => Navigator.of(context).maybePop(),
  ),
  title: Text(
    title,
    style: TextStyle(
      fontFamily: 'Inter',
      fontSize: 18,
      fontWeight: FontWeight.w700,
      color: customerColor(
        context,
        Color(0xFF092339),
        role: CustomerColorRole.foreground,
      ),
    ),
  ),
  centerTitle: false,
  actions: actions,
);

/// A folded confirmation note, shared by service outcomes without ring badges.
class CustomerOutcomeArt extends StatelessWidget {
  const CustomerOutcomeArt({super.key, this.error = false});
  final bool error;
  @override
  Widget build(BuildContext context) {
    final color = error ? const Color(0xFFB74D44) : const Color(0xFF167C63);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: .92, end: 1),
      duration: Duration(
        milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 450,
      ),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) =>
          Transform.scale(scale: value, child: child),
      child: SizedBox(
        width: 150,
        height: 140,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Transform.rotate(
              angle: -.13,
              child: Container(
                width: 100,
                height: 112,
                decoration: BoxDecoration(
                  color: customerColor(
                    context,
                    color.withValues(alpha: .1),
                    role: CustomerColorRole.surface,
                  ),
                  borderRadius: BorderRadius.circular(23),
                ),
              ),
            ),
            Transform.rotate(
              angle: .07,
              child: Container(
                width: 82,
                height: 104,
                decoration: BoxDecoration(
                  color: customerColor(
                    context,
                    Colors.white,
                    role: CustomerColorRole.surface,
                  ),
                  border: Border.all(
                    color: customerColor(
                      context,
                      color.withValues(alpha: .23),
                      role: CustomerColorRole.border,
                    ),
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Center(
                  child: CustomerIcon(
                    error ? CustomerSymbol.alert : CustomerSymbol.check,
                    size: 39,
                    color: customerColor(
                      context,
                      color,
                      role: CustomerColorRole.foreground,
                    ),
                    accent: customerColor(
                      context,
                      color,
                      role: CustomerColorRole.foreground,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 9,
              right: 16,
              child: Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: customerColor(
                    context,
                    color,
                    role: CustomerColorRole.surface,
                  ),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            Positioned(
              bottom: 13,
              left: 13,
              child: Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  color: customerColor(
                    context,
                    color.withValues(alpha: .5),
                    role: CustomerColorRole.surface,
                  ),
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
