import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/karryam_theme.dart';

/// The app's motion language.
///
/// One set of durations and curves so every screen moves with the same
/// rhythm: things arrive quickly and settle softly (emphasized decelerate),
/// leave faster than they came, and anything a finger touches answers within
/// a frame. Every primitive here honours the system "remove animations"
/// setting by snapping to its end state.
abstract final class KarryamMotion {
  /// Press feedback, toggles, small state flips.
  static const quick = Duration(milliseconds: 160);

  /// Content swaps, chips, labels.
  static const standard = Duration(milliseconds: 320);

  /// Screens, sheets, arrivals of new content.
  static const emphasis = Duration(milliseconds: 460);

  /// The delay between siblings in a staggered entrance.
  static const stagger = Duration(milliseconds: 55);

  /// Material 3 emphasized decelerate: fast out of the gate, long soft
  /// landing. The default for anything entering.
  static const Curve enter = Cubic(0.05, 0.7, 0.1, 1.0);

  /// Emphasized accelerate, for anything leaving.
  static const Curve exit = Cubic(0.3, 0.0, 0.8, 0.15);

  /// A small overshoot for things that pop into place (badges, checks).
  static const Curve pop = Cubic(0.34, 1.45, 0.64, 1.0);

  /// Whether the driver asked the system to remove animations.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [duration], or zero when animations are switched off.
  static Duration of(BuildContext context, Duration duration) =>
      reduced(context) ? Duration.zero : duration;

  /// Turns off looping ambient motion (pulses, shimmer, breathing glows).
  /// Widget tests set this so `pumpAndSettle` can settle; one-shot
  /// transitions still run.
  static bool ambientEnabled = true;

  static bool ambient(BuildContext context) =>
      ambientEnabled && !reduced(context);

  /// Fade plus a short rise and a whisper of scale: the transition for an
  /// [AnimatedSwitcher] swapping one piece of content for another.
  static Widget fadeThrough(Widget child, Animation<double> animation) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: enter,
      reverseCurve: exit,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, .12),
          end: Offset.zero,
        ).animate(curved),
        child: ScaleTransition(
          scale: Tween(begin: .96, end: 1.0).animate(curved),
          child: child,
        ),
      ),
    );
  }

  /// Keeps the outgoing and incoming children of an [AnimatedSwitcher]
  /// stacked on the same baseline instead of centring them.
  static Widget topLayout(Widget? current, List<Widget> previous) =>
      Stack(alignment: Alignment.topLeft, children: [...previous, ?current]);
}

/// Haptics with one vocabulary: a tick for selection, a thud for commitment,
/// a double knock for something that needs the driver's attention.
abstract final class KarryamHaptics {
  static void selection() => HapticFeedback.selectionClick();
  static void tap() => HapticFeedback.lightImpact();
  static void confirm() => HapticFeedback.mediumImpact();
  static void success() => HapticFeedback.heavyImpact();

  static Future<void> alert() async {
    await HapticFeedback.heavyImpact();
    await Future<void>.delayed(const Duration(milliseconds: 90));
    await HapticFeedback.heavyImpact();
  }
}

/// Page transition for every pushed screen: the new page glides in from the
/// right while fading up; the page underneath recedes a little and dims.
/// Reads as depth rather than a flat swap.
class KarryamPageTransitionsBuilder extends PageTransitionsBuilder {
  const KarryamPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 420);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 320);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (KarryamMotion.reduced(context)) {
      return FadeTransition(opacity: animation, child: child);
    }
    final incoming = CurvedAnimation(
      parent: animation,
      curve: KarryamMotion.enter,
      reverseCurve: KarryamMotion.exit,
    );
    final outgoing = CurvedAnimation(
      parent: secondaryAnimation,
      curve: KarryamMotion.enter,
      reverseCurve: KarryamMotion.exit,
    );
    final tokens = KarryamDesignTokens.of(context);
    final behind = AnimatedBuilder(
      animation: outgoing,
      child: child,
      builder: (context, child) {
        final t = outgoing.value;
        return Transform.translate(
          offset: Offset(-36 * t, 0),
          child: Transform.scale(
            scale: 1 - .04 * t,
            // A scrim, not a colour filter: a filter would force the map's
            // platform view through an extra compositing layer.
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                color: tokens.shadow.withValues(alpha: .45 * t),
              ),
              child: child,
            ),
          ),
        );
      },
    );
    return FadeTransition(
      opacity: CurvedAnimation(
        parent: animation,
        curve: const Interval(0, .55, curve: Curves.easeOut),
      ),
      child: SlideTransition(
        position: Tween(
          begin: const Offset(.18, 0),
          end: Offset.zero,
        ).animate(incoming),
        child: behind,
      ),
    );
  }
}

/// Shrinks a touch under the finger and springs back on release, so every
/// tappable surface feels physical. Purely visual: it never claims the tap,
/// so the child's own [InkWell] or button still handles it.
class KarryamPressable extends StatefulWidget {
  const KarryamPressable({
    super.key,
    required this.child,
    this.enabled = true,
    this.scale = .965,
  });

  final Widget child;
  final bool enabled;

  /// The size the child shrinks to while pressed.
  final double scale;

  @override
  State<KarryamPressable> createState() => _KarryamPressableState();
}

class _KarryamPressableState extends State<KarryamPressable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 110),
    reverseDuration: const Duration(milliseconds: 380),
  );

  late final Animation<double> _scale = Tween(begin: 1.0, end: widget.scale)
      .animate(
        CurvedAnimation(
          parent: _press,
          curve: Curves.easeOut,
          // Releasing overshoots a hair past full size, then settles.
          reverseCurve: Curves.easeInBack,
        ),
      );

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _down(PointerDownEvent _) {
    if (widget.enabled && !KarryamMotion.reduced(context)) _press.forward();
  }

  void _up([PointerEvent? _]) {
    if (_press.value > 0) _press.reverse();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerUp: _up,
    onPointerCancel: _up,
    child: ScaleTransition(scale: _scale, child: widget.child),
  );
}

/// Fades and rises [child] into place once, when it first appears.
///
/// Give siblings increasing [index] values for a staggered cascade; the
/// delay is capped so long lists never make the driver wait.
class KarryamReveal extends StatefulWidget {
  const KarryamReveal({
    super.key,
    required this.child,
    this.index = 0,
    this.offset = const Offset(0, 24),
    this.duration = KarryamMotion.emphasis,
    this.scale = .98,
  });

  final Widget child;
  final int index;

  /// Where the child starts, relative to its resting place.
  final Offset offset;
  final Duration duration;
  final double scale;

  @override
  State<KarryamReveal> createState() => _KarryamRevealState();
}

class _KarryamRevealState extends State<KarryamReveal>
    with SingleTickerProviderStateMixin {
  static const _maxSteps = 8;

  late final Duration _delay =
      KarryamMotion.stagger * math.min(widget.index, _maxSteps);
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _delay + widget.duration,
  );
  late final Animation<double> _t = CurvedAnimation(
    parent: _controller,
    curve: Interval(
      _delay.inMicroseconds / (_delay + widget.duration).inMicroseconds,
      1,
      curve: KarryamMotion.enter,
    ),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller.isAnimating || _controller.isCompleted) return;
    if (KarryamMotion.reduced(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _t,
    child: widget.child,
    builder: (context, child) {
      final t = _t.value;
      return Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: widget.offset * (1 - t),
          child: Transform.scale(
            scale: widget.scale + (1 - widget.scale) * t,
            child: child,
          ),
        ),
      );
    },
  );
}

/// Wraps each of [children] in a [KarryamReveal] with a rising index.
List<Widget> karryamStagger(List<Widget> children, {int start = 0}) => [
  for (var i = 0; i < children.length; i++)
    KarryamReveal(index: start + i, child: children[i]),
];

/// A number that rolls to its new value instead of jumping: earnings,
/// balances, counts. The first build counts up from zero.
class KarryamCountUp extends StatelessWidget {
  const KarryamCountUp({
    super.key,
    required this.value,
    required this.format,
    this.style,
    this.duration = const Duration(milliseconds: 900),
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.textAlign,
  });

  final int value;
  final String Function(int value) format;
  final TextStyle? style;
  final Duration duration;
  final int maxLines;
  final TextOverflow overflow;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => Semantics(
    // Screen readers hear the final figure once, not every frame.
    label: format(value),
    excludeSemantics: true,
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.toDouble()),
      duration: KarryamMotion.of(context, duration),
      curve: Curves.easeOutExpo,
      builder: (context, v, _) => Text(
        format(v.round()),
        maxLines: maxLines,
        overflow: overflow,
        textAlign: textAlign,
        style: (style ?? const TextStyle()).copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ),
  );
}

/// A soft light sweeping across its child: the loading state for content
/// whose shape is already known. Wrap [KarryamSkeleton] blocks in one.
class KarryamShimmer extends StatefulWidget {
  const KarryamShimmer({super.key, required this.child});

  final Widget child;

  @override
  State<KarryamShimmer> createState() => _KarryamShimmerState();
}

class _KarryamShimmerState extends State<KarryamShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (KarryamMotion.ambient(context)) {
      if (!_sweep.isAnimating) _sweep.repeat();
    } else {
      _sweep
        ..stop()
        ..value = .5;
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final base = tokens.dark
        ? Colors.white.withValues(alpha: .07)
        : Colors.black.withValues(alpha: .06);
    final light = tokens.dark
        ? Colors.white.withValues(alpha: .16)
        : Colors.white.withValues(alpha: .9);
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _sweep,
        child: widget.child,
        builder: (context, child) {
          final x = -1.5 + _sweep.value * 3;
          return ShaderMask(
            blendMode: BlendMode.srcATop,
            shaderCallback: (rect) => LinearGradient(
              begin: Alignment(x - 1, -.3),
              end: Alignment(x + 1, .3),
              colors: [base, light, base],
              stops: const [.35, .5, .65],
            ).createShader(rect),
            child: child,
          );
        },
      ),
    );
  }
}

/// A rounded block standing in for content that is still loading.
class KarryamSkeleton extends StatelessWidget {
  const KarryamSkeleton({
    super.key,
    this.width,
    required this.height,
    this.radius = 12,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}

/// A shimmering stack of card outlines for a list that is loading.
class KarryamSkeletonList extends StatelessWidget {
  const KarryamSkeletonList({super.key, this.count = 4, this.itemHeight = 92});

  final int count;
  final double itemHeight;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Semantics(
      label: 'Loading',
      child: KarryamShimmer(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < count; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Container(
                    height: itemHeight,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .4),
                      borderRadius: BorderRadius.circular(tokens.radiusCard),
                    ),
                    child: Row(
                      children: [
                        const KarryamSkeleton(
                          width: 44,
                          height: 44,
                          radius: 14,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FractionallySizedBox(
                                widthFactor: i.isEven ? .7 : .55,
                                child: const KarryamSkeleton(height: 14),
                              ),
                              const SizedBox(height: 10),
                              FractionallySizedBox(
                                widthFactor: i.isEven ? .4 : .5,
                                child: const KarryamSkeleton(height: 10),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rings rippling outward from the centre: "live", "listening",
/// "searching for you". Draws nothing when [active] is false.
class KarryamPulseRings extends StatefulWidget {
  const KarryamPulseRings({
    super.key,
    required this.color,
    required this.size,
    this.active = true,
    this.rings = 3,
    this.period = const Duration(milliseconds: 2400),
    this.child,
  });

  final Color color;
  final double size;
  final bool active;
  final int rings;
  final Duration period;
  final Widget? child;

  @override
  State<KarryamPulseRings> createState() => _KarryamPulseRingsState();
}

class _KarryamPulseRingsState extends State<KarryamPulseRings>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: widget.period,
  );

  void _sync() {
    if (widget.active && KarryamMotion.ambient(context)) {
      if (!_wave.isAnimating) _wave.repeat();
    } else {
      _wave.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant KarryamPulseRings oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: widget.size,
    child: Stack(
      alignment: Alignment.center,
      children: [
        if (widget.active)
          Positioned.fill(
            child: ExcludeSemantics(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _RingsPainter(
                    _wave,
                    widget.color,
                    widget.rings,
                    animate: _wave.isAnimating,
                  ),
                ),
              ),
            ),
          ),
        ?widget.child,
      ],
    ),
  );
}

class _RingsPainter extends CustomPainter {
  _RingsPainter(this.wave, this.color, this.rings, {required this.animate})
    : super(repaint: wave);

  final Animation<double> wave;
  final Color color;
  final int rings;
  final bool animate;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final maxR = size.shortestSide / 2;
    for (var i = 0; i < rings; i++) {
      // Static rings at even spacing when motion is off.
      final phase = animate ? (wave.value + i / rings) % 1 : (i + 1) / rings;
      final eased = Curves.easeOut.transform(phase);
      final radius = maxR * (.35 + .65 * eased);
      final alpha = animate ? (1 - phase) * .55 : .25;
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..color = color.withValues(alpha: alpha * .35)
          ..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..color = color.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingsPainter old) =>
      old.color != color || old.rings != rings || old.animate != animate;
}

/// A slow, breathing glow under a call to action, inviting the tap.
class KarryamBreathingGlow extends StatefulWidget {
  const KarryamBreathingGlow({
    super.key,
    required this.child,
    required this.color,
    this.active = true,
    this.radius = 20,
  });

  final Widget child;
  final Color color;
  final bool active;
  final double radius;

  @override
  State<KarryamBreathingGlow> createState() => _KarryamBreathingGlowState();
}

class _KarryamBreathingGlowState extends State<KarryamBreathingGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  void _sync() {
    if (widget.active && KarryamMotion.ambient(context)) {
      if (!_breath.isAnimating) _breath.repeat(reverse: true);
    } else {
      _breath.stop();
      _breath.value = widget.active ? .5 : 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant KarryamBreathingGlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _sync();
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _breath,
    child: widget.child,
    builder: (context, child) {
      final t = Curves.easeInOut.transform(_breath.value);
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          boxShadow: widget.active
              ? [
                  BoxShadow(
                    color: widget.color.withValues(alpha: .18 + .22 * t),
                    blurRadius: 14 + 16 * t,
                    spreadRadius: 1 * t,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: child,
      );
    },
  );
}

/// A dot that softly throbs: "waiting", "live", "unread".
class KarryamPulseDot extends StatefulWidget {
  const KarryamPulseDot({super.key, required this.color, this.size = 8});

  final Color color;
  final double size;

  @override
  State<KarryamPulseDot> createState() => _KarryamPulseDotState();
}

class _KarryamPulseDotState extends State<KarryamPulseDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _beat = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (KarryamMotion.ambient(context)) {
      if (!_beat.isAnimating) _beat.repeat();
    } else {
      _beat.stop();
    }
  }

  @override
  void dispose() {
    _beat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: widget.size * 2.4,
    child: AnimatedBuilder(
      animation: _beat,
      builder: (context, _) {
        final t = _beat.value;
        return Stack(
          alignment: Alignment.center,
          children: [
            if (_beat.isAnimating)
              Container(
                width: widget.size * (1 + 1.4 * t),
                height: widget.size * (1 + 1.4 * t),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.color.withValues(alpha: .45 * (1 - t)),
                ),
              ),
            Container(
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.color,
              ),
            ),
          ],
        );
      },
    ),
  );
}
