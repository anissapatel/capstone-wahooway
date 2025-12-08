import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Generates a yellow circular alert icon with an exclamation mark for use on the map.
/// The icon is rendered as a PNG and can be scaled by the provided [size] parameter.
/// Returns the icon as PNG bytes ready for use with Mapbox annotations.
Future<Uint8List> makeAlertIcon({double size = 96}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final center = Offset(size / 2, size / 2);
  final radius = size * 0.45;

  // Draw the yellow circle background
  final yellow = Paint()..color = const Color(0xFFFFD54F);
  canvas.drawCircle(center, radius, yellow);

  // Draw the dark border stroke
  final stroke = Paint()
    ..color = const Color(0xFF333333)
    ..style = PaintingStyle.stroke
    ..strokeWidth = size * 0.04;
  canvas.drawCircle(center, radius, stroke);

  // Draw the exclamation mark text in the center
  final tp = TextPainter(
    text: TextSpan(
      text: '!',
      style: TextStyle(
        color: const Color(0xFF333333),
        fontSize: size * 0.7,
        fontWeight: FontWeight.w900,
        height: 1.0,
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.center,
  )..layout();

  tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2 + size * 0.02));

  // Convert the rendered picture to an image and then to PNG bytes
  final img = await recorder.endRecording().toImage(size.toInt(), size.toInt());
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}
