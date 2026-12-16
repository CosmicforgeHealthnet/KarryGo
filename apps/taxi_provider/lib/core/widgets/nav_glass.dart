import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/karryam_theme.dart';

/// The pill behind the current tab: clear glass with a bright rim, light
/// caught along the top and a hint of the accent pooled at the bottom. Drawn
/// rather than blurred, so it costs next to nothing over the map.
class KarryamNavGlass extends StatelessWidget {
  const KarryamNavGlass({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final dark = tokens.dark;
    Color white(double alpha) => Colors.white.withValues(alpha: alpha);
    return CustomPaint(
      painter: _GlassPainter(
        body: [
          white(dark ? .26 : .95),
          white(dark ? .10 : .62),
          tokens.accent.withValues(alpha: .25),
        ],
        rim: [
          white(dark ? .75 : 1),
          white(dark ? .12 : .5),
          tokens.accent.withValues(alpha: .7),
        ],
        glint: white(dark ? .11 : .8),
        shadow: Colors.black.withValues(alpha: dark ? .35 : .16),
      ),
    );
  }
}

class _GlassPainter extends CustomPainter {
  const _GlassPainter({
    required this.body,
    required this.rim,
    required this.glint,
    required this.shadow,
  });

  /// Top, middle and bottom.
  final List<Color> body;
  final List<Color> rim;
  final Color glint;
  final Color shadow;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final pill = RRect.fromRectAndRadius(
      rect,
      Radius.circular(size.height / 2),
    );
    // Only outside the pill: a shadow drawn under it would show through.
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(rect.inflate(30))
          ..addRRect(pill),
      )
      ..drawRRect(
        pill.shift(const Offset(0, 4)),
        Paint()
          ..color = shadow
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      )
      ..restore();
    Shader down(List<Color> colors) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: const [0, .55, 1],
      colors: colors,
    ).createShader(rect);
    canvas.drawRRect(pill, Paint()..shader = down(body));
    // Light along the upper half, as on a curved surface.
    final top = Rect.fromLTWH(
      size.height * .28,
      2.5,
      math.max(0, size.width - size.height * .56),
      size.height * .36,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(top, Radius.circular(top.height / 2)),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [glint, glint.withValues(alpha: 0)],
        ).createShader(top),
    );
    canvas.drawRRect(
      pill.deflate(.6),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = down(rim),
    );
  }

  @override
  bool shouldRepaint(_GlassPainter old) =>
      old.glint != glint || old.shadow != shadow || old.body[2] != body[2];
}
