import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import 'map_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Manages user preferences for alert display, including icon size settings.
/// Uses a broadcast stream to notify the app of changes to alert icon size.
class AlertsSettings {
  static final StreamController<double> _iconSizeCtl = StreamController<double>.broadcast();
  
  /// Stream that emits whenever the global alert icon size changes.
  static Stream<double> get iconSizeStream => _iconSizeCtl.stream;

  /// Sets the global alert icon size and persists it to local storage.
  /// Notifies all listeners of the change via [iconSizeStream].
  static Future<void> setGlobalIconSize(double size) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('alerts_icon_size', size);
    _iconSizeCtl.add(size);
  }

  /// Loads the previously saved alert icon size from local storage.
  /// Returns 1.0 as the default if no preference has been saved.
  static Future<double> loadGlobalIconSize() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble('alerts_icon_size') ?? 1.0;
  }
}

typedef ShowDetails = void Function(String docId, Map<String, dynamic> meta);

/// Manages the synchronization of Firestore alert documents with Mapbox map markers.
/// Handles displaying alerts as clickable pins, filtering alerts, and managing user voting/hiding actions.
class AlertsController implements mapbox.OnPointAnnotationClickListener {
  AlertsController(this._showDetails);

  final ShowDetails _showDetails;

  mapbox.MapboxMap? _map;
  mapbox.PointAnnotationManager? _manager;
  double _iconScale = 1.0;
  StreamSubscription<double>? _iconSub;

  // Maps between annotation IDs, document IDs, and metadata
  final _annIdToDoc = <String, String>{};
  final _docToAnn = <String, mapbox.PointAnnotation>{};
  final _meta = <String, Map<String, dynamic>>{};

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _sub;

  /// Attaches this controller to a Mapbox map and starts listening for alert updates.
  /// Must be called before the controller can function.
  Future<void> attach({required mapbox.MapboxMap map}) async {
    _map = map;
    _manager = await _map!.annotations.createPointAnnotationManager();
    _manager?.addOnPointAnnotationClickListener(this);
    
    // Load and listen to icon size changes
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

  /// Detaches this controller from the map and stops listening for updates.
  /// Cleans up all markers and resources.
  Future<void> detach() async {
    await _sub?.cancel();
    _sub = null;

    // Clean up all annotations from the map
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

  /// Returns the metadata for a specific alert document, or null if not found.
  Map<String, dynamic>? metaFor(String docId) => _meta[docId];

  /// Returns all active alerts as a list of alert metadata dictionaries.
  /// Each alert contains: docId, title, description, lat, lon, resolvedBy, hiddenFor, etc.
  List<Map<String, dynamic>> getAllAlerts() {
    return _meta.values.toList();
  }

  /// Returns all active alerts that don't contain "elevator" in their title, description, or location.
  /// Useful for filtering out elevator-related alerts from route avoidance calculations.
  List<Map<String, dynamic>> getNonElevatorAlerts() {
    return _meta.values.where((alert) {
      final title = (alert['title'] ?? '').toString().toLowerCase();
      final description = (alert['description'] ?? '').toString().toLowerCase();
      final specificLocation = (alert['specificLocation'] ?? '').toString().toLowerCase();
      
      final containsElevator = title.contains('elevator') ||
          description.contains('elevator') ||
          specificLocation.contains('elevator');
      
      return !containsElevator;
    }).toList();
  }

  /// Subscribes to Firestore alert documents and syncs them to the map as markers.
  /// Filters alerts based on closure status and user's hide-for-me preferences.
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

        // Skip if globally closed
        final isClosed = (data['isClosed'] as bool?) ?? false;
        if (isClosed) continue;

        // Skip if hidden for current user
        final hiddenFor = Map<String, dynamic>.from(data['hiddenFor'] ?? {});
        if (uid != null && hiddenFor[uid] == true) continue;

        final gp = data['locationCoords'];
        if (gp is! GeoPoint) continue;

        keep.add(doc.id);

        // Store alert metadata for later retrieval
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

      // Remove markers for alerts that no longer exist or are filtered out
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

  /// Ensures a marker exists on the map for the given alert.
  /// If the marker already exists, does nothing.
  Future<void> _ensureMarker(String docId, double lat, double lon) async {
    if (_manager == null || _docToAnn.containsKey(docId)) return;

    final bytes = await makeAlertIcon();
    final opts = mapbox.PointAnnotationOptions(
      geometry: mapbox.Point(coordinates: mapbox.Position(lon, lat)),
      image: bytes,
      iconSize: _iconScale,
    );

    final ann = await _manager!.create(opts);
    _docToAnn[docId] = ann;
    _annIdToDoc[ann.id] = docId;
  }

  /// Rebuilds all alert markers with the new icon size when the user changes the setting.
  Future<void> _onIconSizeChanged(double size) async {
    if (_manager == null) return;
    _iconScale = size;
    
    // Remove all old markers
    final ids = _docToAnn.keys.toList();
    for (final id in ids) {
      final ann = _docToAnn[id];
      try {
        if (ann != null) await _manager?.delete(ann);
      } catch (_) {}
      _docToAnn.remove(id);
      _annIdToDoc.removeWhere((k, v) => v == id);
    }

    // Re-add all markers with new size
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

  /// Handles user taps on alert markers, calling the details callback.
  @override
  void onPointAnnotationClick(mapbox.PointAnnotation annotation) {
    final id = _annIdToDoc[annotation.id];
    if (id == null) return;
    final meta = _meta[id];
    if (meta == null) return;
    _showDetails(id, meta);
  }

  /// Marks an alert as resolved/unresolved for the current user.
  /// When [mark] is true: adds the user's vote and hides the alert for them.
  /// When [mark] is false: removes the user's vote and unhides the alert.
  /// Alerts are auto-closed globally when 2+ distinct users mark them as resolved.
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
        // Add user's vote and hide for them
        if (!resolvedBy.contains(uid)) resolvedBy.add(uid);
        hiddenFor[uid] = true;
      } else {
        // Remove user's vote and show for them
        resolvedBy.removeWhere((e) => e == uid);
        hiddenFor.remove(uid);
      }

      // Alert is closed when 2+ distinct users have voted it as resolved
      final resolvedCount = resolvedBy.toSet().length;
      final isClosed = resolvedCount >= 2;

      tx.update(ref, {
        'resolvedBy': resolvedBy,
        'resolvedCount': resolvedCount,
        'hiddenFor': hiddenFor,
        'isClosed': isClosed,
      });
    });
  }
}
