import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// A top-down taxi cab, nose pointing north, drawn once and reused as the
/// driver's own map marker. Rotate the marker with the device heading.
class TaxiMarkerIcon {
  TaxiMarkerIcon._();

  static const logicalSize = Size(34, 60);
  static final _cache = <double, Future<BitmapDescriptor>>{};

  /// The marker bitmap for [devicePixelRatio], drawn once per ratio.
  static Future<BitmapDescriptor> load(double devicePixelRatio) =>
      _cache[devicePixelRatio] ??= _draw(devicePixelRatio);

  static Future<BitmapDescriptor> _draw(double dpr) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(dpr);
    paintTaxi(canvas, logicalSize);
    final image = await recorder.endRecording().toImage(
      (logicalSize.width * dpr).ceil(),
      (logicalSize.height * dpr).ceil(),
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return BitmapDescriptor.bytes(
      bytes!.buffer.asUint8List(),
      imagePixelRatio: dpr,
    );
  }

  /// Paints the cab into [size]. Public so a widget can draw the same art.
  static void paintTaxi(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    const yellow = Color(0xFFFFC21A);
    const yellowDark = Color(0xFFD99A00);
    const glass = Color(0xFF1C2733);
    const outline = Color(0xFF2B2100);

    // Soft ground shadow.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * .1, h * .08, w * .8, h * .9),
        Radius.circular(w * .4),
      ),
      Paint()
        ..color = Colors.black.withValues(alpha: .35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );

    final body = RRect.fromRectAndCorners(
      Rect.fromLTWH(w * .14, h * .05, w * .72, h * .88),
      topLeft: Radius.circular(w * .3),
      topRight: Radius.circular(w * .3),
      bottomLeft: Radius.circular(w * .22),
      bottomRight: Radius.circular(w * .22),
    );
    // Body with a side-lit gradient so it reads as a solid object.
    canvas.drawRRect(
      body,
      Paint()
        ..shader = const LinearGradient(
          colors: [yellowDark, yellow, yellow, yellowDark],
          stops: [0, .3, .7, 1],
        ).createShader(body.outerRect),
    );
    canvas.drawRRect(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = outline,
    );

    // Windscreen (front) and rear window.
    final front = Path()
      ..moveTo(w * .24, h * .3)
      ..lineTo(w * .76, h * .3)
      ..lineTo(w * .7, h * .2)
      ..quadraticBezierTo(w * .5, h * .16, w * .3, h * .2)
      ..close();
    canvas.drawPath(front, Paint()..color = glass);
    final rear = Path()
      ..moveTo(w * .26, h * .72)
      ..lineTo(w * .74, h * .72)
      ..lineTo(w * .7, h * .8)
      ..quadraticBezierTo(w * .5, h * .83, w * .3, h * .8)
      ..close();
    canvas.drawPath(rear, Paint()..color = glass);

    // Roof panel with the chequered taxi strip and a roof sign.
    final roof = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * .27, h * .33, w * .46, h * .36),
      Radius.circular(w * .1),
    );
    canvas.drawRRect(roof, Paint()..color = yellow);
    final check = w * .46 / 6;
    for (var i = 0; i < 6; i++) {
      canvas.drawRect(
        Rect.fromLTWH(w * .27 + i * check, h * .58, check, check * .9),
        Paint()..color = i.isEven ? outline : Colors.white,
      );
    }
    final sign = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * .36, h * .4, w * .28, h * .1),
      const Radius.circular(2),
    );
    canvas.drawRRect(sign, Paint()..color = Colors.white);
    canvas.drawRRect(
      sign,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8
        ..color = outline,
    );

    // Headlights and tail lights.
    final head = Paint()..color = const Color(0xFFFFF7D6);
    final tail = Paint()..color = const Color(0xFFE5383B);
    for (final x in [w * .26, w * .64]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, h * .065, w * .1, h * .035),
          const Radius.circular(2),
        ),
        head,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, h * .885, w * .1, h * .03),
          const Radius.circular(2),
        ),
        tail,
      );
    }

    // Side mirrors.
    final mirror = Paint()..color = yellowDark;
    canvas.drawOval(Rect.fromLTWH(w * .04, h * .27, w * .12, h * .05), mirror);
    canvas.drawOval(Rect.fromLTWH(w * .84, h * .27, w * .12, h * .05), mirror);
  }
}

/// The "You're here" tag that floats upright above the driver's cab.
class YouAreHereLabel {
  YouAreHereLabel._();

  static final _cache =
      <String, Future<({BitmapDescriptor icon, Size size})>>{};

  /// Bitmap plus its logical size (the map needs the size to sit it above
  /// the cab).
  static Future<({BitmapDescriptor icon, Size size})> load({
    required double devicePixelRatio,
    required Color background,
    required Color foreground,
  }) {
    final key =
        '$devicePixelRatio|${background.toARGB32()}|${foreground.toARGB32()}';
    return _cache[key] ??= _draw(devicePixelRatio, background, foreground);
  }

  static Future<({BitmapDescriptor icon, Size size})> _draw(
    double dpr,
    Color background,
    Color foreground,
  ) async {
    final text = TextPainter(
      text: TextSpan(
        text: 'You’re here',
        style: TextStyle(
          color: foreground,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          fontFamily: 'PlusJakartaSans',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    const padH = 10.0, padV = 5.0, pointer = 6.0, shadow = 4.0;
    final pill = Size(text.width + padH * 2, text.height + padV * 2);
    final size = Size(pill.width + shadow * 2, pill.height + pointer + shadow);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(dpr);
    final rect = Rect.fromLTWH(shadow, shadow / 2, pill.width, pill.height);
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(pill.height / 2)),
      )
      ..moveTo(rect.center.dx - pointer, rect.bottom - 1)
      ..lineTo(rect.center.dx, rect.bottom + pointer)
      ..lineTo(rect.center.dx + pointer, rect.bottom - 1)
      ..close();
    canvas.drawPath(
      path.shift(const Offset(0, 1.5)),
      Paint()
        ..color = Colors.black.withValues(alpha: .3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );
    canvas.drawPath(path, Paint()..color = background);
    text.paint(canvas, Offset(rect.left + padH, rect.top + padV));

    final image = await recorder.endRecording().toImage(
      (size.width * dpr).ceil(),
      (size.height * dpr).ceil(),
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return (
      icon: BitmapDescriptor.bytes(
        bytes!.buffer.asUint8List(),
        imagePixelRatio: dpr,
      ),
      size: size,
    );
  }
}
