import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

const trackingMapStyle =
    '[{"featureType":"poi","stylers":[{"visibility":"off"}]},{"featureType":"transit","stylers":[{"visibility":"off"}]},{"featureType":"road","elementType":"labels.icon","stylers":[{"visibility":"off"}]}]';

Future<BitmapDescriptor> trackingMarker({
  String? label,
  required Color color,
}) async {
  const scale = 3.0;
  final size = label == null ? const Size(36, 36) : const Size(100, 50);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(scale);
  final rect = RRect.fromRectAndRadius(
    Rect.fromLTWH(2, 2, size.width - 4, size.height - 6),
    const Radius.circular(15),
  );
  canvas.drawShadow(
    Path()..addRRect(rect),
    Colors.black.withValues(alpha: .25),
    3,
    true,
  );
  canvas.drawRRect(rect, Paint()..color = Colors.white);
  canvas.drawRRect(
    rect,
    Paint()
      ..color = color.withValues(alpha: .2)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1,
  );
  if (label == null) {
    final icon = Icons.navigation_rounded;
    final text = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: 23,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, Offset((size.width - text.width) / 2, 4));
  } else {
    canvas.drawCircle(const Offset(15, 16), 4, Paint()..color = color);
    final text = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          fontFamily: 'Roboto',
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, Offset(26, (30 - text.height) / 2 + 2));
  }
  if (label != null) {
    final stemX = label == 'Pickup' ? 90.0 : 10.0;
    canvas.drawLine(
      Offset(stemX, 30),
      Offset(stemX, 46),
      Paint()
        ..color = color
        ..strokeWidth = 2,
    );
    canvas.drawCircle(Offset(stemX, 46), 3, Paint()..color = color);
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
