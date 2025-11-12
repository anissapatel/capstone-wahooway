import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Yellow circular "!" PNG for Mapbox annotations
Future<Uint8List> makeAlertIcon({double size = 96}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final center = Offset(size / 2, size / 2);
  final radius = size * 0.45;

  final yellow = Paint()..color = const Color(0xFFFFD54F);
  canvas.drawCircle(center, radius, yellow);

  final stroke = Paint()
    ..color = const Color(0xFF333333)
    ..style = PaintingStyle.stroke
    ..strokeWidth = size * 0.04;
  canvas.drawCircle(center, radius, stroke);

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

  final img = await recorder.endRecording().toImage(size.toInt(), size.toInt());
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}
