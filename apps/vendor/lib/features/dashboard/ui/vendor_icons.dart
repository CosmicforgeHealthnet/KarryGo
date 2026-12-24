import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// The customer app's icon family, for the vendor app: rounded 1.65 px
/// lines with one small teal accent stroke.
enum VendorSymbol {
  history,
  search,
  close,
  success,
  bell,
  cloche,
  calendar,
  receipt,
  wallet,
  bank,
  moneyIn,
  moneyOut,
  refund,
  clock,
  eye,
  eyeOff,
}

class VendorIcon extends StatelessWidget {
  const VendorIcon(
    this.symbol, {
    super.key,
    this.size = 24,
    this.color,
    this.weight = 1.65,
  });
  final VendorSymbol symbol;
  final double size, weight;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    String hex(Color c) => '#${c.toARGB32().toRadixString(16).substring(2)}';
    final stroke = hex(
      color ?? (dark ? const Color(0xFFF2F2F3) : const Color(0xFF092339)),
    );
    final tint = hex(dark ? const Color(0xFF00BFAE) : const Color(0xFF00A99D));
    final path = switch (symbol) {
      VendorSymbol.history =>
        '<path d="M4 8a9 9 0 1 1-1 7M4 3v5h5"/><path d="M12 7v6l4 2" stroke="$tint"/>',
      VendorSymbol.search =>
        '<circle cx="10" cy="10" r="6"/><path d="m15 15 6 6" stroke="$tint"/>',
      VendorSymbol.close => '<path d="m6 6 12 12M6 18 18 6"/>',
      VendorSymbol.success =>
        '<circle cx="12" cy="12" r="9"/><path d="m8 12 3 3 5-6" stroke="$tint"/>',
      VendorSymbol.bell =>
        '<path d="M5 16h14l-2-3V9a5 5 0 0 0-10 0v4Zm5 4h4"/><path d="M12 2v2"/><path d="m9.5 10 1.8 1.8L15 8" stroke="$tint"/>',
      VendorSymbol.cloche =>
        '<path d="M4 17a8 8 0 0 1 16 0Z"/><path d="M12 9V7.5m-1.5 0h3M2.5 20h19"/><path d="M8 14.5q1.2-2.2 3.5-2.7" stroke="$tint"/>',
      VendorSymbol.calendar =>
        '<rect x="3" y="5" width="18" height="16" rx="3"/><path d="M3 10h18M8 3v4m8-4v4"/><path d="m9 15 2 2 4-4" stroke="$tint"/>',
      VendorSymbol.receipt =>
        '<path d="M5 3h14v18l-2.3-1.5L14.3 21 12 19.5 9.7 21l-2.4-1.5L5 21Z"/><path d="M9 8h6m-6 4h6m-6 4h3" stroke="$tint"/>',
      VendorSymbol.wallet =>
        '<path d="M4 7a2 2 0 0 1 2-2h11v3"/><rect x="3" y="7" width="18" height="13" rx="3"/><path d="M16 13.5h2" stroke="$tint"/>',
      VendorSymbol.bank =>
        '<path d="M3 9.5 12 4l9 5.5M4 20h16M6 10.5v6.5m4-6.5v6.5m4-6.5v6.5m4-6.5v6.5"/><path d="M11 7.5h2" stroke="$tint"/>',
      VendorSymbol.moneyIn =>
        '<circle cx="12" cy="12" r="9"/><path d="M12 7.5v8m-3.5-3.5L12 15.5l3.5-3.5" stroke="$tint"/>',
      VendorSymbol.moneyOut =>
        '<circle cx="12" cy="12" r="9"/><path d="M12 16.5v-8m-3.5 3.5L12 8.5l3.5 3.5" stroke="$tint"/>',
      VendorSymbol.refund =>
        '<path d="M4 9h11a5 5 0 0 1 0 10H8"/><path d="m8 5-4 4 4 4" stroke="$tint"/>',
      VendorSymbol.clock =>
        '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2" stroke="$tint"/>',
      VendorSymbol.eye =>
        '<path d="M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12Z"/><circle cx="12" cy="12" r="2.8" stroke="$tint"/>',
      VendorSymbol.eyeOff =>
        '<path d="M10 5.8A9.7 9.7 0 0 1 12 5.5c6 0 9.5 6.5 9.5 6.5a15 15 0 0 1-2.6 3.4M6.6 7.1A15.5 15.5 0 0 0 2.5 12S6 18.5 12 18.5a9.4 9.4 0 0 0 4.4-1.1"/><path d="m3 3 18 18" stroke="$tint"/>',
    };
    return ExcludeSemantics(
      child: SvgPicture.string(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g fill="none" stroke="$stroke" stroke-width="$weight" stroke-linecap="round" stroke-linejoin="round">$path</g></svg>',
        width: size,
        height: size,
      ),
    );
  }
}
