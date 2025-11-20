import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import 'map_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Broadcast stream for global alert icon size changes
class AlertsSettings {
  static final StreamController<double> _iconSizeCtl = StreamController<double>.broadcast();
  static Stream<double> get iconSizeStream => _iconSizeCtl.stream;

  static Future<void> setGlobalIconSize(double size) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('alerts_icon_size', size);
    _iconSizeCtl.add(size);
  }

  static Future<double> loadGlobalIconSize() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble('alerts_icon_size') ?? 1.0;
  }
}

typedef ShowDetails = void Function(String docId, Map<String, dynamic> meta);

/// Manages Firestore <-> Mapbox alert pins and vote/hide logic.
class AlertsController implements mapbox.OnPointAnnotationClickListener {
  AlertsController(this._showDetails);

  final ShowDetails _showDetails;

  mapbox.MapboxMap? _map;
  mapbox.PointAnnotationManager? _manager;
  double _iconScale = 1.0;
  StreamSubscription<double>? _iconSub;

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
    // load persisted icon size and subscribe to changes
    try {
      _iconScale = await AlertsSettings.loadGlobalIconSize();
    } catch (_) {}
    _iconSub = AlertsSettings.iconSizeStream.listen((s) async {
      try {
        await _onIconSizeChanged(s);
      } catch (_) {}
    });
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
    try {
      await _iconSub?.cancel();
    } catch (_) {}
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
      iconSize: _iconScale,
    );

    final ann = await _manager!.create(opts);
    _docToAnn[docId] = ann;
    _annIdToDoc[ann.id] = docId; // ids are String in 2.12.0
    }

  Future<void> _onIconSizeChanged(double size) async {
    if (_manager == null) return;
    _iconScale = size;
    // Recreate all annotations with new size
    final ids = _docToAnn.keys.toList();
    for (final id in ids) {
      final ann = _docToAnn[id];
      try {
        if (ann != null) await _manager?.delete(ann);
      } catch (_) {}
      _docToAnn.remove(id);
      _annIdToDoc.removeWhere((k, v) => v == id);
    }

    // Re-add from metadata
    for (final entry in _meta.entries) {
      final d = entry.value;
      final lat = (d['lat'] as num?)?.toDouble();
      final lon = (d['lon'] as num?)?.toDouble();
      if (lat == null || lon == null) continue;
      try {
        await _ensureMarker(entry.key, lat, lon);
      } catch (_) {}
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
