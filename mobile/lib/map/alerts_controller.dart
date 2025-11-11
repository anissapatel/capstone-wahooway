import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import 'map_utils.dart';

/// Listens to Firestore `alerts` and renders yellow (!) pins.
/// Taps bubble out via `onTapDetails`. Also exposes `deleteAlert(docId)`.
class AlertsController implements mapbox.OnPointAnnotationClickListener {
  AlertsController({
    required this.map,
    required this.onTapDetails,
    required this.showMessage,
  });

  final mapbox.MapboxMap map;
  final void Function(String docId, Map<String, dynamic> meta) onTapDetails;
  final void Function(String message) showMessage;

  mapbox.PointAnnotationManager? _manager;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _sub;

  final Map<String, String> _annIdToDoc = {};
  final Map<String, mapbox.PointAnnotation> _docToAnnotation = {};
  final Map<String, Map<String, dynamic>> _meta = {};

  Map<String, Map<String, dynamic>> get meta => _meta;

  Future<void> init() async {
    _manager = await map.annotations.createPointAnnotationManager();
    _manager?.addOnPointAnnotationClickListener(this);

    _sub = FirebaseFirestore.instance
        .collection('alerts')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .listen(_onSnapshot, onError: (e) => showMessage('Alerts error: $e'));
  }

  Future<void> dispose() async {
    _sub?.cancel();
    _sub = null;
    if (_manager != null) {
      try { await _manager!.deleteAll(); } catch (_) {}
      // Some SDK versions don’t expose a remove* method; skip safely.
      // try { _manager?.removeOnPointAnnotationClickListener(this); } catch (_) {}
    }
  }

  @override
  void onPointAnnotationClick(mapbox.PointAnnotation annotation) {
    final docId = _annIdToDoc[annotation.id];
    if (docId == null) return;
    final m = _meta[docId];
    if (m == null) return;
    onTapDetails(docId, m);
  }

  Future<void> _onSnapshot(QuerySnapshot<Map<String, dynamic>> snap) async {
    final seen = <String>{};

    for (final doc in snap.docs) {
      seen.add(doc.id);
      final data = doc.data();
      if (data['locationCoords'] is GeoPoint) {
        final gp = data['locationCoords'] as GeoPoint;
        await _addOrUpdate(doc.id, gp.latitude, gp.longitude, data);
      }
    }

    final toRemove = _docToAnnotation.keys.where((id) => !seen.contains(id)).toList();
    for (final id in toRemove) {
      final ann = _docToAnnotation.remove(id);
      if (ann != null) {
        try { await _manager?.delete(ann); } catch (_) {}
      }
      _meta.remove(id);
      _annIdToDoc.removeWhere((k, v) => v == id);
    }
  }

  Future<void> _addOrUpdate(
    String docId,
    double lat,
    double lon,
    Map<String, dynamic> data,
  ) async {
    _meta[docId] = {
      'docId': docId,
      'title': (data['title'] ?? '').toString(),
      'description': (data['description'] ?? '').toString(),
      'specificLocation': (data['specificLocation'] ?? '').toString(),
      'reportedDate': data['reportedDate'],
      'createdAt': data['createdAt'],
      'reporterUid': (data['reporterUid'] ?? '').toString(),
      'lat': lat,
      'lon': lon,
    };

    final existing = _docToAnnotation[docId];
    if (existing != null) {
      try { await _manager?.delete(existing); } catch (_) {}
      _docToAnnotation.remove(docId);
      _annIdToDoc.removeWhere((k, v) => v == docId);
    }

    final img = await makeAlertIcon();
    final opts = mapbox.PointAnnotationOptions(
      geometry: mapbox.Point(coordinates: mapbox.Position(lon, lat)),
      image: img,
      iconSize: 1.0,
    );
    final ann = await _manager!.create(opts);
    if (ann != null) {
      _docToAnnotation[docId] = ann;
      _annIdToDoc[ann.id] = docId;
    }
  }

  Future<void> deleteAlert(String docId) async {
    await FirebaseFirestore.instance.collection('alerts').doc(docId).delete();

    final ann = _docToAnnotation.remove(docId);
    if (ann != null) {
      try { await _manager?.delete(ann); } catch (_) {}
    }
    _annIdToDoc.removeWhere((k, v) => v == docId);
    _meta.remove(docId);
  }
}
