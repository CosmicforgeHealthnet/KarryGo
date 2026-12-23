import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/motion/karryam_motion.dart';
import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../../../core/widgets/street_map_art.dart';

/// Shown while a saved session is being checked.
class KarryamSplash extends StatelessWidget {
  const KarryamSplash({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Stack(
        children: [
          // The city fades in from the bottom half.
          Positioned.fill(
            child: Opacity(
              opacity: .5,
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xFF000000)],
                  stops: [.45, .85],
                ).createShader(bounds),
                child: const KarryamStreetMap(
                  top: -100,
                  height: 1186,
                  fadeTop: 1,
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 380.kp,
            child: Column(
              children: [
                Image.asset(
                  'assets/branding/karryam-logo.png',
                  width: 330.kp,
                  semanticLabel: 'Karryam',
                ),
                SizedBox(height: 70.kp),
                const _Spinner(),
                SizedBox(height: 24.kp),
                Text(
                  'Getting things ready…',
                  style: KarryamType.size(17, color: tokens.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A teal arc running around a faint ring.
class _Spinner extends StatefulWidget {
  const _Spinner();

  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Still, at the board's angle, when the device asks for less motion.
    if (!KarryamMotion.ambient(context)) {
      _spin
        ..stop()
        ..value = 30 / 360;
    } else if (!_spin.isAnimating) {
      _spin
        ..value = 30 / 360
        ..repeat();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = KarryamDesignTokens.of(context).accent;
    return RotationTransition(
      turns: _spin,
      child: SizedBox.square(
        dimension: 52.kp,
        child: CustomPaint(painter: _RingPainter(accent, 5.kp)),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.color, this.width);
  final Color color;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(width / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    canvas.drawOval(rect, paint..color = color.withValues(alpha: .2));
    // A CSS top border covers the quarter between 10:30 and 1:30.
    canvas.drawArc(
      rect,
      -3 * math.pi / 4,
      math.pi / 2,
      false,
      paint..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.color != color || old.width != width;
}
