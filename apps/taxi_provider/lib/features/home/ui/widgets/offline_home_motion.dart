import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/motion/karryam_motion.dart';
import '../../../../core/theme/karryam_theme.dart';
import '../../../../core/widgets/karryam_kit.dart';

/// A live radar around the cab on the offline home map card: a slow
/// rotating sweep and ripples spreading out from the car. It says "we know
/// where you are and you're ready to go" without claiming any demand.
///
/// With ambient motion off (or system animations off) it settles to the
/// plain ring.
class ReadyRadar extends StatefulWidget {
  const ReadyRadar({super.key, this.size = 200, this.ring = 96});

  /// Outer diameter of the ripples (board px).
  final double size;

  /// Diameter of the steady ring the cab sits in (board px).
  final double ring;

  @override
  State<ReadyRadar> createState() => _ReadyRadarState();
}

class _ReadyRadarState extends State<ReadyRadar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!KarryamMotion.ambient(context)) {
      _spin.stop();
    } else if (!_spin.isAnimating) {
      _spin.repeat();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final still = !KarryamMotion.ambient(context);
    return IgnorePointer(
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size.kp,
          child: CustomPaint(
            painter: _RadarPainter(
              progress: _spin,
              still: still,
              color: tokens.accent,
              ring: widget.ring.kp / 2,
              stroke: 2.kp,
            ),
          ),
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  _RadarPainter({
    required this.progress,
    required this.still,
    required this.color,
    required this.ring,
    required this.stroke,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final bool still;
  final Color color;
  final double ring;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final outer = size.shortestSide / 2;
    final t = still ? 0.0 : progress.value;

    if (!still) {
      // Three ripples, evenly spaced in time, fading as they grow.
      for (var k = 0; k < 3; k++) {
        final phase = (t * 1.5 + k / 3) % 1.0;
        final eased = Curves.easeOutCubic.transform(phase);
        final r = ring * .7 + (outer - ring * .7) * eased;
        canvas.drawCircle(
          c,
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke * (1.4 - phase)
            ..color = color.withValues(alpha: .38 * (1 - phase)),
        );
      }

      // The sweep: a soft teal wedge trailing a bright leading edge.
      final angle = t * 2 * math.pi - math.pi / 2;
      final sweepR = outer * .82;
      final rect = Rect.fromCircle(center: c, radius: sweepR);
      canvas.drawCircle(
        c,
        sweepR,
        Paint()
          ..shader = SweepGradient(
            colors: [
              color.withValues(alpha: 0),
              color.withValues(alpha: 0),
              color.withValues(alpha: .26),
            ],
            stops: const [0, .72, 1],
            transform: GradientRotation(angle),
          ).createShader(rect),
      );
      final edge = c + Offset(math.cos(angle), math.sin(angle)) * sweepR;
      canvas.drawLine(
        c,
        edge,
        Paint()
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..shader = LinearGradient(
            colors: [color.withValues(alpha: 0), color.withValues(alpha: .7)],
          ).createShader(Rect.fromPoints(c, edge)),
      );
      // A small blip riding the edge.
      canvas.drawCircle(edge, stroke * 1.6, Paint()..color = color);
      canvas.drawCircle(
        edge,
        stroke * 4,
        Paint()..color = color.withValues(alpha: .18),
      );
    }

    // The steady ring the cab sits in, breathing gently while live.
    final breath = still ? 0.0 : (math.sin(t * 4 * math.pi) + 1) / 2;
    canvas.drawCircle(
      c,
      ring,
      Paint()..color = color.withValues(alpha: .08 + .05 * breath),
    );
    canvas.drawCircle(
      c,
      ring,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = color.withValues(alpha: .4 + .2 * breath),
    );
  }

  @override
  bool shouldRepaint(_RadarPainter old) =>
      old.still != still ||
      old.color != color ||
      old.ring != ring ||
      old.stroke != stroke ||
      old.progress != progress;
}

/// Wraps the "Go online" button with a soft breathing glow and a light
/// sheen that glides across it every few seconds, drawing the eye to the
/// one thing to do next. Static when animations are off or [enabled] is
/// false (for example while going online).
class GoOnlineShine extends StatefulWidget {
  const GoOnlineShine({
    super.key,
    required this.child,
    this.enabled = true,
    this.radius = 24,
  });

  final Widget child;
  final bool enabled;

  /// Corner radius of the wrapped button (board px).
  final double radius;

  @override
  State<GoOnlineShine> createState() => _GoOnlineShineState();
}

class _GoOnlineShineState extends State<GoOnlineShine>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );

  bool get _live => widget.enabled && KarryamMotion.ambient(context);

  void _sync() {
    if (_live) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c
        ..stop()
        ..value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(GoOnlineShine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled) _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final radius = BorderRadius.circular(widget.radius.kp);
    if (!_live) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = _c.value;
        final breath = (math.sin(t * 2 * math.pi) + 1) / 2;
        // The sheen crosses in the first 40% of the cycle, then rests.
        final sweep = (t / .4).clamp(0.0, 1.0);
        final x = -1.6 + 3.2 * Curves.easeInOutSine.transform(sweep);
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: [
              BoxShadow(
                color: tokens.accent.withValues(alpha: .16 + .22 * breath),
                blurRadius: (14 + 18 * breath).kp,
                spreadRadius: (1 * breath).kp,
              ),
            ],
          ),
          child: Stack(
            children: [
              child!,
              if (t < .4)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ClipRRect(
                      borderRadius: radius,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment(x - .6, -1),
                            end: Alignment(x + .6, 1),
                            colors: [
                              Colors.white.withValues(alpha: 0),
                              Colors.white.withValues(alpha: .28),
                              Colors.white.withValues(alpha: 0),
                            ],
                            stops: const [.3, .5, .7],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
