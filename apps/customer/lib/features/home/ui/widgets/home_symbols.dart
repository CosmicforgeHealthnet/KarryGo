import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class HomeWalletIcon extends StatelessWidget {
  const HomeWalletIcon({super.key, required this.color, this.size = 28});
  final Color color;
  final double size;
  @override
  Widget build(BuildContext context) {
    final ink = '#${color.toARGB32().toRadixString(16).substring(2)}';
    return SvgPicture.string(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g fill="none" stroke="$ink" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="M19 7V4.5L7 2.8Q4 2.5 4 5.5V8"/><rect x="3" y="7" width="18" height="14" rx="3"/><path d="M21 12h-6v5h6"/><circle cx="17.5" cy="14.5" r=".7" fill="$ink" stroke="none"/></g></svg>',
      width: size,
      height: size,
      excludeFromSemantics: true,
    );
  }
}

/// Purposeful, quiet artwork with no decorative action badge.
class HomeEmptyArtwork extends StatelessWidget {
  const HomeEmptyArtwork({super.key, this.kind = 0});
  final int kind;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = '#${colors.primary.toARGB32().toRadixString(16).substring(2)}';
    final paper =
        '#${colors.surface.toARGB32().toRadixString(16).substring(2)}';
    final drawing = switch (kind) {
      0 =>
        '<path d="M31 20h27l9 10v35H31Z" fill="$paper"/><path d="M58 20v11h9M39 39h20M39 47h20M39 55h11"/><path d="M39 16h-8q-5 0-5 5v40" opacity=".22"/>',
      1 =>
        '<path d="M23 53h50M28 51a20 20 0 0 1 40 0M48 27v4M44 26h8"/><path d="M32 59q16 7 32 0" opacity=".5"/><path d="M65 22q8-6 11-2-1 8-11 9Z" fill="$paper"/>',
      _ =>
        '<path d="M24 24h38q6 0 6 6v18q0 6-6 6H39l-11 8v-8q-4-1-4-6Z" fill="$paper"/><path d="M35 36h21M35 44h14"/><path d="M73 33v23q0 6-6 6H51l-8 5" opacity=".35"/>',
    };
    return SvgPicture.string(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 80"><ellipse cx="48" cy="69" rx="28" ry="3" fill="$ink" opacity=".05"/><circle cx="48" cy="39" r="32" fill="$ink" opacity=".045"/><g stroke="$ink" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" fill="none">$drawing</g></svg>',
      width: 96,
      height: 80,
      excludeFromSemantics: true,
    );
  }
}
