import '../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../shared/design/customer_journey.dart';

/// One calm entrance, with no movement when reduced motion is enabled.
class ProfileReveal extends StatelessWidget {
  const ProfileReveal({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: Duration(
      milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 320,
    ),
    curve: Curves.easeOutCubic,
    child: child,
    builder: (_, value, child) => Opacity(
      opacity: value,
      child: Transform.translate(
        offset: Offset(0, 12 * (1 - value)),
        child: child,
      ),
    ),
  );
}

class ProfileRoute<T> extends PageRouteBuilder<T> {
  ProfileRoute({required WidgetBuilder builder})
    : super(
        pageBuilder: (context, animation, secondaryAnimation) =>
            builder(context),
        transitionDuration: const Duration(milliseconds: 280),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          if (MediaQuery.disableAnimationsOf(context)) return child;
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween(
                begin: const Offset(.035, 0),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      );
}

/// Small editorial drawings, drawn locally so empty states never need a network.
class ProfileArtwork extends StatelessWidget {
  const ProfileArtwork({super.key, this.places = false});
  final bool places;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      height: 156,
      width: 220,
      child: CustomPaint(painter: _ProfilePainter(places)),
    ),
  );
}

class ProfileEmptyState extends StatelessWidget {
  const ProfileEmptyState({
    super.key,
    required this.title,
    required this.message,
    required this.action,
    required this.onAction,
    this.places = false,
  });
  final String title, message, action;
  final VoidCallback onAction;
  final bool places;
  @override
  Widget build(BuildContext context) => ProfileReveal(
    child: JourneyCard(
      child: Column(
        children: [
          ProfileArtwork(places: places),
          const SizedBox(height: 20),
          Text(
            title,
            textAlign: TextAlign.center,
            style: customerTextStyle(
              context,
              journeyTitle,
            ).copyWith(fontSize: 25),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: customerTextStyle(context, journeyBody),
          ),
          const SizedBox(height: 24),
          JourneyButton(label: action, onPressed: onAction),
        ],
      ),
    ),
  );
}

class _ProfilePainter extends CustomPainter {
  const _ProfilePainter(this.places);
  final bool places;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 220, size.height / 156);
    final line = Paint()
      ..color = journeyInk
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(19, 14, 182, 130),
        const Radius.circular(42),
      ),
      Paint()..color = const Color(0xFFEDF4EF),
    );
    if (places) {
      final map = Path()
        ..moveTo(32, 47)
        ..lineTo(80, 30)
        ..lineTo(130, 47)
        ..lineTo(187, 31)
        ..lineTo(187, 119)
        ..lineTo(135, 135)
        ..lineTo(80, 117)
        ..lineTo(32, 133)
        ..close();
      canvas.drawPath(map, Paint()..color = Colors.white);
      canvas.drawPath(map, line);
      canvas.drawLine(
        const Offset(80, 30),
        const Offset(80, 117),
        line..color = const Color(0xFFC7DCD0),
      );
      canvas.drawLine(const Offset(135, 48), const Offset(135, 135), line);
      canvas.drawPath(
        Path()
          ..moveTo(48, 108)
          ..cubicTo(70, 78, 105, 128, 145, 91),
        line..color = journeyTeal,
      );
      final pin = Path()
        ..moveTo(158, 82)
        ..cubicTo(106, 38, 140, 10, 158, 18)
        ..cubicTo(193, 20, 191, 55, 158, 82)
        ..close();
      canvas.drawPath(pin, Paint()..color = journeyTeal);
      canvas.drawCircle(
        const Offset(159, 40),
        8,
        Paint()..color = Colors.white,
      );
      canvas.drawCircle(const Offset(48, 108), 4, Paint()..color = journeyInk);
    } else {
      canvas.save();
      canvas.translate(50, 29);
      canvas.rotate(-.1);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(0, 0, 122, 98),
          const Radius.circular(18),
        ),
        Paint()..color = Colors.white,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(0, 0, 122, 98),
          const Radius.circular(18),
        ),
        line,
      );
      canvas.drawCircle(
        const Offset(35, 30),
        12,
        Paint()..color = const Color(0xFFBBDDCF),
      );
      canvas.drawPath(
        Path()
          ..moveTo(16, 66)
          ..cubicTo(16, 43, 54, 43, 54, 66),
        line,
      );
      canvas.drawLine(
        const Offset(70, 29),
        const Offset(103, 29),
        line..color = journeyTeal,
      );
      canvas.drawLine(
        const Offset(70, 42),
        const Offset(94, 42),
        line..color = const Color(0xFFB5C8BD),
      );
      canvas.drawLine(const Offset(19, 81), const Offset(103, 81), line);
      canvas.restore();
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(132, 91, 52, 42),
          const Radius.circular(14),
        ),
        Paint()..color = journeyTeal,
      );
      canvas.drawPath(
        Path()
          ..moveTo(146, 112)
          ..lineTo(155, 120)
          ..lineTo(172, 103),
        line..color = journeyInk,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ProfilePainter oldDelegate) =>
      places != oldDelegate.places;
}
