import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import 'map_utils.dart';

typedef ShowDetails = void Function(String docId, Map<String, dynamic> meta);

/// Manages Firestore <-> Mapbox alert pins and vote/hide logic.
class AlertsController implements mapbox.OnPointAnnotationClickListener {
  AlertsController(this._showDetails);

  final ShowDetails _showDetails;

  mapbox.MapboxMap? _map;
  mapbox.PointAnnotationManager? _manager;

  // ids/metas
  final _annIdToDoc = <String, String>{};
  final _docToAnn = <String, mapbox.PointAnnotation>{};
  final _meta = <String, Map<String, dynamic>>{};

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _sub;

  Future<void> attach({required mapbox.MapboxMap map}) async {
    _map = map;
    _manager = await _map!.annotations.createPointAnnotationManager();
    // 2.12.0 supports add*, but not remove*
    _manager?.addOnPointAnnotationClickListener(this);
    _watchAlerts();
  }

  Future<void> detach() async {
    // No removeOnPointAnnotationClickListener in 2.12.0 — just stop our stream and clear pins.
    await _sub?.cancel();
    _sub = null;

    // Best-effort cleanup of annotations
    if (_manager != null && _docToAnn.isNotEmpty) {
      for (final ann in _docToAnn.values) {
        try {
          await _manager!.delete(ann);
        } catch (_) {}
      }
    }
    _docToAnn.clear();
    _annIdToDoc.clear();
    _meta.clear();

    _manager = null;
    _map = null;
  }

  Map<String, dynamic>? metaFor(String docId) => _meta[docId];

  /// Get all active alerts as a list
  /// Each alert is a Map with: docId, title, description, lat, lon, etc.
  List<Map<String, dynamic>> getAllAlerts() {
    return _meta.values.toList();
  }

  /// Get all non-elevator alerts (alerts that should be avoided)
  /// Filters out alerts containing "elevator" keyword
  List<Map<String, dynamic>> getNonElevatorAlerts() {
    return _meta.values.where((alert) {
      final title = (alert['title'] ?? '').toString().toLowerCase();
      final description = (alert['description'] ?? '').toString().toLowerCase();
      final specificLocation = (alert['specificLocation'] ?? '').toString().toLowerCase();
      
      // Skip alerts that contain "elevator" anywhere in the text
      final containsElevator = title.contains('elevator') ||
          description.contains('elevator') ||
          specificLocation.contains('elevator');
      
      return !containsElevator;
    }).toList();
  }

  // ---------- Firestore stream -> pins ----------
  void _watchAlerts() {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    _sub?.cancel();
    _sub = FirebaseFirestore.instance
        .collection('alerts')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .listen((snap) async {
      final keep = <String>{};

      for (final doc in snap.docs) {
        final data = doc.data();

        // Globally closed?
        final isClosed = (data['isClosed'] as bool?) ?? false;
        if (isClosed) continue;

        // Hidden for me?
        final hiddenFor = Map<String, dynamic>.from(data['hiddenFor'] ?? {});
        if (uid != null && hiddenFor[uid] == true) continue;

        final gp = data['locationCoords'];
        if (gp is! GeoPoint) continue;

        keep.add(doc.id);

        _meta[doc.id] = {
          'docId': doc.id,
          'title': (data['title'] ?? 'Alert').toString(),
          'description': (data['description'] ?? '').toString(),
          'specificLocation': (data['specificLocation'] ?? '').toString(),
          'reportedDate': data['reportedDate'],
          'createdAt': data['createdAt'],
          'lat': gp.latitude,
          'lon': gp.longitude,
          'resolvedBy': List<String>.from(data['resolvedBy'] ?? const []),
          'hiddenFor': hiddenFor,
        };

        await _ensureMarker(doc.id, gp.latitude, gp.longitude);
      }

      // Remove stale pins
      for (final id in List<String>.from(_docToAnn.keys)) {
        if (!keep.contains(id)) {
          final ann = _docToAnn[id];
          if (ann != null) {
            try {
              await _manager?.delete(ann);
            } catch (_) {}
          }
          _docToAnn.remove(id);
          _annIdToDoc.removeWhere((k, v) => v == id);
          _meta.remove(id);
        }
      }
    });
  }

  Future<void> _ensureMarker(String docId, double lat, double lon) async {
    if (_manager == null || _docToAnn.containsKey(docId)) return;

    final bytes = await makeAlertIcon(); // yellow "!" icon png bytes
    final opts = mapbox.PointAnnotationOptions(
      geometry: mapbox.Point(coordinates: mapbox.Position(lon, lat)),
      image: bytes,
      iconSize: 1.0,
    );

    final ann = await _manager!.create(opts);
    if (ann != null) {
      _docToAnn[docId] = ann;
      _annIdToDoc[ann.id] = docId; // ids are String in 2.12.0
    }
  }

  // ---------- Clicks ----------
  @override
  void onPointAnnotationClick(mapbox.PointAnnotation annotation) {
    final id = _annIdToDoc[annotation.id];
    if (id == null) return;
    final meta = _meta[id];
    if (meta == null) return;
    _showDetails(id, meta);
  }

  // ---------- Votes / hide-for-me ----------
  /// mark=true: add my vote + hide only for me
  /// mark=false: remove my vote + show back for me
  Future<void> voteResolved({
    required String docId,
    required bool mark,
  }) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Not signed in');

    final ref = FirebaseFirestore.instance.collection('alerts').doc(docId);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data() as Map<String, dynamic>;
      final resolvedBy = List<String>.from(data['resolvedBy'] ?? const []);
      final hiddenFor = Map<String, dynamic>.from(data['hiddenFor'] ?? {});

      if (mark) {
        if (!resolvedBy.contains(uid)) resolvedBy.add(uid);
        hiddenFor[uid] = true; // hide for-me immediately
      } else {
        resolvedBy.removeWhere((e) => e == uid);
        hiddenFor.remove(uid);
      }

      final resolvedCount = resolvedBy.toSet().length;
      final isClosed = resolvedCount >= 2; // 2 distinct users -> hide for all

      tx.update(ref, {
        'resolvedBy': resolvedBy,
        'resolvedCount': resolvedCount,
        'hiddenFor': hiddenFor,
        'isClosed': isClosed,
      });
    });
  }
}
