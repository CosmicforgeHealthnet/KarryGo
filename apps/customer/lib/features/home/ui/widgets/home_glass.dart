import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Restrict blur to the navigation surface; keep the tint quiet and legible.
class HomeGlassSurface extends StatelessWidget {
  const HomeGlassSurface({
    super.key,
    required this.child,
    this.topBorder = false,
    this.color,
  });
  final Widget child;
  final bool topBorder;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tint = color ?? Theme.of(context).scaffoldBackgroundColor;
    final line = BorderSide(
      color: dark ? const Color(0x1FFFFFFF) : const Color(0x120C342A),
    );
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tint.withValues(alpha: dark ? .82 : .86),
            border: topBorder ? Border(top: line) : Border(bottom: line),
          ),
          child: child,
        ),
      ),
    );
  }
}
