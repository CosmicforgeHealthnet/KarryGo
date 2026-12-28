import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A drawn Lekki/VI street plan, used where a live map would be wrong:
/// the splash runs before sign-in, so it must not ask for location or load
/// the Maps SDK.
///
/// The plan lives in a 520-wide space; [top] and [height] pick the window
/// shown, which is scaled to the widget's width.
class KarryamStreetMap extends StatelessWidget {
  const KarryamStreetMap({
    super.key,
    this.top = 0,
    this.height = 1000,
    this.fadeTop = .65,
    this.fadeBottom = .9,
    this.labels = true,
  });

  /// Plan units.
  final double top;
  final double height;
  final double fadeTop;
  final double fadeBottom;
  final bool labels;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.infinite,
    painter: _StreetPainter(top, height, fadeTop, fadeBottom, labels),
  );
}

class _Road {
  const _Road(this.path, this.name, this.x, this.y, this.angle);
  final List<List<double>> path;
  final String name;
  final double x;
  final double y;
  final double angle;
}

// Each segment is [x, y] for a line or [c1x, c1y, c2x, c2y, x, y] for a curve;
// the first entry is the start point.
const _roads = [
  _Road(
    [
      [-200, 120],
      [700, 288],
    ],
    'Ozumba Mbadiwe Ave',
    205,
    196,
    11,
  ),
  _Road(
    [
      [-200, 598],
      [-40, 560],
      [150, 520, 350, 468, 560, 410],
      [700, 372],
    ],
    'Lekki - Epe Expy',
    330,
    486,
    -15,
  ),
  _Road(
    [
      [118, -40],
      [128, 200, 82, 420, 66, 1040],
    ],
    'Admiralty Way',
    96,
    360,
    -82,
  ),
  _Road(
    [
      [300, 360],
      [312, 560, 318, 760, 336, 1040],
    ],
    'Freedom Way',
    318,
    600,
    84,
  ),
  _Road(
    [
      [190, 740],
      [700, 564],
    ],
    'Bisola Durosinmi Etti Dr',
    362,
    690,
    -19,
  ),
  _Road(
    [
      [300, 846],
      [700, 714],
    ],
    'Akin Adesola St',
    420,
    812,
    -18,
  ),
];

Path? _minorCache;

/// The irregular block grid between the main roads, seeded so every screen
/// shows the same city.
Path _minor() {
  final cached = _minorCache;
  if (cached != null) return cached;
  var s = 7;
  double r() {
    s = (s * 16807) % 2147483647;
    return s / 2147483647;
  }

  final rows = <(double, double, double)>[];
  for (double y = -60; y < 1080; y += 24 + r() * 26) {
    rows.add((y, -0.16 - r() * 0.08, r() * 8));
  }
  double yAt((double, double, double) row, double x) =>
      row.$1 + row.$2 * x + math.sin(x / 90 + row.$3) * 4;
  final path = Path();
  for (final row in rows) {
    double x = -180;
    while (x < 700) {
      final len = 90 + r() * 260;
      final x2 = math.min(x + len, 710.0);
      if (r() < .82) {
        path.moveTo(x.roundToDouble(), yAt(row, x));
        for (var xx = x + 30; xx <= x2; xx += 30) {
          path.lineTo(xx.roundToDouble(), yAt(row, xx));
        }
      }
      x = x2 + 10 + r() * 40;
    }
  }
  for (var i = 0; i < rows.length - 1; i++) {
    double x = -170 + r() * 50;
    while (x < 700) {
      final tilt = (r() - .5) * 18;
      path
        ..moveTo(x.roundToDouble(), yAt(rows[i], x))
        ..lineTo((x + tilt).roundToDouble(), yAt(rows[i + 1], x + tilt));
      x += 24 + r() * 52;
    }
  }
  return _minorCache = path;
}

Path _roadPath(_Road road) {
  final path = Path()..moveTo(road.path.first[0], road.path.first[1]);
  for (final p in road.path.skip(1)) {
    if (p.length == 2) {
      path.lineTo(p[0], p[1]);
    } else {
      path.cubicTo(p[0], p[1], p[2], p[3], p[4], p[5]);
    }
  }
  return path;
}

class _StreetPainter extends CustomPainter {
  _StreetPainter(
    this.top,
    this.height,
    this.fadeTop,
    this.fadeBottom,
    this.labels,
  );

  final double top;
  final double height;
  final double fadeTop;
  final double fadeBottom;
  final bool labels;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 520;
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..scale(scale)
      ..translate(0, -top);
    canvas.drawRect(
      const Rect.fromLTWH(-300, -300, 1200, 1700),
      Paint()..color = const Color(0xFF1F1F1F),
    );
    canvas.drawPath(
      Path()
        ..moveTo(520, -40)
        ..cubicTo(470, 60, 430, 90, 400, 150)
        ..lineTo(520, 180)
        ..close()
        ..moveTo(-40, 880)
        ..cubicTo(60, 900, 120, 960, 140, 1060)
        ..lineTo(-40, 1060)
        ..close(),
      Paint()..color = const Color(0xFF1B302C),
    );
    canvas.drawPath(
      Path()
        ..addPolygon(const [
          Offset(396, 300),
          Offset(450, 310),
          Offset(442, 362),
          Offset(388, 353),
        ], true)
        ..addPolygon(const [
          Offset(150, 640),
          Offset(220, 630),
          Offset(226, 676),
          Offset(156, 685),
        ], true),
      Paint()..color = const Color(0xE6232D25),
    );
    canvas.drawPath(
      _minor(),
      Paint()
        ..color = const Color(0xFF292929)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
    final roadPaint = Paint()
      ..color = const Color(0xFF2F2F2F)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 13
      ..strokeCap = StrokeCap.round;
    for (final road in _roads) {
      canvas.drawPath(_roadPath(road), roadPaint);
    }
    if (labels) {
      for (final road in _roads) {
        _label(canvas, road);
      }
    }
    final fade = Rect.fromLTWH(-10, top - 10, 540, height + 20);
    canvas.drawRect(
      fade,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xFF1A1A1A).withValues(alpha: fadeTop),
            const Color(0x001A1A1A),
            const Color(0x001A1A1A),
            const Color(0xFF1A1A1A).withValues(alpha: fadeBottom),
          ],
          stops: const [0, .16, .78, 1],
        ).createShader(fade),
    );
    canvas.restore();
  }

  void _label(Canvas canvas, _Road road) {
    TextPainter layout(Paint? stroke) => TextPainter(
      text: TextSpan(
        text: road.name,
        style: TextStyle(
          fontFamily: 'PlusJakartaSans',
          fontWeight: FontWeight.w600,
          fontSize: 16,
          height: 1,
          color: stroke == null ? const Color(0xD98A8A8A) : null,
          foreground: stroke,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final outline = layout(
      Paint()
        ..color = const Color(0xFF1F1F1F)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeJoin = StrokeJoin.round,
    );
    final fill = layout(null);
    canvas
      ..save()
      ..translate(road.x, road.y)
      ..rotate(road.angle * math.pi / 180);
    // SVG text sits on its baseline; centre it horizontally on the anchor.
    final offset = Offset(
      -fill.width / 2,
      -fill.computeDistanceToActualBaseline(TextBaseline.alphabetic),
    );
    outline.paint(canvas, offset);
    fill.paint(canvas, offset);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StreetPainter old) =>
      old.top != top ||
      old.height != height ||
      old.fadeTop != fadeTop ||
      old.fadeBottom != fadeBottom ||
      old.labels != labels;
}
