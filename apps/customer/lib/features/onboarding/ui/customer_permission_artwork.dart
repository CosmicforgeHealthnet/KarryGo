import 'package:flutter/material.dart';

class CustomerPermissionArtwork extends StatelessWidget {
  const CustomerPermissionArtwork({super.key, required this.notifications});
  final bool notifications;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: notifications
        ? 'Illustration of a phone with message cards and a paper plane'
        : 'Illustration of a folded street map with a coral location pin',
    child: TweenAnimationBuilder<double>(
      key: ValueKey(notifications),
      tween: Tween(begin: 0, end: 1),
      duration: Duration(
        milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 450,
      ),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, (1 - value) * 18),
          child: child,
        ),
      ),
      child: CustomPaint(
        painter: _PermissionScene(notifications: notifications),
        size: const Size(350, 250),
      ),
    ),
  );
}

class _PermissionScene extends CustomPainter {
  const _PermissionScene({required this.notifications});
  final bool notifications;
  static const navy = Color(0xFF183349);
  static const coral = Color(0xFFED8068);
  static const lavender = Color(0xFFA99BE8);

  void panel(Canvas canvas, Rect rect, Color color, {double radius = 18}) =>
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(radius)),
        Paint()..color = color,
      );
  void line(Canvas canvas, Offset from, Offset to, Color color, double width) =>
      canvas.drawLine(
        from,
        to,
        Paint()
          ..color = color
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round,
      );

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(
      (size.width - 350 * (size.width / 350).clamp(0.0, 1.2)) / 2,
      0,
    );
    canvas.scale((size.width / 350).clamp(0.0, 1.2), size.height / 250);
    if (notifications) {
      _messages(canvas);
    } else {
      _map(canvas);
    }
    canvas.restore();
  }

  void _map(Canvas c) {
    panel(
      c,
      const Rect.fromLTWH(40, 20, 270, 210),
      const Color(0xFFF2EAE2),
      radius: 65,
    );
    c.save();
    c.translate(174, 152);
    c.rotate(-.11);
    final paper = Path()
      ..moveTo(-139, -46)
      ..lineTo(-49, -65)
      ..lineTo(42, -43)
      ..lineTo(137, -64)
      ..lineTo(128, 65)
      ..lineTo(40, 86)
      ..lineTo(-49, 63)
      ..lineTo(-139, 82)
      ..close();
    c.drawShadow(paper, navy.withValues(alpha: .15), 12, true);
    c.drawPath(paper, Paint()..color = const Color(0xFFFFFEF8));
    c.save();
    c.clipPath(paper);
    c.drawPath(
      Path()
        ..moveTo(-49, -65)
        ..lineTo(42, -43)
        ..lineTo(40, 86)
        ..lineTo(-49, 63)
        ..close(),
      Paint()..color = const Color(0xFFE7EEE8),
    );
    c.drawPath(
      Path()
        ..moveTo(70, -70)
        ..cubicTo(-10, -35, 120, 4, 54, 93),
      Paint()
        ..color = const Color(0xFFB9D9ED)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 22,
    );
    for (final y in [-28.0, 25.0, 63.0]) {
      line(c, Offset(-150, y), Offset(140, y - 32), Colors.white, 9);
    }
    line(c, const Offset(-105, -90), const Offset(-77, 100), Colors.white, 10);
    line(c, const Offset(1, -80), const Offset(14, 100), Colors.white, 10);
    for (final r in [
      const Rect.fromLTWH(-126, -35, 28, 25),
      const Rect.fromLTWH(-65, 33, 23, 23),
      const Rect.fromLTWH(92, -10, 35, 26),
    ]) {
      panel(c, r, const Color(0xFFC7D5C2), radius: 5);
    }
    c.restore();
    line(
      c,
      const Offset(-49, -62),
      const Offset(-49, 62),
      const Color(0xFFD9E0D6),
      1,
    );
    c.restore();
    final pin = Path()
      ..moveTo(191, 155)
      ..cubicTo(177, 137, 153, 110, 153, 83)
      ..cubicTo(153, 34, 229, 34, 229, 83)
      ..cubicTo(229, 110, 205, 137, 191, 155)
      ..close();
    c.drawShadow(pin, coral.withValues(alpha: .35), 12, true);
    c.drawPath(pin, Paint()..color = coral);
    c.drawCircle(
      const Offset(191, 82),
      13,
      Paint()..color = const Color(0xFFFFF4E5),
    );
    panel(c, const Rect.fromLTWH(28, 46, 66, 38), navy, radius: 12);
    line(
      c,
      const Offset(42, 65),
      const Offset(77, 65),
      const Color(0xFFF7DFAD),
      4,
    );
    c.drawPath(
      Path()
        ..moveTo(62, 83)
        ..lineTo(70, 93)
        ..lineTo(78, 82)
        ..close(),
      Paint()..color = navy,
    );
    line(c, const Offset(285, 39), const Offset(285, 55), lavender, 3);
    line(c, const Offset(277, 47), const Offset(293, 47), lavender, 3);
  }

  void _messages(Canvas c) {
    panel(
      c,
      const Rect.fromLTWH(45, 14, 262, 220),
      const Color(0xFFECE8F8),
      radius: 64,
    );
    c.save();
    c.translate(170, 126);
    c.rotate(.11);
    panel(c, const Rect.fromLTWH(-52, -103, 118, 218), navy, radius: 25);
    panel(
      c,
      const Rect.fromLTWH(-44, -94, 102, 201),
      const Color(0xFFF9F5EF),
      radius: 19,
    );
    panel(c, const Rect.fromLTWH(-14, -91, 42, 8), navy, radius: 5);
    panel(
      c,
      const Rect.fromLTWH(-31, -55, 76, 53),
      const Color(0xFFDBD3F4),
      radius: 11,
    );
    line(c, const Offset(-20, -35), const Offset(29, -35), lavender, 5);
    line(c, const Offset(-20, -20), const Offset(10, -20), lavender, 4);
    panel(
      c,
      const Rect.fromLTWH(-31, 12, 76, 48),
      const Color(0xFFF3DFD2),
      radius: 11,
    );
    line(
      c,
      const Offset(-20, 29),
      const Offset(30, 29),
      coral.withValues(alpha: .6),
      5,
    );
    line(
      c,
      const Offset(-20, 44),
      const Offset(13, 44),
      coral.withValues(alpha: .6),
      4,
    );
    line(
      c,
      const Offset(-6, 92),
      const Offset(23, 92),
      navy.withValues(alpha: .3),
      3,
    );
    c.restore();
    final card = RRect.fromRectAndRadius(
      const Rect.fromLTWH(21, 120, 151, 60),
      const Radius.circular(17),
    );
    c.drawShadow(Path()..addRRect(card), navy.withValues(alpha: .12), 9, true);
    c.drawRRect(card, Paint()..color = Colors.white);
    panel(c, const Rect.fromLTWH(33, 134, 30, 30), coral, radius: 9);
    final envelope = Path()
      ..moveTo(39, 143)
      ..lineTo(48, 151)
      ..lineTo(57, 143);
    c.drawPath(
      envelope,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    line(
      c,
      const Offset(76, 143),
      const Offset(152, 143),
      navy.withValues(alpha: .75),
      5,
    );
    line(
      c,
      const Offset(76, 156),
      const Offset(125, 156),
      const Color(0xFFCDD5DB),
      4,
    );
    final plane = Path()
      ..moveTo(225, 49)
      ..lineTo(309, 23)
      ..lineTo(285, 104)
      ..lineTo(262, 78)
      ..lineTo(239, 88)
      ..lineTo(245, 65)
      ..close();
    c.drawShadow(plane, navy.withValues(alpha: .15), 8, true);
    c.drawPath(plane, Paint()..color = coral);
    c.drawPath(
      Path()
        ..moveTo(245, 65)
        ..lineTo(309, 23)
        ..lineTo(262, 78)
        ..lineTo(239, 88)
        ..close(),
      Paint()..color = const Color(0xFFFFC9AF),
    );
    line(c, const Offset(276, 191), const Offset(276, 207), lavender, 3);
    line(c, const Offset(268, 199), const Offset(284, 199), lavender, 3);
  }

  @override
  bool shouldRepaint(_PermissionScene oldDelegate) =>
      oldDelegate.notifications != notifications;
}
