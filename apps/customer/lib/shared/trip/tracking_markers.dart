import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Which vehicle is delivering, so the map shows the right one.
enum TrackingVehicle { car, bike, truck }

const _green = Color(0xFF0E7A44);
const _greenDark = Color(0xFF0A5C33);
const _glass = Color(0xFFCFEFDD);
const _ink = Color(0xFF111418);
const _stopGreen = Color(0xFF1E9E5A);

/// Drawn at 3x and shown at logical size, so markers stay sharp.
const _scale = 3.0;

/// A marker image and the point within it that sits on the coordinate.
class TrackingMarker {
  const TrackingMarker(this.icon, this.anchor);
  final BitmapDescriptor icon;
  final Offset anchor;
}

Future<BitmapDescriptor> _render(Size size, void Function(Canvas) draw) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(_scale);
  draw(canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (size.width * _scale).ceil(),
    (size.height * _scale).ceil(),
  );
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return BitmapDescriptor.bytes(
    bytes!.buffer.asUint8List(),
    imagePixelRatio: _scale,
    width: size.width,
    height: size.height,
  );
}

void _shadow(Canvas canvas, RRect shape) => canvas.drawRRect(
  shape.shift(const Offset(0, 1.6)),
  Paint()
    ..color = Colors.black.withValues(alpha: .28)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.4),
);

/// The moving vehicle seen from above, nose pointing up. The marker is flat,
/// so its rotation turns it to the direction of travel.
Future<TrackingMarker> trackingVehicleMarker(TrackingVehicle kind) async {
  const size = Size(48, 48);
  final icon = await _render(size, (canvas) {
    const cx = 24.0;
    const centre = Offset(cx, 24);
    // White badge with a soft shadow and a hairline ring.
    canvas.drawCircle(
      centre.translate(0, 1.5),
      19,
      Paint()
        ..color = Colors.black.withValues(alpha: .26)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.6),
    );
    canvas.drawCircle(centre, 19, Paint()..color = Colors.white);
    canvas.drawCircle(
      centre,
      18.5,
      Paint()
        ..color = const Color(0xFFDCE8E1)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    // The vehicle inside, drawn on the same 48 grid and scaled to fit.
    canvas
      ..save()
      ..translate(cx, 24)
      ..scale(.64)
      ..translate(-cx, -24);
    switch (kind) {
      case TrackingVehicle.car:
        final body = RRect.fromRectAndRadius(
          Rect.fromCenter(center: const Offset(cx, 24), width: 19, height: 34),
          const Radius.circular(7),
        );
        _shadow(canvas, body);
        canvas.drawRRect(body, Paint()..color = _green);
        // Mirrors.
        for (final x in [cx - 11, cx + 9]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x, 15, 2, 4),
              const Radius.circular(1),
            ),
            Paint()..color = _greenDark,
          );
        }
        // Windscreen, roof, rear window.
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromCenter(
              center: const Offset(cx, 16),
              width: 14,
              height: 6.5,
            ),
            topLeft: const Radius.circular(4),
            topRight: const Radius.circular(4),
            bottomLeft: const Radius.circular(1.5),
            bottomRight: const Radius.circular(1.5),
          ),
          Paint()..color = _glass,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: const Offset(cx, 25),
              width: 13,
              height: 10,
            ),
            const Radius.circular(2.5),
          ),
          Paint()..color = _greenDark,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: const Offset(cx, 33), width: 13, height: 4),
            const Radius.circular(1.5),
          ),
          Paint()..color = _glass.withValues(alpha: .85),
        );
        // Headlights.
        for (final x in [cx - 6.5, cx + 6.5]) {
          canvas.drawCircle(
            Offset(x, 8.6),
            1.3,
            Paint()..color = const Color(0xFFFFF4C7),
          );
        }
      case TrackingVehicle.bike:
        // Wheels front and back, body, rider's shoulders and helmet.
        _shadow(
          canvas,
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: const Offset(cx, 24),
              width: 10,
              height: 34,
            ),
            const Radius.circular(5),
          ),
        );
        final tyre = Paint()..color = const Color(0xFF1C2421);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: const Offset(cx, 9.5),
              width: 4.5,
              height: 8,
            ),
            const Radius.circular(2.2),
          ),
          tyre,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: const Offset(cx, 38.5),
              width: 5,
              height: 9,
            ),
            const Radius.circular(2.4),
          ),
          tyre,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: const Offset(cx, 25), width: 9, height: 24),
            const Radius.circular(4.5),
          ),
          Paint()..color = _green,
        );
        // Handlebar.
        canvas.drawLine(
          const Offset(cx - 9, 14.5),
          const Offset(cx + 9, 14.5),
          Paint()
            ..color = const Color(0xFF1C2421)
            ..strokeWidth = 2.4
            ..strokeCap = StrokeCap.round,
        );
        // Shoulders and helmet.
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: const Offset(cx, 23), width: 15, height: 7),
            const Radius.circular(3.5),
          ),
          Paint()..color = _greenDark,
        );
        canvas.drawCircle(const Offset(cx, 21.5), 4.4, Paint()..color = _ink);
        canvas.drawCircle(
          const Offset(cx - 1.2, 20.2),
          1.3,
          Paint()..color = Colors.white.withValues(alpha: .55),
        );
      case TrackingVehicle.truck:
        final box = RRect.fromRectAndRadius(
          Rect.fromCenter(center: const Offset(cx, 28), width: 20, height: 28),
          const Radius.circular(2.5),
        );
        _shadow(
          canvas,
          RRect.fromRectAndRadius(
            Rect.fromLTRB(cx - 10, 4, cx + 10, 42),
            const Radius.circular(4),
          ),
        );
        // Cab at the front, cargo box behind.
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: const Offset(cx, 9.5),
              width: 18,
              height: 11,
            ),
            const Radius.circular(4),
          ),
          Paint()..color = _green,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: const Offset(cx, 8), width: 13, height: 4),
            const Radius.circular(1.5),
          ),
          Paint()..color = _glass,
        );
        canvas.drawRRect(box, Paint()..color = const Color(0xFFF4F7F5));
        canvas.drawRRect(
          box,
          Paint()
            ..color = _greenDark
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
        canvas.drawLine(
          const Offset(cx, 16),
          const Offset(cx, 40),
          Paint()
            ..color = _green.withValues(alpha: .35)
            ..strokeWidth = 1,
        );
    }
    canvas.restore();
  });
  return TrackingMarker(icon, const Offset(.5, .5));
}

/// A pickup or drop-off pin, with its label above it when [label] is set.
/// The pin's centre sits exactly on the address: pickup is a green disc (with
/// [icon] inside, e.g. a restaurant), drop-off a dark disc with a square.
Future<TrackingMarker> trackingStopMarker({
  required bool dropoff,
  String? label,
  IconData? icon,
}) async {
  final text = label == null
      ? null
      : (TextPainter(
          text: TextSpan(
            text: label,
            style: const TextStyle(
              color: _ink,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              fontFamily: 'Inter',
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: 160));
  const pin = 28.0, gap = 5.0, pillHeight = 24.0, tail = 4.0;
  final top = text == null ? 2.0 : pillHeight + tail + gap;
  final width = text == null
      ? pin + 8
      : (text.width + 22).clamp(pin + 8, 190.0);
  final size = Size(width.toDouble(), top + pin + 4);
  final cx = size.width / 2;
  final pinCentre = Offset(cx, top + pin / 2);
  final glyph = icon == null
      ? null
      : (TextPainter(
          text: TextSpan(
            text: String.fromCharCode(icon.codePoint),
            style: TextStyle(
              fontFamily: icon.fontFamily,
              package: icon.fontPackage,
              fontSize: 12,
              color: Colors.white,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout());
  final image = await _render(size, (canvas) {
    final white = Paint()..color = Colors.white;
    if (text != null) {
      // Label pill with a small pointer towards the pin.
      final pill = RRect.fromRectAndRadius(
        Rect.fromLTWH(2, 0, size.width - 4, pillHeight),
        const Radius.circular(pillHeight / 2),
      );
      _shadow(canvas, pill);
      canvas.drawRRect(pill, white);
      canvas.drawPath(
        Path()
          ..moveTo(cx - 5, pillHeight - .5)
          ..lineTo(cx, pillHeight + tail)
          ..lineTo(cx + 5, pillHeight - .5)
          ..close(),
        white,
      );
      text.paint(
        canvas,
        Offset(cx - text.width / 2, (pillHeight - text.height) / 2),
      );
    }
    canvas.drawCircle(
      pinCentre.translate(0, 1.4),
      12,
      Paint()
        ..color = Colors.black.withValues(alpha: .26)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2),
    );
    canvas.drawCircle(pinCentre, 12, white);
    if (dropoff) {
      canvas.drawCircle(pinCentre, 9, Paint()..color = _ink);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: pinCentre, width: 7, height: 7),
          const Radius.circular(1.2),
        ),
        white,
      );
    } else {
      canvas.drawCircle(pinCentre, 9.5, Paint()..color = _stopGreen);
      if (glyph != null) {
        glyph.paint(
          canvas,
          pinCentre - Offset(glyph.width / 2, glyph.height / 2),
        );
      } else {
        canvas.drawCircle(pinCentre, 3.2, white);
      }
    }
  });
  text?.dispose();
  glyph?.dispose();
  return TrackingMarker(image, Offset(.5, pinCentre.dy / size.height));
}
