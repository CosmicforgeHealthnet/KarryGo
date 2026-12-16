import 'package:flutter/material.dart';

/// Small shaded objects for the navigation, in the same hand as the cab on
/// the map: lit from the upper left, with a soft shadow beneath.
enum KarryamNavArt { home, taxi, wallet, driver }

class KarryamNavArtIcon extends StatelessWidget {
  const KarryamNavArtIcon(this.art, {super.key, this.size = 34});

  final KarryamNavArt art;
  final double size;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: Size.square(size), painter: _ArtPainter(art)),
  );
}

/// Draws on a 32 x 32 grid.
class _ArtPainter extends CustomPainter {
  const _ArtPainter(this.art);

  final KarryamNavArt art;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 32, size.height / 32);
    switch (art) {
      case KarryamNavArt.home:
        _home(canvas);
      case KarryamNavArt.taxi:
        _taxi(canvas);
      case KarryamNavArt.wallet:
        _wallet(canvas);
      case KarryamNavArt.driver:
        _driver(canvas);
    }
  }

  static Paint _fill(Color color) => Paint()..color = color;

  static Paint _shade(
    Rect rect,
    List<Color> colors, {
    Alignment from = Alignment.topCenter,
    Alignment to = Alignment.bottomCenter,
  }) => Paint()
    ..shader = LinearGradient(
      begin: from,
      end: to,
      colors: colors,
    ).createShader(rect);

  static RRect _box(double l, double t, double w, double h, double r) =>
      RRect.fromRectAndRadius(Rect.fromLTWH(l, t, w, h), Radius.circular(r));

  static void _ground(Canvas canvas, double width) => canvas.drawOval(
    Rect.fromCenter(center: const Offset(16, 28.4), width: width, height: 3.4),
    Paint()
      ..color = Colors.black.withValues(alpha: .4)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.2),
  );

  static void _home(Canvas c) {
    _ground(c, 25);
    // Chimney, behind the roof.
    c.drawRect(
      const Rect.fromLTWH(21.5, 5, 3.4, 7),
      _shade(
        const Rect.fromLTWH(21.5, 5, 3.4, 7),
        const [Color(0xFFC9694A), Color(0xFF8E3F28)],
        from: Alignment.centerLeft,
        to: Alignment.centerRight,
      ),
    );
    c.drawRRect(_box(21, 4.2, 4.4, 1.7, .5), _fill(const Color(0xFFE7DCC8)));
    // Walls, the right side falling into shade.
    const walls = Rect.fromLTWH(6.5, 13, 19, 15);
    c.drawRRect(
      RRect.fromRectAndRadius(walls, const Radius.circular(1.2)),
      _shade(
        walls,
        const [Color(0xFFFFF8EA), Color(0xFFF1E2C6), Color(0xFFCDB893)],
        from: Alignment.topLeft,
        to: Alignment.bottomRight,
      ),
    );
    // Roof: shadow cast on the walls, then the roof itself.
    final eaves = Path()
      ..moveTo(6.5, 15)
      ..lineTo(16, 7.4)
      ..lineTo(25.5, 15)
      ..lineTo(25.5, 17)
      ..lineTo(16, 9.4)
      ..lineTo(6.5, 17)
      ..close();
    c.drawPath(eaves, _fill(const Color(0x33402A10)));
    final roof = Path()
      ..moveTo(16, 3.2)
      ..lineTo(29.2, 14)
      ..quadraticBezierTo(29.8, 14.9, 28.6, 15.2)
      ..lineTo(26.8, 15.2)
      ..lineTo(16, 6.9)
      ..lineTo(5.2, 15.2)
      ..lineTo(3.4, 15.2)
      ..quadraticBezierTo(2.2, 14.9, 2.8, 14)
      ..close();
    final gable = Path()
      ..moveTo(16, 4.5)
      ..lineTo(26.5, 14.2)
      ..lineTo(5.5, 14.2)
      ..close();
    c.drawPath(
      gable,
      _shade(const Rect.fromLTWH(5, 5, 22, 10), const [
        Color(0xFFF8EBD2),
        Color(0xFFDECBA8),
      ]),
    );
    c.drawPath(
      roof,
      _shade(
        const Rect.fromLTWH(2, 3, 28, 13),
        const [Color(0xFF2BE0C6), Color(0xFF00A892), Color(0xFF006F61)],
        from: Alignment.centerLeft,
        to: Alignment.centerRight,
      ),
    );
    c.drawLine(
      const Offset(3.8, 13.6),
      const Offset(15.8, 3.9),
      Paint()
        ..color = Colors.white.withValues(alpha: .55)
        ..strokeWidth = .6
        ..strokeCap = StrokeCap.round,
    );
    // Lit window.
    c.drawRRect(_box(8.8, 17.4, 5.6, 5.6, .7), _fill(const Color(0xFF8A6A45)));
    c.drawRRect(
      _box(9.5, 18.1, 4.2, 4.2, .4),
      _shade(
        const Rect.fromLTWH(9.5, 18.1, 4.2, 4.2),
        const [Color(0xFFFFF0B0), Color(0xFFFFB938)],
        from: Alignment.topLeft,
        to: Alignment.bottomRight,
      ),
    );
    final bar = Paint()
      ..color = const Color(0xFF8A6A45)
      ..strokeWidth = .55;
    c.drawLine(const Offset(11.6, 18.1), const Offset(11.6, 22.3), bar);
    c.drawLine(const Offset(9.5, 20.2), const Offset(13.7, 20.2), bar);
    // Door.
    c.drawRRect(
      _box(17.4, 17.8, 5.6, 10.2, .8),
      _shade(
        const Rect.fromLTWH(17.4, 17.8, 5.6, 10.2),
        const [Color(0xFFA8683A), Color(0xFF6B3A1B)],
        from: Alignment.topLeft,
        to: Alignment.bottomRight,
      ),
    );
    c.drawCircle(const Offset(21.7, 23.2), .55, _fill(const Color(0xFFFFD86B)));
  }

  static void _taxi(Canvas c) {
    _ground(c, 29);
    // Roof sign.
    c.drawRRect(
      _box(12.2, 5.4, 6.6, 3.2, .9),
      _shade(const Rect.fromLTWH(12.2, 5.4, 6.6, 3.2), const [
        Color(0xFFFFFFFF),
        Color(0xFFFFE08A),
      ]),
    );
    c.drawRRect(_box(13.5, 6.6, 4, .9, .3), _fill(const Color(0xFF2B2100)));
    const paint = [Color(0xFFFFDD55), Color(0xFFFFBE12), Color(0xFFD08C00)];
    // Cabin.
    final cabin = Path()
      ..moveTo(7.2, 16.4)
      ..lineTo(10, 10)
      ..quadraticBezierTo(10.7, 8.4, 12.4, 8.4)
      ..lineTo(19.2, 8.4)
      ..quadraticBezierTo(20.8, 8.4, 21.8, 9.8)
      ..lineTo(26, 16.4)
      ..close();
    c.drawPath(cabin, _shade(const Rect.fromLTWH(7, 8, 19, 9), paint));
    // Windows, with a glint across each.
    final rear = Path()
      ..moveTo(9.4, 15.6)
      ..lineTo(11.4, 10.8)
      ..quadraticBezierTo(11.8, 9.9, 12.8, 9.9)
      ..lineTo(15.2, 9.9)
      ..lineTo(15.2, 15.6)
      ..close();
    final front = Path()
      ..moveTo(16.5, 9.9)
      ..lineTo(19, 9.9)
      ..quadraticBezierTo(20.1, 9.9, 20.7, 10.8)
      ..lineTo(23.7, 15.6)
      ..lineTo(16.5, 15.6)
      ..close();
    for (final pane in [rear, front]) {
      c.drawPath(
        pane,
        _shade(
          pane.getBounds(),
          const [Color(0xFFB9DDEA), Color(0xFF3A5A6C), Color(0xFF1B2C38)],
          from: Alignment.topLeft,
          to: Alignment.bottomRight,
        ),
      );
    }
    // Body.
    final body = Path()
      ..moveTo(2.6, 18)
      ..quadraticBezierTo(2.8, 15.6, 5.4, 15.4)
      ..lineTo(24.6, 15.4)
      ..quadraticBezierTo(29.4, 16, 29.8, 19.2)
      ..lineTo(29.8, 22.6)
      ..quadraticBezierTo(29.8, 24.2, 28.2, 24.2)
      ..lineTo(4, 24.2)
      ..quadraticBezierTo(2.4, 24.2, 2.4, 22.6)
      ..close();
    c.drawPath(body, _shade(const Rect.fromLTWH(2, 15, 28, 10), paint));
    c.drawLine(
      const Offset(5.6, 16.1),
      const Offset(24.6, 16.1),
      Paint()
        ..color = Colors.white.withValues(alpha: .7)
        ..strokeWidth = .6
        ..strokeCap = StrokeCap.round,
    );
    // Chequered strip.
    for (var i = 0; i < 12; i++) {
      c.drawRect(
        Rect.fromLTWH(8 + i * 1.4, 18.7 + (i.isEven ? 0 : .95), 1.4, .95),
        _fill(const Color(0xFF2B2100)),
      );
    }
    c.drawLine(
      const Offset(15.9, 16.4),
      const Offset(15.9, 23),
      Paint()
        ..color = const Color(0x668A5A00)
        ..strokeWidth = .5,
    );
    // Lamps.
    c.drawRRect(_box(27.9, 18, 1.9, 2.1, .8), _fill(const Color(0xFFFFF9DC)));
    c.drawRRect(_box(2.4, 18, 1.5, 2.3, .6), _fill(const Color(0xFFE5383B)));
    // Wheels.
    for (final x in const [8.6, 23.4]) {
      final hub = Offset(x, 24.2);
      c.drawCircle(hub, 4, _fill(const Color(0xFF5E4100)));
      c.drawCircle(hub, 3.5, _fill(const Color(0xFF17191C)));
      c.drawCircle(
        hub,
        1.9,
        _shade(
          Rect.fromCircle(center: hub, radius: 1.9),
          const [Color(0xFFF4F6F8), Color(0xFF7E868E)],
          from: Alignment.topLeft,
          to: Alignment.bottomRight,
        ),
      );
      c.drawCircle(hub, .6, _fill(const Color(0xFF3A3F45)));
    }
  }

  static void _wallet(Canvas c) {
    _ground(c, 26);
    // Banknotes standing out of the top.
    void note(double angle, double left, List<Color> colors) {
      c.save();
      c.translate(16, 16);
      c.rotate(angle);
      final r = Rect.fromLTWH(left, -12, 17, 11);
      c.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(.9)),
        _shade(r, colors, from: Alignment.topLeft, to: Alignment.bottomRight),
      );
      c.drawRRect(
        RRect.fromRectAndRadius(r.deflate(1.1), const Radius.circular(.5)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .4
          ..color = Colors.white.withValues(alpha: .6),
      );
      c.drawCircle(
        Offset(r.center.dx, -8),
        1.9,
        _fill(Colors.white.withValues(alpha: .45)),
      );
      c.restore();
    }

    note(.1, -6.5, const [Color(0xFF4FAE7B), Color(0xFF1F6B45)]);
    note(-.07, -10, const [Color(0xFF86DDA8), Color(0xFF2F9160)]);
    // Leather body.
    const body = Rect.fromLTWH(3.4, 10.6, 25.2, 17.2);
    c.drawRRect(
      RRect.fromRectAndRadius(body, const Radius.circular(3.2)),
      _shade(
        body,
        const [Color(0xFFB9713F), Color(0xFF8A4A22), Color(0xFF572A10)],
        from: Alignment.topLeft,
        to: Alignment.bottomRight,
      ),
    );
    c.drawLine(
      const Offset(6.4, 11.2),
      const Offset(25.6, 11.2),
      Paint()
        ..color = const Color(0xFFE9B184).withValues(alpha: .9)
        ..strokeWidth = .6
        ..strokeCap = StrokeCap.round,
    );
    // Stitching.
    final thread = Paint()
      ..color = const Color(0xFFE3B182).withValues(alpha: .85)
      ..strokeWidth = .55
      ..strokeCap = StrokeCap.round;
    for (var x = 6.4; x < 25.4; x += 2.1) {
      c.drawLine(Offset(x, 25.9), Offset(x + 1.1, 25.9), thread);
      if (x < 19) c.drawLine(Offset(x, 13.1), Offset(x + 1.1, 13.1), thread);
    }
    // Strap and clasp.
    c.drawRRect(
      _box(19, 16.4, 10.8, 6.2, 3.1),
      _fill(Colors.black.withValues(alpha: .3)),
    );
    c.drawRRect(
      _box(19, 15.8, 10.8, 6.2, 3.1),
      _shade(const Rect.fromLTWH(19, 15.8, 10.8, 6.2), const [
        Color(0xFFCB8550),
        Color(0xFF7A3F1B),
      ]),
    );
    const clasp = Offset(22.4, 18.9);
    c.drawCircle(
      clasp,
      1.7,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-.4, -.5),
          colors: [Color(0xFFFFF3C4), Color(0xFFF1B93A), Color(0xFF9A6A08)],
        ).createShader(Rect.fromCircle(center: clasp, radius: 1.7)),
    );
  }

  static void _driver(Canvas c) {
    _ground(c, 24);
    // Shoulders, in a teal shirt.
    final shirt = Path()
      ..moveTo(3.8, 28.2)
      ..quadraticBezierTo(4, 20.8, 11, 19.6)
      ..lineTo(21, 19.6)
      ..quadraticBezierTo(28, 20.8, 28.2, 28.2)
      ..close();
    c.drawPath(
      shirt,
      _shade(
        const Rect.fromLTWH(4, 19, 24, 10),
        const [Color(0xFF2BE0C6), Color(0xFF00A892), Color(0xFF00655A)],
        from: Alignment.topLeft,
        to: Alignment.bottomRight,
      ),
    );
    // Neck, then collar.
    c.drawRRect(_box(13.2, 16, 5.6, 5.8, 2.2), _fill(const Color(0xFF6E3F22)));
    final collar = _fill(const Color(0xFFF4FFFD));
    c.drawPath(
      Path()
        ..moveTo(12.2, 19)
        ..lineTo(16, 22.6)
        ..lineTo(13, 24.4)
        ..lineTo(10.6, 20)
        ..close(),
      collar,
    );
    c.drawPath(
      Path()
        ..moveTo(19.8, 19)
        ..lineTo(16, 22.6)
        ..lineTo(19, 24.4)
        ..lineTo(21.4, 20)
        ..close(),
      collar,
    );
    // Ears and face.
    final skin = _fill(const Color(0xFF8A5230));
    c.drawCircle(const Offset(9.9, 13), 1.4, skin);
    c.drawCircle(const Offset(22.1, 13), 1.4, skin);
    const face = Rect.fromLTWH(10, 5.6, 12, 13.4);
    c.drawRRect(
      RRect.fromRectAndRadius(face, const Radius.circular(6)),
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-.35, -.2),
          radius: .95,
          colors: [Color(0xFFC98A5E), Color(0xFFA2663D), Color(0xFF7A4526)],
        ).createShader(face),
    );
    final dark = _fill(const Color(0xFF2A1509));
    c.drawCircle(const Offset(13.5, 12.6), .75, dark);
    c.drawCircle(const Offset(18.5, 12.6), .75, dark);
    c.drawArc(
      const Rect.fromLTWH(13.4, 12.9, 5.2, 3.6),
      .35,
      2.44,
      false,
      Paint()
        ..color = const Color(0xFF4A2210)
        ..style = PaintingStyle.stroke
        ..strokeWidth = .7
        ..strokeCap = StrokeCap.round,
    );
    // Driver's cap.
    final cap = Path()
      ..moveTo(8.8, 9.4)
      ..quadraticBezierTo(7.4, 5.4, 11, 3.8)
      ..quadraticBezierTo(16, 1.8, 21, 3.8)
      ..quadraticBezierTo(24.6, 5.4, 23.2, 9.4)
      ..close();
    c.drawPath(
      cap,
      _shade(
        const Rect.fromLTWH(8, 2, 16, 8),
        const [Color(0xFF4C6796), Color(0xFF1E3157), Color(0xFF0B1833)],
        from: Alignment.topLeft,
        to: Alignment.bottomRight,
      ),
    );
    c.drawRect(
      const Rect.fromLTWH(9.3, 7.4, 13.4, 1.7),
      _fill(const Color(0xFFFFC21A)),
    );
    c.drawPath(
      Path()
        ..moveTo(9, 9)
        ..quadraticBezierTo(16, 7.8, 23, 9)
        ..quadraticBezierTo(22.4, 11.2, 16, 11.2)
        ..quadraticBezierTo(9.6, 11.2, 9, 9)
        ..close(),
      _shade(const Rect.fromLTWH(9, 8, 14, 4), const [
        Color(0xFF33415E),
        Color(0xFF080E1C),
      ]),
    );
  }

  @override
  bool shouldRepaint(_ArtPainter old) => old.art != art;
}
