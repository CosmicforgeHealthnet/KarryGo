import 'package:flutter/widgets.dart';

/// A line icon drawn from SVG path data on a 24 x 24 grid.
///
/// These are the exact paths the design boards use
/// (design/assets/karryam-driver-v7/source/kit.js), so an icon in the app is
/// the same drawing as the one in the design.
@immutable
class KarryamIconData {
  const KarryamIconData(this.path, {this.filled = false, this.strokeScale = 1});

  /// SVG path data in a 24 x 24 view box.
  final String path;

  /// Filled shapes (the phone handset) instead of a stroked outline.
  final bool filled;

  /// Some marks read better heavier (the three-dot menu).
  final double strokeScale;
}

/// The Karryam icon set.
abstract final class KarryamIcons {
  static const home = KarryamIconData('M3 10.5 12 3l9 7.5V21h-6v-6H9v6H3z');
  static const car = KarryamIconData(
    'M5 17h14v-5l-2-5H7l-2 5zM5 17v2M19 17v2M8 13.5h.01M16 13.5h.01M3 11h2M19 11h2',
  );
  static const wallet = KarryamIconData(
    'M3 7h15a3 3 0 0 1 3 3v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2zM3 7l12-4 1 4M16 13.5h2',
  );
  static const user = KarryamIconData(
    'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21c1.5-4 4.5-6 8-6s6.5 2 8 6',
  );
  static const chat = KarryamIconData(
    'M4 5h16v11H9l-5 4zM8.5 10.5h.01M12 10.5h.01M15.5 10.5h.01',
  );
  static const nav = KarryamIconData('M3 11 21 3l-8 18-2-8z');
  static const locate = KarryamIconData(
    'M12 19a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM12 14.2a2.2 2.2 0 1 0 0-4.4 2.2 2.2 0 0 0 0 4.4zM12 2v3M12 19v3M2 12h3M19 12h3',
  );
  static const bell = KarryamIconData(
    'M6 16v-5a6 6 0 0 1 12 0v5l2 2H4zM10 21h4',
  );
  static const pin = KarryamIconData(
    'M12 21s-7-6.5-7-12a7 7 0 0 1 14 0c0 5.5-7 12-7 12zM12 11.5a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z',
  );
  static const clock = KarryamIconData(
    'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2',
  );
  static const bars = KarryamIconData('M5 20v-5M10 20v-9M15 20v-6M20 20V5');
  static const trophy = KarryamIconData(
    'M8 4h8v5a4 4 0 0 1-8 0zM8 6H4.5v1A3.5 3.5 0 0 0 8 10.5M16 6h3.5v1A3.5 3.5 0 0 1 16 10.5M12 13v3.5M8.5 20.5h7l-.8-4h-5.4z',
  );
  static const power = KarryamIconData('M12 3v8M7 6.5a7 7 0 1 0 10 0');
  static const box = KarryamIconData(
    'M12 3 3 7.5v9L12 21l9-4.5v-9zM3 7.5 12 12l9-4.5M12 12v9M7.5 5.2l9 4.6',
  );
  static const shield = KarryamIconData(
    'M12 3 4 6v6c0 5 3.5 8 8 9 4.5-1 8-4 8-9V6z',
  );
  static const shieldcheck = KarryamIconData(
    'M12 3 4 6v6c0 5 3.5 8 8 9 4.5-1 8-4 8-9V6zM8.5 12l2.5 2.5 4.5-5',
  );
  static const shieldclock = KarryamIconData(
    'M12 3 4 6v6c0 5 3.5 8 8 9 4.5-1 8-4 8-9V6zM12 7.5v4.5l3 2',
  );
  static const shieldalert = KarryamIconData(
    'M12 3 4 6v6c0 5 3.5 8 8 9 4.5-1 8-4 8-9V6zM12 8v5M12 16h.01',
  );
  static const check = KarryamIconData('M5 12.5 10 17 19 7');
  static const chevr = KarryamIconData('M9 5l7 7-7 7');
  static const chevd = KarryamIconData('M6 9l6 6 6-6');
  static const chevl = KarryamIconData('M15 5l-7 7 7 7');
  static const back = KarryamIconData('M20 12H5M11 6l-6 6 6 6');
  static const camera = KarryamIconData(
    'M4 8h3l2-3h6l2 3h3v11H4zM12 16.5a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7z',
  );
  static const image = KarryamIconData(
    'M4 5h16v14H4zM4 16l5-5 4 4 2-2 5 5M15.5 9.5h.01',
  );
  static const calendar = KarryamIconData('M4 6h16v15H4zM4 10h16M8 3v5M16 3v5');
  static const idcard = KarryamIconData(
    'M3 5h18v14H3zM7 10a2 2 0 1 0 4 0 2 2 0 0 0-4 0M5.5 16c.6-1.6 1.8-2.5 3.5-2.5s2.9.9 3.5 2.5M14 9.5h4M14 13.5h4',
  );
  static const file = KarryamIconData(
    'M6 3h8l4 4v14H6zM14 3v4h4M9 12h6M9 16h6',
  );
  static const clip = KarryamIconData(
    'M20 11l-8.5 8.5a5 5 0 0 1-7-7L13 4a3.5 3.5 0 0 1 5 5l-8.5 8.5a2 2 0 0 1-3-3L14 7',
  );
  static const gift = KarryamIconData(
    'M4 11h16v10H4zM3 7h18v4H3zM12 7v14M12 7C11 4 7 3 7 5.5S10 7 12 7zM12 7c1-3 5-4 5-1.5S14 7 12 7z',
  );
  static const fuel = KarryamIconData(
    'M5 21V5a2 2 0 0 1 2-2h6a2 2 0 0 1 2 2v16M3 21h14M5 10h10M15 8l3 3v7a1.5 1.5 0 0 0 3 0v-8l-3-3',
  );
  static const help = KarryamIconData(
    'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.7.3-1 .9-1 1.7M12 17h.01',
  );
  static const sun = KarryamIconData(
    'M12 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4',
  );
  static const moon = KarryamIconData(
    'M20 14.5A8 8 0 0 1 9.5 4 8 8 0 1 0 20 14.5z',
  );
  static const monitor = KarryamIconData('M3 4h18v12H3zM8 21h8M12 16v5');
  static const logout = KarryamIconData('M9 4H5v16h4M14 8l4 4-4 4M18 12H9');
  static const swap = KarryamIconData('M7 4 3 8l4 4M3 8h14M17 12l4 4-4 4M21 16H7');
  static const plus = KarryamIconData('M12 5v14M5 12h14');
  static const x = KarryamIconData('M6 6l12 12M18 6 6 18');
  // Not on the boards; drawn in the same line style for search fields.
  static const search = KarryamIconData(
    'M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM20 20l-4-4',
  );
  static const scan = KarryamIconData(
    'M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M4 12h16',
  );
  static const lock = KarryamIconData(
    'M6 11h12v10H6zM8.5 11V8a3.5 3.5 0 0 1 7 0v3M12 15v2',
  );
  static const bank = KarryamIconData(
    'M3 9 12 4l9 5M5 9v9M9.7 9v9M14.3 9v9M19 9v9M3 21h18',
  );
  static const backspace = KarryamIconData(
    'M8 5h12v14H8l-6-7zM11 9l6 6M17 9l-6 6',
  );
  static const mic = KarryamIconData(
    'M12 15a3 3 0 0 0 3-3V6a3 3 0 0 0-6 0v6a3 3 0 0 0 3 3zM6 11a6 6 0 0 0 12 0M12 17v4',
  );
  static const speaker = KarryamIconData(
    'M4 9h4l5-4v14l-5-4H4zM16.5 9a4 4 0 0 1 0 6M19 6.5a8 8 0 0 1 0 11',
  );
  static const headset = KarryamIconData(
    'M4 15v-3a8 8 0 0 1 16 0v3M4 14h3v6H5a1 1 0 0 1-1-1zM20 14h-3v6h2a1 1 0 0 0 1-1z',
  );
  static const alert = KarryamIconData('M12 4 2.5 20h19zM12 10v4M12 17h.01');
  static const alertc = KarryamIconData(
    'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7.5v5.5M12 16.5h.01',
  );
  static const send = KarryamIconData('M4 12 20 4l-4 16-4-6zM12 14l8-10');
  static const link = KarryamIconData(
    'M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1',
  );
  static const share = KarryamIconData('M14 5l6 6-6 6M20 11h-8a7 7 0 0 0-7 7');
  static const coins = KarryamIconData(
    'M12 9c4 0 7-1.3 7-3s-3-3-7-3-7 1.3-7 3 3 3 7 3zM5 6v4c0 1.7 3 3 7 3s7-1.3 7-3V6M5 10v4c0 1.7 3 3 7 3s7-1.3 7-3v-4M5 14v4c0 1.7 3 3 7 3s7-1.3 7-3v-4',
  );
  static const refresh = KarryamIconData('M4 12a8 8 0 1 0 2.5-5.8M4 4v4h4');
  static const info = KarryamIconData(
    'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 11v6M12 7.5h.01',
  );
  static const users = KarryamIconData(
    'M9 11a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7zM2.5 20c1-3.5 3.5-5 6.5-5s5.5 1.5 6.5 5M16 4.5a3.5 3.5 0 0 1 0 6.5M18 15c2 .6 3.2 2.2 3.8 5',
  );
  static const radio = KarryamIconData(
    'M12 13a1 1 0 1 0 0-2 1 1 0 0 0 0 2zM8.5 8.5a5 5 0 0 0 0 7M15.5 8.5a5 5 0 0 1 0 7M5.6 5.6a9 9 0 0 0 0 12.8M18.4 5.6a9 9 0 0 1 0 12.8',
  );
  static const timer = KarryamIconData(
    'M12 21a8 8 0 1 0 0-16 8 8 0 0 0 0 16zM12 9v4l2 2M10 2h4',
  );
  static const mail = KarryamIconData('M3 5h18v14H3zM3 6l9 7 9-7');
  static const copy = KarryamIconData('M9 9h11v11H9zM5 15H4V4h11v1');
  static const route = KarryamIconData(
    'M6 19a2 2 0 1 0 0-4 2 2 0 0 0 0 4zM18 9a2 2 0 1 0 0-4 2 2 0 0 0 0 4zM8 17h6a3 3 0 0 0 0-6h-4a3 3 0 0 1 0-6h6',
  );
  static const dots = KarryamIconData(
    'M5 12h.01M12 12h.01M19 12h.01',
    strokeScale: 1.7,
  );
  static const sos = KarryamIconData(
    'M12 3 4 6v6c0 5 3.5 8 8 9 4.5-1 8-4 8-9V6z',
  );
  static const turn = KarryamIconData('M7 21V12a3 3 0 0 1 3-3h9M15 4l5 5-5 5');
  static const gauge = KarryamIconData('M12 14l4-4M3.5 17a9 9 0 1 1 17 0');
  static const useroff = KarryamIconData(
    'M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM2 21v-1a6 6 0 0 1 10-4.5M16 15l5 5M21 15l-5 5',
  );
  static const xc = KarryamIconData(
    'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM15 9l-6 6M9 9l6 6',
  );
  static const bolt = KarryamIconData('M13 2 4 14h7l-1 8 9-12h-7z');
  static const useradd = KarryamIconData(
    'M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM2 21v-1a6 6 0 0 1 11-3.3M19 14v6M16 17h6',
  );
  static const flag = KarryamIconData('M5 21V4M5 4h11l-2 4 2 4H5');

  /// The phone handset, filled.
  static const phone = KarryamIconData(
    'M6.6 10.8a15 15 0 0 0 6.6 6.6l2.2-2.2a1 1 0 0 1 1-.25 11.4 11.4 0 0 0 3.6.6 1 1 0 0 1 1 1V20a1 1 0 0 1-1 1A17 17 0 0 1 3 4a1 1 0 0 1 1-1h3.5a1 1 0 0 1 1 1c0 1.25.2 2.45.6 3.6a1 1 0 0 1-.25 1z',
    filled: true,
  );
}

/// Draws a [KarryamIconData] at [size] in [color].
class KarryamIcon extends StatelessWidget {
  const KarryamIcon(
    this.icon, {
    super.key,
    this.size = 24,
    this.color,
    this.strokeWidth = 2,
    this.rotate = 0,
    this.semanticLabel,
  });

  final KarryamIconData icon;
  final double size;

  /// Defaults to the ambient [IconTheme] colour, like [Icon].
  final Color? color;

  /// Stroke width in grid units (the boards use 1.8 to 3).
  final double strokeWidth;

  /// Clockwise turns in radians (the hang-up handset is the phone at 135deg).
  final double rotate;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final c = color ?? iconTheme.color ?? const Color(0xFFFFFFFF);
    Widget paint = CustomPaint(
      size: Size.square(size),
      painter: _IconPainter(icon, c, strokeWidth * icon.strokeScale),
    );
    if (rotate != 0) paint = Transform.rotate(angle: rotate, child: paint);
    return Semantics(
      label: semanticLabel,
      excludeSemantics: semanticLabel == null,
      child: SizedBox.square(dimension: size, child: paint),
    );
  }
}

class _IconPainter extends CustomPainter {
  _IconPainter(this.icon, this.color, this.strokeWidth);

  final KarryamIconData icon;
  final Color color;
  final double strokeWidth;

  static final Map<String, Path> _cache = {};

  @override
  void paint(Canvas canvas, Size size) {
    final path = _cache.putIfAbsent(icon.path, () => parseSvgPath(icon.path));
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    if (icon.filled) {
      paint.style = PaintingStyle.fill;
    } else {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
    }
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_IconPainter old) =>
      old.icon != icon || old.color != color || old.strokeWidth != strokeWidth;
}

/// Parses SVG path data (M L H V C S Q T A Z, absolute and relative, with
/// implicit repeats) into a [Path].
Path parseSvgPath(String d) {
  final path = Path();
  final tokens = RegExp(
    r'[MmLlHhVvCcSsQqTtAaZz]|-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?',
  ).allMatches(d).map((m) => m.group(0)!).toList();
  var i = 0;
  var cmd = '';
  var x = 0.0, y = 0.0, sx = 0.0, sy = 0.0;
  // Last control point, for the smooth curve commands.
  var cx = 0.0, cy = 0.0;
  var lastCmd = '';

  bool isCmd(String t) => RegExp(r'^[A-Za-z]$').hasMatch(t);
  double n() => double.parse(tokens[i++]);
  bool flag() {
    // Arc flags may be packed ("011") with no separators.
    final t = tokens[i];
    if (t.length > 1 && (t[0] == '0' || t[0] == '1') && !t.contains('.')) {
      tokens[i] = t.substring(1);
      return t[0] == '1';
    }
    i++;
    return t == '1';
  }

  while (i < tokens.length) {
    if (isCmd(tokens[i])) {
      cmd = tokens[i++];
    } else if (cmd == 'M') {
      cmd = 'L';
    } else if (cmd == 'm') {
      cmd = 'l';
    }
    final rel = cmd == cmd.toLowerCase();
    final ox = rel ? x : 0.0, oy = rel ? y : 0.0;
    switch (cmd.toUpperCase()) {
      case 'M':
        x = ox + n();
        y = oy + n();
        sx = x;
        sy = y;
        path.moveTo(x, y);
      case 'L':
        x = ox + n();
        y = oy + n();
        path.lineTo(x, y);
      case 'H':
        x = (rel ? x : 0) + n();
        path.lineTo(x, y);
      case 'V':
        y = (rel ? y : 0) + n();
        path.lineTo(x, y);
      case 'C':
        final x1 = ox + n(), y1 = oy + n();
        cx = ox + n();
        cy = oy + n();
        x = ox + n();
        y = oy + n();
        path.cubicTo(x1, y1, cx, cy, x, y);
      case 'S':
        final smooth = 'CcSs'.contains(lastCmd);
        final x1 = smooth ? 2 * x - cx : x, y1 = smooth ? 2 * y - cy : y;
        cx = ox + n();
        cy = oy + n();
        x = ox + n();
        y = oy + n();
        path.cubicTo(x1, y1, cx, cy, x, y);
      case 'Q':
        cx = ox + n();
        cy = oy + n();
        x = ox + n();
        y = oy + n();
        path.quadraticBezierTo(cx, cy, x, y);
      case 'T':
        final smooth = 'QqTt'.contains(lastCmd);
        cx = smooth ? 2 * x - cx : x;
        cy = smooth ? 2 * y - cy : y;
        x = ox + n();
        y = oy + n();
        path.quadraticBezierTo(cx, cy, x, y);
      case 'A':
        final rx = n(), ry = n(), rot = n();
        final large = flag(), sweep = flag();
        x = ox + n();
        y = oy + n();
        path.arcToPoint(
          Offset(x, y),
          radius: Radius.elliptical(rx, ry),
          rotation: rot,
          largeArc: large,
          clockwise: sweep,
        );
      case 'Z':
        path.close();
        x = sx;
        y = sy;
    }
    lastCmd = cmd;
  }
  return path;
}
