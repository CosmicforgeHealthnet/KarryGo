import 'package:flutter/material.dart';

/// The home header's chat, bell and cart icons, drawn to match the approved
/// reference: round 2 px lines, near-black in light mode.
enum HeaderGlyphKind { chat, bell, cart }

class HeaderGlyph extends StatelessWidget {
  const HeaderGlyph(this.kind, {super.key, this.size = 24});
  final HeaderGlyphKind kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = Theme.of(context).brightness == Brightness.dark
        ? scheme.onSurface
        : const Color(0xFF111418);
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _GlyphPainter(kind, color)),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.kind, this.color);
  final HeaderGlyphKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on a 24 x 24 grid and scaled to the requested size.
    canvas.scale(size.width / 24, size.height / 24);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (kind) {
      case HeaderGlyphKind.chat:
        // Oval bubble with a small tail at the bottom left.
        final oval = Rect.fromCenter(
          center: const Offset(12.6, 11),
          width: 18.4,
          height: 14.6,
        );
        canvas.drawPath(
          Path()
            ..arcTo(oval, 2.62, 5.67, true)
            ..lineTo(4.4, 20.4)
            ..close(),
          line,
        );
      case HeaderGlyphKind.bell:
        canvas.drawPath(
          Path()
            ..moveTo(12, 2.8)
            ..lineTo(12, 4.6)
            ..moveTo(6.3, 16)
            ..lineTo(6.3, 11)
            ..cubicTo(6.3, 7.6, 8.8, 4.8, 12, 4.8)
            ..cubicTo(15.2, 4.8, 17.7, 7.6, 17.7, 11)
            ..lineTo(17.7, 16)
            ..lineTo(19.6, 18)
            ..lineTo(4.4, 18)
            ..close()
            ..moveTo(10, 20.3)
            ..arcToPoint(
              const Offset(14, 20.3),
              radius: const Radius.circular(2.1),
              clockwise: false,
            ),
          line,
        );
      case HeaderGlyphKind.cart:
        canvas.drawPath(
          Path()
            ..moveTo(2.4, 3.8)
            ..lineTo(5, 3.8)
            ..lineTo(7.4, 15)
            ..lineTo(18.6, 15)
            ..moveTo(5.7, 7.2)
            ..lineTo(20.8, 7.2)
            ..lineTo(19.4, 12)
            ..lineTo(6.7, 12),
          line,
        );
        final wheel = Paint()..color = color;
        canvas.drawCircle(const Offset(8.6, 19.2), 1.7, wheel);
        canvas.drawCircle(const Offset(17.4, 19.2), 1.7, wheel);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.kind != kind || old.color != color;
}
