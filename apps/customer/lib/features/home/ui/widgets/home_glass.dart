import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Restrict blur to the navigation surface; keep the tint quiet and legible.
class HomeGlassSurface extends StatelessWidget {
  const HomeGlassSurface({
    super.key,
    required this.child,
    this.topBorder = false,
    this.showLine = true,
    this.color,
  });
  final Widget child;
  final bool topBorder;

  /// False hides the hairline (the home header fades out instead).
  final bool showLine;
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
        // Mirror at the edges: the blur only uses what is behind the bar,
        // so colour just outside it never bleeds in as a shaded edge.
        filter: ui.ImageFilter.blur(
          sigmaX: 12,
          sigmaY: 12,
          tileMode: TileMode.mirror,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tint.withValues(alpha: dark ? .82 : .86),
            border: !showLine
                ? null
                : topBorder
                ? Border(top: line)
                : Border(bottom: line),
          ),
          child: child,
        ),
      ),
    );
  }
}
