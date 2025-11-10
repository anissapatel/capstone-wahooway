import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;
import 'package:http/http.dart' as http;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:geolocator/geolocator.dart' as geolocator;
import 'package:flutter/services.dart' show rootBundle;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geojson/geojson.dart';

import 'login_page.dart';
import 'theme_controller.dart';
import 'widgets/wahoo_logo.dart';
import 'route_navigator.dart';
import 'firebase_auth_service.dart';
import 'widgets/taskbar.dart';
import 'profile_page.dart';
import 'alerts_page.dart';

class MapScreen extends StatefulWidget {
  /// Optional camera focus when navigating back from AlertsPage
  final double? focusLat;
  final double? focusLon;
  final double? focusZoom;
  final String? focusToast;

  const MapScreen({
    super.key,
    this.focusLat,
    this.focusLon,
    this.focusZoom,
    this.focusToast,
  });

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final TextEditingController _searchController = TextEditingController();
  
  // Mapbox style URLs
  static const _lightStyleUrl = 'mapbox://styles/mapbox/streets-v12'; // More colorful light theme with building colors
  static const _darkStyleUrl = 'mapbox://styles/mapbox/navigation-night-v1'; // More vibrant dark theme with better contrast

  void _updateMapStyle() {
    if (mapboxMapController == null) return;
    final isDark = ThemeController.instance.mode.value == ThemeMode.dark;
    final styleUrl = isDark ? _darkStyleUrl : _lightStyleUrl;
    mapboxMapController?.style.setStyleURI(styleUrl);
  }
  List<Map<String, dynamic>> _suggestions = [];

  double? _currentLat;
  double? _currentLon;

  mapbox.MapboxMap? mapboxMapController;
  mapbox.CameraOptions? _initialCameraOptions;
  StreamSubscription<geolocator.Position>? _positionStreamSub;
  geolocator.Position? _latestPosition;
  Timer? _cameraDebounceTimer;
  bool _isAnimating = false;
  geolocator.Position? _pendingPosition;
  int _lastCameraUpdateMs = 0;
  static const int _minCameraIntervalMs = 250;

  List<List<double>>? _currentRouteCoords;
  List<Map<String, dynamic>>? _currentRouteSteps;

  List<GeoJsonFeature> _uvaFeatures = [];
  bool _datasetLoaded = false;

  // ---------- Alerts / Markers ----------
  mapbox.PointAnnotationManager? _alertAnnoMgr;
  _PointAnnClicker? _annClicker;

  /// Map annotation.id (String) -> Firestore docId (String)
  final Map<String, String> _annIdToDoc = {};

  /// Firestore docId -> annotation instance
  final Map<String, mapbox.PointAnnotation> _docToAnnotation = {};

  /// Firestore docId -> alert metadata (title/description/date/lat/lon)
  final Map<String, Map<String, dynamic>> _alertMeta = {};

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _alertsSub;

  @override
  void initState() {
    super.initState();
    _prepareInitialCamera();
    _loadUvaDataset();
  }

  @override
  void dispose() {
    // Remove theme listener to avoid leaks
    try {
      ThemeController.instance.mode.removeListener(_updateMapStyle);
    } catch (_) {}

    _positionStreamSub?.cancel();
    _cameraDebounceTimer?.cancel();
    _alertsSub?.cancel();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: SizedBox(
          height: 40,
          child: ValueListenableBuilder<ThemeMode>(
            valueListenable: ThemeController.instance.mode,
            builder: (context, mode, _) {
              final isDark = mode == ThemeMode.dark;
              return TextField(
                controller: _searchController,
                textInputAction: TextInputAction.search,
                style: TextStyle(color: isDark ? Colors.white : Colors.black),
                decoration: InputDecoration(
                  hintText: 'Search places',
                  hintStyle: TextStyle(color: isDark ? Colors.white70 : Colors.black45),
                  filled: true,
                  fillColor: isDark ? Colors.grey[850] : Colors.white,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  border: const OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(8)),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (v) => _searchPlaces(v),
                onSubmitted: (v) => _onSearchSubmit(v),
              );
            },
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Search',
            icon: const Icon(Icons.search),
            onPressed: () => _onSearchSubmit(_searchController.text),
          ),
          // Theme toggle (appears only on Map page)
          ValueListenableBuilder<ThemeMode>(
            valueListenable: ThemeController.instance.mode,
            builder: (context, mode, child) {
              return IconButton(
                tooltip: 'Toggle theme',
                icon: Icon(mode == ThemeMode.dark ? Icons.light_mode : Icons.dark_mode),
                onPressed: () => ThemeController.instance.toggle(),
              );
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          mapbox.MapWidget(
            onMapCreated: _onMapCreated,
            cameraOptions: _initialCameraOptions,
          ),
          if (_suggestions.isNotEmpty)
            Positioned(
              top: kToolbarHeight + 8,
              left: 8,
              right: 8,
              child: Card(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _suggestions.length,
                  itemBuilder: (ctx, i) {
                    final f = _suggestions[i];
                    final name = f['place_name'] ?? f['text'] ?? '';
                    return ListTile(
                      title: Text(name),
                      onTap: () => _selectSuggestion(f),
                    );
                  },
                ),
              ),
            ),
          if (_currentRouteCoords != null && _currentRouteCoords!.isNotEmpty)
            Positioned(
              left: 8,
              right: 8,
              bottom: 24,
              child: RouteNavigator(
                routeCoords: _currentRouteCoords!,
                mapController: mapboxMapController,
                steps: _currentRouteSteps,
              ),
            ),
          Positioned(
            top: 16,
            right: 16,
            child: WahooLogo(opacity: 0.6),
          ),
        ],
      ),
      bottomNavigationBar: Taskbar(currentIndex: 1, onTap: (idx) async {
        // [Profile, Map, Alerts]
        if (idx == 1) return;
        if (idx == 0) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const ProfilePage()),
          );
        } else if (idx == 2) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const AlertsPage()),
          );
        }
      }),
    );
  }

  // ---------------------------------------------------------------------------
  // Auth / Logout
  // ---------------------------------------------------------------------------
  Future<void> _logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log out'),
        content: const Text('Are you sure you want to log out?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Log out')),
        ],
      ),
    );
    if (confirm != true) return;

    await FirebaseAuthService.signOut();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('loggedIn', false);
    if (!mounted) return;
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute(builder: (_) => const LoginPage()));
  }

  // ---------------------------------------------------------------------------
  // Initial camera / follow user
  // ---------------------------------------------------------------------------
  Future<void> _prepareInitialCamera() async {
    final serviceEnabled = await geolocator.Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return;

    geolocator.LocationPermission permission =
        await geolocator.Geolocator.checkPermission();
    if (permission == geolocator.LocationPermission.denied) {
      permission = await geolocator.Geolocator.requestPermission();
    }
    if (permission == geolocator.LocationPermission.denied ||
        permission == geolocator.LocationPermission.deniedForever) {
      return;
    }

    try {
      final pos = await geolocator.Geolocator.getCurrentPosition(
        locationSettings: const geolocator.LocationSettings(
          accuracy: geolocator.LocationAccuracy.best,
        ),
      );
      _currentLat = pos.latitude;
      _currentLon = pos.longitude;

      _initialCameraOptions = mapbox.CameraOptions(
        center: mapbox.Point(
          coordinates: mapbox.Position(pos.longitude, pos.latitude),
        ),
        zoom: 17.0,
      );
      setState(() {});
    } catch (_) {
      // ignore
    }
  }

  Future<void> _onMapCreated(mapbox.MapboxMap controller) async {
    mapboxMapController = controller;
    
    // Initial map style based on current theme
    _updateMapStyle();
    
    // Listen to theme changes and update map style
    ThemeController.instance.mode.addListener(_updateMapStyle);

    // user puck
    await mapboxMapController?.location.updateSettings(
      mapbox.LocationComponentSettings(
        enabled: true,
        pulsingEnabled: true,
      ),
    );

    // focus target from AlertsPage, else initial camera
    if (widget.focusLat != null && widget.focusLon != null) {
      await mapboxMapController?.setCamera(
        mapbox.CameraOptions(
          center: mapbox.Point(
            coordinates: mapbox.Position(widget.focusLon!, widget.focusLat!),
          ),
          zoom: widget.focusZoom ?? 18.0,
        ),
      );
      if (widget.focusToast != null) {
        _showMessage(widget.focusToast!);
      }
    } else if (_initialCameraOptions != null) {
      try {
        await mapboxMapController?.setCamera(_initialCameraOptions!);
      } catch (_) {}
    }

    // softly follow user with debounce + rate limit
    try {
      final permission = await geolocator.Geolocator.checkPermission();
      if (permission == geolocator.LocationPermission.always ||
          permission == geolocator.LocationPermission.whileInUse) {
        final settings = geolocator.LocationSettings(
          accuracy: geolocator.LocationAccuracy.best,
          distanceFilter: 3,
        );
        _positionStreamSub = geolocator.Geolocator
            .getPositionStream(locationSettings: settings)
            .listen((pos) {
          _latestPosition = pos;
          _cameraDebounceTimer?.cancel();
          _cameraDebounceTimer =
              Timer(const Duration(milliseconds: 450), () {
            final latest = _latestPosition;
            if (latest == null) return;
            _performCameraTo(latest);
          });
        });
      }
    } catch (_) {}

    // Create annotations manager (alerts)
    _alertAnnoMgr =
        await mapboxMapController!.annotations.createPointAnnotationManager();

    // register click listener
    _annClicker = _PointAnnClicker((ann) {
      final docId = _annIdToDoc[ann.id];
      if (docId != null) {
        final meta = _alertMeta[docId];
        if (meta != null) {
          _showAlertDetails(meta);
        }
      }
    });
    _alertAnnoMgr?.addOnPointAnnotationClickListener(_annClicker!);

    // start listening to Firestore alerts and paint markers
    _startAlertListener();
  }

  void _performCameraTo(geolocator.Position pos) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final elapsed = now - _lastCameraUpdateMs;
    if (elapsed < _minCameraIntervalMs) {
      _pendingPosition = pos;
      return;
    }

    _lastCameraUpdateMs = now;
    if (_isAnimating) {
      _pendingPosition = pos;
      return;
    }

    _isAnimating = true;
    final cam = mapbox.CameraOptions(
      center: mapbox.Point(
          coordinates: mapbox.Position(pos.longitude, pos.latitude)),
      zoom: _initialCameraOptions?.zoom,
    );
    () async {
      try {
        await mapboxMapController?.flyTo(
          cam,
          mapbox.MapAnimationOptions(duration: 300, startDelay: 0),
        );
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 500));
      _isAnimating = false;
      if (_pendingPosition != null) {
        final p = _pendingPosition!;
        _pendingPosition = null;
        Future.delayed(const Duration(milliseconds: 200),
            () => _performCameraTo(p));
      }
    }();
  }

  // ---------------------------------------------------------------------------
  // Local dataset (UVA features) + search
  // ---------------------------------------------------------------------------
  Future<void> _loadUvaDataset() async {
    try {
      final data =
          await rootBundle.loadString('assets/Engineering_Way_Buildings.geojson');
      final geo = GeoJson();
      await geo.parse(data, nameProperty: 'name');
      setState(() {
        _uvaFeatures = geo.features;
        _datasetLoaded = true;
      });
    } catch (e) {
      debugPrint('Failed to load local dataset: $e');
    }
  }

  String? _loadTokenFromEnv() => dotenv.env['MAPBOX_ACCESS_TOKEN'];

  List<GeoJsonFeature> _findAllFeaturesByName(String query) {
    final q = query.toLowerCase();
    final matches = <GeoJsonFeature>[];
    for (final f in _uvaFeatures) {
      final props = f.properties ?? {};
      final name = props['name']?.toString().toLowerCase() ??
          props['entrance']?.toString().toLowerCase() ??
          props['building']?.toString().toLowerCase();
      if (name != null && name.contains(q)) {
        matches.add(f);
      }
    }
    return matches;
  }

  Future<void> _searchPlaces(String query) async {
    if (query.trim().isEmpty) {
      setState(() => _suggestions = []);
      return;
    }

    List<Map<String, dynamic>> combinedResults = [];

    if (_datasetLoaded) {
      final localMatches = _findAllFeaturesByName(query);
      for (final feature in localMatches) {
        if (feature.geometry is GeoJsonPoint) {
          final point = (feature.geometry as GeoJsonPoint).geoPoint;
          final props = feature.properties ?? {};
          final name = props['entrance']?.toString() ??
              props['building']?.toString() ??
              props['name']?.toString() ??
              'Unknown Location';
          if (name == 'Unknown Location') continue;

          combinedResults.add({
            'place_name': name,
            'text': name,
            'center': [point.longitude, point.latitude],
            'isLocal': true,
            'properties': feature.properties,
          });
        }
      }
    }

    final token = _loadTokenFromEnv();
    if (token != null) {
      final url = Uri.parse(
          'https://api.mapbox.com/geocoding/v5/mapbox.places/${Uri.encodeComponent(query)}.json?access_token=$token&autocomplete=true&limit=5');
      try {
        final resp = await http.get(url);
        if (resp.statusCode == 200) {
          final data = json.decode(resp.body) as Map<String, dynamic>;
          final features = (data['features'] as List<dynamic>?) ?? [];
          combinedResults.addAll(features
              .map((f) => {...(f as Map<String, dynamic>), 'isLocal': false})
              .toList());
        }
      } catch (e) {
        debugPrint('Mapbox search error: $e');
      }
    }

    setState(() {
      _suggestions = combinedResults;
    });
  }

  Future<void> _onSearchSubmit(String query) async {
    await _searchPlaces(query);
    if (!mounted) return;

    if (_suggestions.isNotEmpty) {
      final first = _suggestions.first;
      await _selectSuggestion(first);
      return;
    }

    _showMessage('No results found for "$query"');
    setState(() => _suggestions = []);
  }

  Future<void> _selectSuggestion(Map<String, dynamic> feature) async {
    setState(() {
      _suggestions = [];
      _searchController.text = feature['place_name'] ?? feature['text'] ?? '';
    });
    try {
      FocusScope.of(context).unfocus();
    } catch (_) {}

    final coords = (feature['center'] as List<dynamic>?)?.cast<num>();
    if (coords == null || coords.length < 2) return;
    final destLon = coords[0].toDouble();
    final destLat = coords[1].toDouble();

    if (_currentLat == null || _currentLon == null) {
      try {
        final pos = await geolocator.Geolocator.getCurrentPosition(
          locationSettings: const geolocator.LocationSettings(
            accuracy: geolocator.LocationAccuracy.best,
          ),
        );
        _currentLat = pos.latitude;
        _currentLon = pos.longitude;
      } catch (_) {
        _showMessage('Could not get current location');
        return;
      }
    }
    if (_currentLat == null || _currentLon == null) {
      _showMessage('Current location not available');
      return;
    }

    final token = _loadTokenFromEnv();
    if (token == null) {
      _showMessage('Mapbox token not found');
      return;
    }

    final coordsStr = '${_currentLon!},${_currentLat!};$destLon,$destLat';
    final url = Uri.parse(
        'https://api.mapbox.com/directions/v5/mapbox/walking/$coordsStr?geometries=geojson&steps=true&access_token=$token');
    try {
      final resp = await http.get(url);
      if (resp.statusCode == 200) {
        final data = json.decode(resp.body) as Map<String, dynamic>;
        final routes = (data['routes'] as List<dynamic>?) ?? [];
        if (routes.isNotEmpty) {
          final route = routes[0] as Map<String, dynamic>;
          final geometry = route['geometry'] as Map<String, dynamic>?;
          final coordsList = (geometry?['coordinates'] as List<dynamic>?) ?? [];
          if (coordsList.isEmpty) {
            _showMessage('No route geometry found');
            return;
          }

          _currentRouteCoords = coordsList
              .cast<List<dynamic>>()
              .map((c) => [(c[0] as num).toDouble(), (c[1] as num).toDouble()])
              .toList();

          List<Map<String, dynamic>> stepsList = [];
          try {
            final legs = (route['legs'] as List<dynamic>?) ?? [];
            for (final leg in legs) {
              final legMap = leg as Map<String, dynamic>;
              final steps = (legMap['steps'] as List<dynamic>?) ?? [];
              for (final s in steps) {
                final step = s as Map<String, dynamic>;
                final instr =
                    (step['maneuver'] as Map<String, dynamic>?)?['instruction']
                        as String?;
                final dist =
                    (step['distance'] as num?)?.toDouble() ?? 0.0;
                if (instr != null) {
                  stepsList.add(
                      {'instruction': instr, 'distance': dist, 'raw': step});
                }
              }
            }
          } catch (_) {}

          if (stepsList.isNotEmpty && _currentRouteCoords != null) {
            final coords = _currentRouteCoords!;
            int lastIdx = 0;
            final enriched = <Map<String, dynamic>>[];
            for (final step in stepsList) {
              int startIdx = lastIdx;
              int endIdx = coords.length - 1;
              try {
                final raw = step['raw'] as Map<String, dynamic>?;
                final maneuver =
                    (raw?['maneuver'] as Map<String, dynamic>?)?['location']
                        as List<dynamic>?;
                if (maneuver != null && maneuver.length >= 2) {
                  final mLon = (maneuver[0] as num).toDouble();
                  final mLat = (maneuver[1] as num).toDouble();
                  double bestDist = double.infinity;
                  int bestIdx = lastIdx;
                  for (int i = lastIdx; i < coords.length; i++) {
                    final d = _haversineDistanceCoords(
                        [coords[i][0], coords[i][1]], [mLon, mLat]);
                    if (d < bestDist) {
                      bestDist = d;
                      bestIdx = i;
                    }
                  }
                  startIdx = bestIdx;
                  endIdx = bestIdx;
                } else {
                  final stepDist = step['distance'] as double? ?? 0.0;
                  double acc = 0.0;
                  for (int i = lastIdx; i < coords.length - 1; i++) {
                    final seg =
                        _haversineDistanceCoords(coords[i], coords[i + 1]);
                    acc += seg;
                    if (acc >= stepDist) {
                      endIdx = i + 1;
                      break;
                    }
                  }
                }
              } catch (_) {}
              enriched.add({
                'instruction': step['instruction'],
                'distance': step['distance'],
                'startIndex': startIdx,
                'endIndex': endIdx,
              });
              lastIdx = math.min(endIdx, coords.length - 1);
            }
            _currentRouteSteps = enriched;
          } else {
            _currentRouteSteps = null;
          }

          await _drawRoute(coordsList.cast<List<dynamic>>());
          _showMessage('Route found');
          setState(() {});
        } else {
          _showMessage('No routes found');
        }
      } else {
        _showMessage('Directions request failed (${resp.statusCode})');
      }
    } catch (e) {
      _showMessage('Error fetching directions: $e');
      debugPrint('Directions error: $e');
    }
  }

  Map<String, double> _computeBBoxFromCoordsList(
      List<List<dynamic>> coordsList) {
    double minLon = double.infinity,
        minLat = double.infinity,
        maxLon = -double.infinity,
        maxLat = -double.infinity;
    for (final pair in coordsList) {
      final lon = (pair[0] as num).toDouble();
      final lat = (pair[1] as num).toDouble();
      if (lon < minLon) minLon = lon;
      if (lon > maxLon) maxLon = lon;
      if (lat < minLat) minLat = lat;
      if (lat > maxLat) maxLat = maxLat;
    }
    return {
      'minLon': minLon,
      'minLat': minLat,
      'maxLon': maxLon,
      'maxLat': maxLat
    };
  }

  double _haversineDistanceCoords(List<double> a, List<double> b) {
    const r = 6371000.0;
    final lat1 = a[1];
    final lon1 = a[0];
    final lat2 = b[1];
    final lon2 = b[0];
    final dLat = (lat2 - lat1) * (math.pi / 180.0);
    final dLon = (lon2 - lon1) * (math.pi / 180.0);
    final radLat1 = lat1 * (math.pi / 180.0);
    final radLat2 = lat2 * (math.pi / 180.0);
    final aHarv = (math.sin(dLat / 2) * math.sin(dLat / 2)) +
        (math.cos(radLat1) *
            math.cos(radLat2) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2));
    final c = 2 * math.atan2(math.sqrt(aHarv), math.sqrt(1 - aHarv));
    return r * c;
  }

  Future<void> _drawRoute(List<List<dynamic>> coordsList) async {
    final geojson = {
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'geometry': {'type': 'LineString', 'coordinates': coordsList},
          'properties': {}
        }
      ]
    };

    const srcId = 'route_source';
    const layerId = 'route_layer';

    try {
      if (await mapboxMapController?.style.styleLayerExists(layerId) == true) {
        await mapboxMapController?.style.removeStyleLayer(layerId);
      }
    } catch (_) {}
    try {
      if (await mapboxMapController?.style.styleSourceExists(srcId) == true) {
        await mapboxMapController?.style.removeStyleSource(srcId);
      }
    } catch (_) {}

    await mapboxMapController?.style.addSource(
      mapbox.GeoJsonSource(id: srcId, data: json.encode(geojson)),
    );
    await mapboxMapController?.style.addLayer(
      mapbox.LineLayer(
        id: layerId,
        sourceId: srcId,
        lineJoin: mapbox.LineJoin.ROUND,
        lineCap: mapbox.LineCap.ROUND,
        lineColor: 0xFFFF0000,
        lineWidth: 4.0,
      ),
    );

    final bbox = _computeBBoxFromCoordsList(
      coordsList
          .map((e) => [(e[0] as num).toDouble(), (e[1] as num).toDouble()])
          .toList(),
    );
    final centerLon = (bbox['minLon']! + bbox['maxLon']!) / 2;
    final centerLat = (bbox['minLat']! + bbox['maxLat']!) / 2;

    final points = coordsList
        .map((p) => mapbox.Point(
              coordinates: mapbox.Position(
                  (p[0] as num).toDouble(), (p[1] as num).toDouble()),
            ))
        .toList();

    try {
      final cameraOptions =
          await mapboxMapController?.cameraForCoordinatesPadding(
        points,
        mapbox.CameraOptions(),
        mapbox.MbxEdgeInsets(top: 40, left: 40, bottom: 40, right: 40),
        null,
        null,
      );
      if (cameraOptions != null) {
        await mapboxMapController?.setCamera(cameraOptions);
      } else {
        await mapboxMapController?.setCamera(
          mapbox.CameraOptions(
            center: mapbox.Point(
              coordinates: mapbox.Position(centerLon, centerLat),
            ),
            zoom: 12.0,
          ),
        );
      }
    } catch (_) {
      await mapboxMapController?.setCamera(
        mapbox.CameraOptions(
          center: mapbox.Point(
              coordinates: mapbox.Position(centerLon, centerLat)),
          zoom: 12.0,
        ),
      );
    }
  }

  void _showMessage(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // ---------------------------------------------------------------------------
  // ALERTS: Firestore -> yellow "!" markers + details sheet
  // ---------------------------------------------------------------------------
  void _startAlertListener() {
    _alertsSub?.cancel();
    _alertsSub = FirebaseFirestore.instance
        .collection('alerts')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .listen((snap) async {
      final currentIds = <String>{};
      for (final doc in snap.docs) {
        currentIds.add(doc.id);
        final data = doc.data();
        if (data['locationCoords'] is GeoPoint) {
          final gp = data['locationCoords'] as GeoPoint;
          await _addOrUpdateAlertMarker(
            doc.id,
            gp.latitude,
            gp.longitude,
            data,
          );
        }
      }

      // Remove any markers that no longer exist in the query
      final toRemove = _docToAnnotation.keys
          .where((id) => !currentIds.contains(id))
          .toList();
      for (final id in toRemove) {
        final ann = _docToAnnotation[id];
        if (ann != null) {
          try {
            await _alertAnnoMgr?.delete(ann);
          } catch (_) {}
        }
        _docToAnnotation.remove(id);
        _alertMeta.remove(id);
        _annIdToDoc.removeWhere((k, v) => v == id);
      }
    });
  }

  Future<void> _addOrUpdateAlertMarker(
    String docId,
    double lat,
    double lon,
    Map<String, dynamic> data,
  ) async {
    if (mapboxMapController == null || _alertAnnoMgr == null) return;

    // Save metadata for info sheet
    _alertMeta[docId] = {
      'title': (data['title'] ?? '').toString(),
      'description': (data['description'] ?? '').toString(),
      'specificLocation': (data['specificLocation'] ?? '').toString(),
      'reportedDate': data['reportedDate'],
      'createdAt': data['createdAt'],
      'lat': lat,
      'lon': lon,
    };

    // If already exists, delete and recreate (simple approach)
    final existing = _docToAnnotation[docId];
    if (existing != null) {
      try {
        await _alertAnnoMgr?.delete(existing);
      } catch (_) {}
      _docToAnnotation.remove(docId);
      _annIdToDoc.removeWhere((k, v) => v == docId);
    }

    final iconBytes = await _makeAlertIcon(); // yellow circle with “!”
    final opts = mapbox.PointAnnotationOptions(
      geometry: mapbox.Point(coordinates: mapbox.Position(lon, lat)),
      image: iconBytes, // <-- use bytes here for 2.12.0
      iconSize: 1.0,
    );

    final ann = await _alertAnnoMgr!.create(opts);
    if (ann != null) {
      _docToAnnotation[docId] = ann;
      _annIdToDoc[ann.id] = docId; // ann.id is a String in 2.12.0
    }
  }

  void _showAlertDetails(Map<String, dynamic> meta) {
    final ts = meta['reportedDate'] as Timestamp?;
    final when = ts != null ? ts.toDate() : null;
    final whenStr =
        when != null ? '${when.year}-${when.month.toString().padLeft(2, '0')}-${when.day.toString().padLeft(2, '0')}' : 'N/A';

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                meta['title']?.toString().isNotEmpty == true
                    ? meta['title']
                    : 'Alert',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              if ((meta['specificLocation'] as String?)?.isNotEmpty == true)
                Text('Location: ${meta['specificLocation']}'),
              const SizedBox(height: 6),
              Text('Date: $whenStr'),
              const SizedBox(height: 12),
              if ((meta['description'] as String?)?.isNotEmpty == true)
                Text(meta['description']),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(Icons.location_on, size: 18),
                  const SizedBox(width: 6),
                  Text('(${meta['lat']?.toStringAsFixed(6)}, ${meta['lon']?.toStringAsFixed(6)})'),
                ],
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Paint a yellow circular pin with a black exclamation mark, return PNG bytes.
  Future<Uint8List> _makeAlertIcon({double size = 96}) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final center = Offset(size / 2, size / 2);
    final radius = size * 0.45;

    // Outer circle (yellow)
    final yellow = Paint()..color = const Color(0xFFFFD54F); // amber-ish
    canvas.drawCircle(center, radius, yellow);

    // Dark stroke
    final stroke = Paint()
      ..color = const Color(0xFF333333)
      ..style = PaintingStyle.stroke
      ..strokeWidth = size * 0.04;
    canvas.drawCircle(center, radius, stroke);

    // "!" mark
    final textPainter = TextPainter(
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
    );
    textPainter.layout();
    final tpOffset = Offset(
      center.dx - textPainter.width / 2,
      center.dy - textPainter.height / 2 + size * 0.02,
    );
    textPainter.paint(canvas, tpOffset);

    final picture = recorder.endRecording();
    final img = await picture.toImage(size.toInt(), size.toInt());
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  }
}

// Concrete listener required by mapbox_maps_flutter 2.12.0
class _PointAnnClicker implements mapbox.OnPointAnnotationClickListener {
  _PointAnnClicker(this.onClick);
  final void Function(mapbox.PointAnnotation) onClick;

  @override
  void onPointAnnotationClick(mapbox.PointAnnotation annotation) {
    onClick(annotation);
  }
}
