import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/karryam_theme.dart';
import 'karryam_motion.dart';

/// The payoff at the end of a job: a disc that pops in, a check that draws
/// itself, and a burst of confetti in the brand colours. Plays once.
class KarryamSuccessBurst extends StatefulWidget {
  const KarryamSuccessBurst({super.key, this.size = 132});

  final double size;

  @override
  State<KarryamSuccessBurst> createState() => _KarryamSuccessBurstState();
}

class _KarryamSuccessBurstState extends State<KarryamSuccessBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _play = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  // Fixed seed: the same pleasing spread every time, and stable in tests.
  late final List<_Particle> _particles = _Particle.spray(
    math.Random(7),
    count: 34,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_play.isAnimating || _play.isCompleted) return;
    if (KarryamMotion.reduced(context)) {
      _play.value = 1;
    } else {
      KarryamHaptics.success();
      _play.forward();
    }
  }

  @override
  void dispose() {
    _play.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: widget.size * 1.9,
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _BurstPainter(
              progress: _play,
              particles: _particles,
              disc: tokens.accent,
              tick: tokens.onAccent,
              palette: [
                tokens.accent,
                tokens.highlight,
                tokens.textPrimary,
                tokens.accentText,
              ],
              discRadius: widget.size / 2,
            ),
          ),
        ),
      ),
    );
  }
}

class _Particle {
  const _Particle(this.angle, this.speed, this.spin, this.size, this.shape);

  final double angle;
  final double speed;
  final double spin;
  final double size;

  /// 0 = strip, 1 = dot, 2 = square.
  final int shape;

  static List<_Particle> spray(math.Random r, {required int count}) => [
    for (var i = 0; i < count; i++)
      _Particle(
        (i / count) * math.pi * 2 + r.nextDouble() * .4,
        .55 + r.nextDouble() * .45,
        (r.nextDouble() - .5) * 10,
        4 + r.nextDouble() * 5,
        r.nextInt(3),
      ),
  ];
}

class _BurstPainter extends CustomPainter {
  _BurstPainter({
    required this.progress,
    required this.particles,
    required this.disc,
    required this.tick,
    required this.palette,
    required this.discRadius,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final List<_Particle> particles;
  final Color disc;
  final Color tick;
  final List<Color> palette;
  final double discRadius;

  static double _seg(double t, double a, double b, [Curve c = Curves.linear]) =>
      c.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    final centre = size.center(Offset.zero);

    // Confetti flies out, slows, drifts down and fades.
    final fly = _seg(t, .12, 1, Curves.easeOutCubic);
    if (fly > 0 && fly < 1) {
      final reach = size.shortestSide / 2;
      for (var i = 0; i < particles.length; i++) {
        final p = particles[i];
        final distance = reach * p.speed * fly;
        final gravity = 28 * fly * fly;
        final pos =
            centre +
            Offset(
              math.cos(p.angle) * distance,
              math.sin(p.angle) * distance + gravity,
            );
        final paint = Paint()
          ..color = palette[i % palette.length].withValues(
            alpha: (1 - _seg(fly, .55, 1)).clamp(0.0, 1.0),
          );
        canvas.save();
        canvas.translate(pos.dx, pos.dy);
        canvas.rotate(p.spin * fly);
        switch (p.shape) {
          case 0:
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromCenter(
                  center: Offset.zero,
                  width: p.size * .5,
                  height: p.size * 1.8,
                ),
                const Radius.circular(2),
              ),
              paint,
            );
          case 1:
            canvas.drawCircle(Offset.zero, p.size / 2.2, paint);
          default:
            canvas.drawRect(
              Rect.fromCenter(
                center: Offset.zero,
                width: p.size,
                height: p.size,
              ),
              paint,
            );
        }
        canvas.restore();
      }
    }

    // A soft halo that swells once behind the disc.
    final halo = _seg(t, .05, .6, Curves.easeOut);
    if (halo > 0 && halo < 1) {
      canvas.drawCircle(
        centre,
        discRadius * (1 + .55 * halo),
        Paint()..color = disc.withValues(alpha: .28 * (1 - halo)),
      );
    }

    // The disc pops in with a small overshoot.
    final pop = _seg(t, 0, .38, KarryamMotion.pop);
    canvas.drawCircle(centre, discRadius * pop, Paint()..color = disc);

    // Then the check draws itself left to right.
    final draw = _seg(t, .3, .62, Curves.easeInOutCubic);
    if (draw > 0) {
      final r = discRadius;
      final path = Path()
        ..moveTo(centre.dx - r * .42, centre.dy + r * .02)
        ..lineTo(centre.dx - r * .1, centre.dy + r * .32)
        ..lineTo(centre.dx + r * .46, centre.dy - r * .34);
      final metric = path.computeMetrics().first;
      canvas.drawPath(
        metric.extractPath(0, metric.length * draw),
        Paint()
          ..color = tick
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * .14
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BurstPainter old) =>
      old.disc != disc || old.tick != tick || old.discRadius != discRadius;
}
