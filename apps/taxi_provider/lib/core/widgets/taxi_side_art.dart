import 'package:flutter/material.dart';

/// A yellow taxi seen from the side, nose to the left: chequered door
/// band, roof sign, tinted glass. Drawn, not a photo, so it stays sharp at
/// any size and matches the top-down cab on the map.
///
/// The art keeps its 5:2 shape inside whatever box it is given, centred
/// across and resting on the bottom edge.
class TaxiSideArt extends StatelessWidget {
  const TaxiSideArt({super.key});

  /// Width over height of the drawing.
  static const aspectRatio = 300 / 120;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        painter: const _TaxiSidePainter(),
        child: const SizedBox.expand(),
      ),
    ),
  );
}

class _TaxiSidePainter extends CustomPainter {
  const _TaxiSidePainter();

  static const _yellow = Color(0xFFFFC21A);
  static const _yellowLight = Color(0xFFFFD95C);
  static const _yellowDark = Color(0xFFD99A00);
  static const _outline = Color(0xFF2B2100);
  static const _glass = Color(0xFF1C2733);
  static const _glassLight = Color(0xFF3A4E63);
  static const _tyre = Color(0xFF141414);

  @override
  void paint(Canvas canvas, Size size) {
    // Work in a 300 x 120 space, fitted inside the box.
    final scale = (size.width / 300) < (size.height / 120)
        ? size.width / 300
        : size.height / 120;
    canvas.save();
    canvas.translate((size.width - 300 * scale) / 2, size.height - 120 * scale);
    canvas.scale(scale);

    // Ground shadow.
    canvas.drawOval(
      const Rect.fromLTWH(14, 100, 280, 14),
      Paint()
        ..color = Colors.black.withValues(alpha: .38)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );

    // Body, with the wheel arches cut out of the sill.
    final body = Path()
      ..moveTo(22, 96)
      ..quadraticBezierTo(8, 94, 8, 82)
      ..quadraticBezierTo(8, 70, 18, 66)
      ..quadraticBezierTo(56, 56, 102, 54)
      ..quadraticBezierTo(122, 36, 142, 30)
      ..quadraticBezierTo(176, 24, 206, 28)
      ..quadraticBezierTo(232, 38, 252, 52)
      ..quadraticBezierTo(284, 54, 290, 60)
      ..quadraticBezierTo(296, 74, 292, 86)
      ..quadraticBezierTo(290, 96, 280, 96)
      ..lineTo(258, 96)
      ..arcToPoint(
        const Offset(206, 96),
        radius: const Radius.circular(26),
        clockwise: false,
      )
      ..lineTo(98, 96)
      ..arcToPoint(
        const Offset(46, 96),
        radius: const Radius.circular(26),
        clockwise: false,
      )
      ..close();
    canvas.drawPath(
      body,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_yellowLight, _yellow, _yellow, _yellowDark],
          stops: [0, .35, .7, 1],
        ).createShader(const Rect.fromLTWH(0, 24, 300, 76)),
    );

    // Chequered band along the doors, clipped to the body.
    canvas.save();
    canvas.clipPath(body);
    const cell = 6.0;
    for (var row = 0; row < 2; row++) {
      for (var i = 0; i < 26; i++) {
        final x = 92 + i * cell;
        if (x > 250) break;
        canvas.drawRect(
          Rect.fromLTWH(x, 70 + row * cell, cell, cell),
          Paint()..color = (i + row).isEven ? _outline : Colors.white,
        );
      }
    }
    // Lower sill shade.
    canvas.drawRect(
      const Rect.fromLTWH(0, 88, 300, 10),
      Paint()..color = _yellowDark.withValues(alpha: .55),
    );
    canvas.restore();

    canvas.drawPath(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeJoin = StrokeJoin.round
        ..color = _outline,
    );

    // Shoulder highlight.
    canvas.drawPath(
      Path()
        ..moveTo(30, 66)
        ..quadraticBezierTo(150, 56, 270, 60),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: .45),
    );

    // Glass: windscreen to rear window, split by the pillar.
    final glass = Path()
      ..moveTo(110, 55)
      ..quadraticBezierTo(126, 40, 144, 35)
      ..quadraticBezierTo(176, 30, 204, 33)
      ..quadraticBezierTo(226, 42, 240, 53)
      ..close();
    canvas.drawPath(
      glass,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_glassLight, _glass],
        ).createShader(const Rect.fromLTWH(110, 30, 130, 26)),
    );
    canvas.drawPath(
      Path()
        ..moveTo(136, 52)
        ..lineTo(152, 36)
        ..lineTo(160, 36)
        ..lineTo(146, 52)
        ..close(),
      Paint()..color = Colors.white.withValues(alpha: .16),
    );
    canvas.drawLine(
      const Offset(176, 32),
      const Offset(174, 55),
      Paint()
        ..strokeWidth = 5
        ..color = _yellowDark,
    );

    // Door seams and handles.
    final seam = Paint()
      ..strokeWidth = 1
      ..color = _outline.withValues(alpha: .55);
    canvas.drawLine(const Offset(174, 56), const Offset(176, 94), seam);
    canvas.drawLine(const Offset(110, 56), const Offset(108, 94), seam);
    final handle = Paint()..color = _outline.withValues(alpha: .7);
    for (final x in [148.0, 210.0]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, 63, 12, 3),
          const Radius.circular(1.5),
        ),
        handle,
      );
    }

    // Side mirror.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(102, 47, 10, 7),
        const Radius.circular(3),
      ),
      Paint()..color = _outline,
    );

    // Roof sign.
    final sign = RRect.fromRectAndRadius(
      const Rect.fromLTWH(152, 15, 40, 12),
      const Radius.circular(3),
    );
    canvas.drawRect(
      const Rect.fromLTWH(166, 26, 12, 4),
      Paint()..color = _outline,
    );
    canvas.drawRRect(sign, Paint()..color = Colors.white);
    canvas.drawRRect(
      sign,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = _outline,
    );
    final label = TextPainter(
      text: const TextSpan(
        text: 'TAXI',
        style: TextStyle(
          color: _outline,
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    label.paint(canvas, Offset(172 - label.width / 2, 21 - label.height / 2));
    label.dispose();

    // Head and tail lights.
    canvas.drawPath(
      Path()
        ..moveTo(12, 70)
        ..quadraticBezierTo(22, 66, 36, 66)
        ..lineTo(30, 74)
        ..quadraticBezierTo(18, 76, 12, 74)
        ..close(),
      Paint()..color = const Color(0xFFFFF7D6),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(284, 62, 8, 10),
        const Radius.circular(2),
      ),
      Paint()..color = const Color(0xFFE5383B),
    );
    // Bumpers.
    final bumper = Paint()..color = _outline.withValues(alpha: .85);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(8, 84, 26, 5),
        const Radius.circular(2.5),
      ),
      bumper,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(270, 84, 24, 5),
        const Radius.circular(2.5),
      ),
      bumper,
    );

    // Wheels.
    for (final cx in [72.0, 232.0]) {
      _wheel(canvas, Offset(cx, 96));
    }

    canvas.restore();
  }

  void _wheel(Canvas canvas, Offset c) {
    canvas.drawCircle(c, 21, Paint()..color = _tyre);
    canvas.drawCircle(
      c,
      13,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFFE6E6E6), Color(0xFF8C8C8C)],
        ).createShader(Rect.fromCircle(center: c, radius: 13)),
    );
    final spoke = Paint()
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF5C5C5C);
    const dirs = [
      Offset(0, -1),
      Offset(.95, -.31),
      Offset(.59, .81),
      Offset(-.59, .81),
      Offset(-.95, -.31),
    ];
    for (final d in dirs) {
      canvas.drawLine(c + d * 4, c + d * 11, spoke);
    }
    canvas.drawCircle(c, 3.5, Paint()..color = const Color(0xFF3A3A3A));
  }

  @override
  bool shouldRepaint(_TaxiSidePainter oldDelegate) => false;
}
