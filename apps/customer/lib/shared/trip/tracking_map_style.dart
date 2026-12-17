import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// A clean light map for live tracking: soft land, white roads, quiet
/// labels, and no shops or transit icons competing with the route.
const trackingMapStyle =
    '[{"featureType":"poi","stylers":[{"visibility":"off"}]},'
    '{"featureType":"transit","stylers":[{"visibility":"off"}]},'
    '{"featureType":"road","elementType":"labels.icon","stylers":[{"visibility":"off"}]},'
    '{"featureType":"landscape","elementType":"geometry","stylers":[{"color":"#f3f5f2"}]},'
    '{"featureType":"road","elementType":"geometry","stylers":[{"color":"#ffffff"}]},'
    '{"featureType":"road.arterial","elementType":"geometry","stylers":[{"color":"#ffffff"}]},'
    '{"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#ffffff"}]},'
    '{"featureType":"road.highway","elementType":"geometry.stroke","stylers":[{"color":"#e2e7e3"}]},'
    '{"featureType":"water","elementType":"geometry","stylers":[{"color":"#cfe5ec"}]},'
    '{"elementType":"labels.text.fill","stylers":[{"color":"#7b8a84"}]},'
    '{"elementType":"labels.text.stroke","stylers":[{"color":"#ffffff"}]},'
    '{"featureType":"administrative","elementType":"geometry","stylers":[{"visibility":"off"}]}]';

Future<BitmapDescriptor> trackingMarker({
  String? label,
  required Color color,
}) async {
  const scale = 3.0;
  if (label == null) return _vehicleMarker(color, scale);
  return _stopPin(dropoff: label != 'Pickup', scale: scale);
}

/// A compact stop pin centred on the exact point: pickup is a ringed dot,
/// drop-off a dark disc with a square, as ride apps mark them.
Future<BitmapDescriptor> _stopPin({
  required bool dropoff,
  required double scale,
}) async {
  const size = Size(30, 30);
  const c = Offset(15, 15);
  const brand = Color(0xFF007F78);
  const ink = Color(0xFF102D39);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(scale);
  canvas.drawCircle(
    c.translate(0, 1),
    11,
    Paint()
      ..color = Colors.black.withValues(alpha: .22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
  );
  if (dropoff) {
    canvas.drawCircle(c, 11, Paint()..color = Colors.white);
    canvas.drawCircle(c, 9, Paint()..color = ink);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: c, width: 7, height: 7),
        const Radius.circular(1.5),
      ),
      Paint()..color = Colors.white,
    );
  } else {
    canvas.drawCircle(c, 11, Paint()..color = Colors.white);
    canvas.drawCircle(
      c,
      7.5,
      Paint()
        ..color = brand
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5,
    );
    canvas.drawCircle(c, 2.6, Paint()..color = brand);
  }
  final picture = recorder.endRecording();
  final bitmap = await picture.toImage(
    (size.width * scale).round(),
    (size.height * scale).round(),
  );
  final bytes = await bitmap.toByteData(format: ui.ImageByteFormat.png);
  bitmap.dispose();
  picture.dispose();
  return BitmapDescriptor.bytes(
    bytes!.buffer.asUint8List(),
    imagePixelRatio: scale,
    width: size.width,
    height: size.height,
  );
}

/// The moving rider: a white disc on a soft halo with a heading arrow in the
/// brand colour. It points up; the flat marker's rotation turns it with the
/// rider's bearing.
Future<BitmapDescriptor> _vehicleMarker(Color color, double scale) async {
  const size = Size(56, 56);
  final c = Offset(size.width / 2, size.height / 2);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(scale);
  canvas.drawCircle(c, 27, Paint()..color = color.withValues(alpha: .16));
  canvas.drawCircle(
    c.translate(0, 1.5),
    17,
    Paint()
      ..color = Colors.black.withValues(alpha: .22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
  );
  canvas.drawCircle(c, 17, Paint()..color = Colors.white);
  canvas.drawCircle(c, 13.5, Paint()..color = color);
  canvas.drawPath(
    Path()
      ..moveTo(c.dx, c.dy - 7.5)
      ..lineTo(c.dx + 6, c.dy + 6)
      ..lineTo(c.dx, c.dy + 3)
      ..lineTo(c.dx - 6, c.dy + 6)
      ..close(),
    Paint()..color = Colors.white,
  );
  final picture = recorder.endRecording();
  final bitmap = await picture.toImage(
    (size.width * scale).round(),
    (size.height * scale).round(),
  );
  final bytes = await bitmap.toByteData(format: ui.ImageByteFormat.png);
  bitmap.dispose();
  picture.dispose();
  return BitmapDescriptor.bytes(
    bytes!.buffer.asUint8List(),
    imagePixelRatio: scale,
    width: size.width,
    height: size.height,
  );
}
