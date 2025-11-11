import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart'
    show TextPainter, TextSpan, TextStyle, FontWeight, TextDirection, TextAlign;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

Map<String, double> computeBBoxFromCoordsList(List<List<double>> coordsList) {
  double minLon = double.infinity,
      minLat = double.infinity,
      maxLon = -double.infinity,
      maxLat = -double.infinity;

  for (final pair in coordsList) {
    final lon = pair[0];
    final lat = pair[1];
    if (lon < minLon) minLon = lon;
    if (lon > maxLon) maxLon = lon;
    if (lat < minLat) minLat = lat;
    if (lat > maxLat) maxLat = lat;
  }
  return {'minLon': minLon, 'minLat': minLat, 'maxLon': maxLon, 'maxLat': maxLat};
}

double haversineDistance(List<double> a, List<double> b) {
  const r = 6371000.0;
  final lat1 = a[1] * (math.pi / 180.0);
  final lon1 = a[0] * (math.pi / 180.0);
  final lat2 = b[1] * (math.pi / 180.0);
  final lon2 = b[0] * (math.pi / 180.0);
  final dLat = lat2 - lat1;
  final dLon = lon2 - lon1;
  final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1) * math.cos(lat2) * math.sin(dLon / 2) * math.sin(dLon / 2);
  final c = 2 * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  return r * c;
}

/// Yellow circular pin with “!” as PNG bytes.
/// (Mapbox 2.12.0: pass these bytes to `PointAnnotationOptions.image`.)
Future<Uint8List> makeAlertIcon({double size = 96}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final center = ui.Offset(size / 2, size / 2);
  final radius = size * 0.45;

  final yellow = ui.Paint()..color = const ui.Color(0xFFFFD54F);
  canvas.drawCircle(center, radius, yellow);

  final stroke = ui.Paint()
    ..color = const ui.Color(0xFF333333)
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = size * 0.04;
  canvas.drawCircle(center, radius, stroke);

  final tp = TextPainter(
    text: TextSpan(
      text: '!',
      style: TextStyle(
        color: const ui.Color(0xFF333333),
        fontSize: size * 0.7,
        fontWeight: FontWeight.w900,
        height: 1.0,
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.center,
  )..layout();

  final offset = ui.Offset(
    center.dx - tp.width / 2,
    center.dy - tp.height / 2 + size * 0.02,
  );
  tp.paint(canvas, offset);

  final picture = recorder.endRecording();
  final img = await picture.toImage(size.toInt(), size.toInt());
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  return bytes!.buffer.asUint8List();
}

Future<void> fitCameraToLine(
  mapbox.MapboxMap map,
  List<List<double>> coords,
) async {
  final points = coords
      .map((e) => mapbox.Point(coordinates: mapbox.Position(e[0], e[1])))
      .toList();

  final camera = await map.cameraForCoordinatesPadding(
    points,
    mapbox.CameraOptions(),
    mapbox.MbxEdgeInsets(top: 40, left: 40, bottom: 40, right: 40),
    null,
    null,
  );
  if (camera != null) {
    await map.setCamera(camera);
  }
}
