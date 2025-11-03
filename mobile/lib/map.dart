import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'login_page.dart';
import 'route_navigator.dart';
import 'package:geolocator/geolocator.dart' as geolocator;
import 'firebase_auth_service.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:geojson/geojson.dart';
import 'widgets/taskbar.dart';
import 'profile_page.dart';
import 'alerts_page.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<Map<String, dynamic>> _suggestions = [];

  double? _currentLat;
  double? _currentLon;

  mapbox.MapboxMap? mapboxMapController;
  mapbox.CameraOptions? _initialCameraOptions;
  StreamSubscription<geolocator.Position>? _positionStreamSub;
  geolocator.Position? _latestPosition;
  Timer? _cameraDebounceTimer;
  bool _isAnimating = false;
  int _lastNavigatorUpdateTick = 0;
  geolocator.Position? _pendingPosition;
  int _lastCameraUpdateMs = 0;
  static const int _minCameraIntervalMs = 250; // minimum ms between camera updates
  List<List<double>>? _currentRouteCoords;
  List<Map<String, dynamic>>? _currentRouteSteps;
  List<GeoJsonFeature> _uvaFeatures = [];
  bool _datasetLoaded = false;

  @override
  void initState() {
    super.initState();
    _prepareInitialCamera();
    _loadUvaDataset();
  }

  @override
  void dispose() {
    _positionStreamSub?.cancel();
    _cameraDebounceTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: SizedBox(
          height: 40,
          child: TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              hintText: 'Search places',
              filled: true,
              fillColor: Colors.white,
              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(8)),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: (v) => _searchPlaces(v),
            onSubmitted: (v) => _onSearchSubmit(v),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Search',
            icon: const Icon(Icons.search),
            onPressed: () => _onSearchSubmit(_searchController.text),
          ),
          IconButton(
            tooltip: 'Log out',
            icon: const Icon(Icons.logout),
            onPressed: _logout,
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
        ],
      ),
      // persistent taskbar at bottom across map/profile/alerts
      bottomNavigationBar: Taskbar(currentIndex: 1, onTap: (idx) async {
        // Order is [Profile, Map, Alerts], so Map is index 1
        if (idx == 1) return; // already on map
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

  // Sign out from Firebase and clear persisted flag
  await FirebaseAuthService.signOut();
  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool('loggedIn', false);
    if (!mounted) return;
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute(builder: (_) => const LoginPage()));
  }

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
        center: mapbox.Point(coordinates: mapbox.Position(pos.longitude, pos.latitude)),
        zoom: 17.0,
      );
      setState(() {});

      if (mapboxMapController != null && _initialCameraOptions != null) {
        try {
          await mapboxMapController!.setCamera(_initialCameraOptions!);
        } catch (_) {}
      }
    } catch (_) {
      // ignore errors
    }
  }

  // Future<void> _loadUvaDataset() async {
  //   try {
  //     final data = await rootBundle.loadString('assets/Engineering_Way_Buildings.geojson');
  //     final geo = GeoJson();
  //     await geo.parse(data, nameProperty: 'name');
  //     setState(() {
  //       _uvaFeatures = geo.features;
  //       _datasetLoaded = true;
  //     });
  //     debugPrint('UVA dataset loaded with ${_uvaFeatures.length} features');
  //   } catch (e) {
  //     debugPrint('Failed to load local dataset: $e');
  //   }
  // }

  Future<void> _loadUvaDataset() async {
    try {
      final data = await rootBundle.loadString('assets/Engineering_Way_Buildings.geojson');
      final geo = GeoJson();
      await geo.parse(data, nameProperty: 'name');
      setState(() {
        _uvaFeatures = geo.features;
        _datasetLoaded = true;
      });
      debugPrint('✅ flUVA dataset loaded with ${_uvaFeatures.length} features');

      // 🔍 Print sample properties to confirm what fields exist
      for (final f in _uvaFeatures.take(5)) {
        debugPrint('Feature properties: ${f.properties}');
      }

      // 🔬 Test the search manually for known building names
      final testNames = ["Thornton C Wing", "Olsson Hall", "Rice Hall"];
      for (final t in testNames) {
        final match = _findFeatureByName(t);
        debugPrint('Search for "$t" → ${match != null ? "FOUND" : "not found"}');
      }
    } catch (e) {
      debugPrint('❌ Failed to load local dataset: $e');
    }
  }



  Future<void> _onMapCreated(mapbox.MapboxMap controller) async {
    setState(() {
      mapboxMapController = controller;
    });

    // Show the user puck.
    await mapboxMapController?.location.updateSettings(
      mapbox.LocationComponentSettings(
        enabled: true,
        pulsingEnabled: true,
      ),
    );

    // If we already prepared a user-centered camera, apply it.
    if (_initialCameraOptions != null) {
      try {
        await mapboxMapController?.setCamera(_initialCameraOptions!);
      } catch (_) {}
    }

    // Start listening to location updates and softly follow the user.
    try {
      final permission = await geolocator.Geolocator.checkPermission();
      if (permission == geolocator.LocationPermission.always ||
          permission == geolocator.LocationPermission.whileInUse) {
        final settings = geolocator.LocationSettings(
          accuracy: geolocator.LocationAccuracy.best,
          distanceFilter: 3,
        );
        _positionStreamSub = geolocator.Geolocator.getPositionStream(locationSettings: settings).listen((pos) {
          // Debounce frequent GPS updates to avoid overlapping flyTo calls which
          // can cause ImageReader buffer exhaustion on Android.
          _latestPosition = pos;
          // Reset debounce timer
          _cameraDebounceTimer?.cancel();
          _cameraDebounceTimer = Timer(const Duration(milliseconds: 450), () {
            final latest = _latestPosition;
            if (latest == null) return;
            // Delegate to the rate-limited animator helper (no await here)
            _performCameraTo(latest);
          });
        });
      }
    } catch (_) {}
  }

  // Rate-limited camera movement helper. Ensures we don't call flyTo/setCamera
  // too frequently which can lead to ImageReader buffer exhaustion on Android.
  void _performCameraTo(geolocator.Position pos) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final elapsed = now - _lastCameraUpdateMs;
    // If we recently updated, keep pending and return
    if (elapsed < _minCameraIntervalMs) {
      _pendingPosition = pos;
      return;
    }

    _lastCameraUpdateMs = now;
    // If animation in progress, stash pending and return
    if (_isAnimating) {
      _pendingPosition = pos;
      return;
    }

    _isAnimating = true;
    final cam = mapbox.CameraOptions(
      center: mapbox.Point(coordinates: mapbox.Position(pos.longitude, pos.latitude)),
      zoom: _initialCameraOptions?.zoom,
    );
    // Fire-and-forget async animation, handle completion and process pending.
    () async {
      try {
        await mapboxMapController?.flyTo(
          cam,
          mapbox.MapAnimationOptions(duration: 300, startDelay: 0),
        );
      } catch (_) {}
      // Small cooldown before allowing next animation
      await Future.delayed(const Duration(milliseconds: 500));
      _isAnimating = false;
      // If a pending position was set while animating, consume it now
      if (_pendingPosition != null) {
        final p = _pendingPosition!;
        _pendingPosition = null;
        // schedule the next update slightly later to respect interval
        Future.delayed(const Duration(milliseconds: 200), () => _performCameraTo(p));
      }
    }();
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

    // 1. Search local dataset first
    if (_datasetLoaded) {
      final localMatches = _findAllFeaturesByName(query);
      for (final feature in localMatches) {
        if (feature.geometry is GeoJsonPoint) {
          final point = (feature.geometry as GeoJsonPoint).geoPoint;

          // Try multiple property keys to find the name
          final props = feature.properties ?? {};
          final name = props['entrance']?.toString() ??
              props['building']?.toString() ??
              props['name']?.toString() ??
              'Unknown Location';

          // Skip features with no name (like empty point features)
          if (name == 'Unknown Location') {
            debugPrint('⚠️ Skipping feature with no name: $props');
            continue; // Skip this feature
          }

          // Prefer entrance points over building polygons for routing
          final isEntrance = feature.geometry is GeoJsonPoint && props['entrance'] != null;
          final displayName = isEntrance ? name : name;

          debugPrint('✅ Found: $displayName at [${point.longitude}, ${point.latitude}]');

          // Format like Mapbox API results for consistency
          combinedResults.add({
            'place_name': displayName,
            'text': displayName,
            'center': [point.longitude, point.latitude],
            'isLocal': true,
            'isEntrance': isEntrance,
            'properties': feature.properties,
          });
        }
      }
    }

    // 2. Search Mapbox API
    final token = _loadTokenFromEnv();
    if (token != null) {
      final url = Uri.parse(
          'https://api.mapbox.com/geocoding/v5/mapbox.places/${Uri.encodeComponent(query)}.json?access_token=$token&autocomplete=true&limit=5');
      try {
        final resp = await http.get(url);
        if (resp.statusCode == 200) {
          final data = json.decode(resp.body) as Map<String, dynamic>;
          final features = (data['features'] as List<dynamic>?) ?? [];
          combinedResults.addAll(
              features.map((f) => {
                ...(f as Map<String, dynamic>),
                'isLocal': false,
              }).toList()
          );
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
    // First try to search and populate suggestions
    await _searchPlaces(query);

    if (!mounted) return;

    // If we have suggestions, select the first one
    if (_suggestions.isNotEmpty) {
      final first = _suggestions.first;
      await _selectSuggestion(first);
      return;
    }

    // No results found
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

    // Get current location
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

    // Check if this is a local result
    final isLocal = feature['isLocal'] == true;

    // Fetch directions from current location to destination
    final coordsStr = '${_currentLon!},${_currentLat!};$destLon,$destLat';
    final token = _loadTokenFromEnv();
    if (token == null) {
      _showMessage('Mapbox token not found');
      return;
    }

    // Use walking profile for campus navigation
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

          // Save current route coords for navigator
          _currentRouteCoords = coordsList
              .cast<List<dynamic>>()
              .map((c) => [(c[0] as num).toDouble(), (c[1] as num).toDouble()])
              .toList();

          // Extract step-by-step instructions
          List<Map<String, dynamic>> stepsList = [];
          try {
            final legs = (route['legs'] as List<dynamic>?) ?? [];
            for (final leg in legs) {
              final legMap = leg as Map<String, dynamic>;
              final steps = (legMap['steps'] as List<dynamic>?) ?? [];
              for (final s in steps) {
                final step = s as Map<String, dynamic>;
                final instr = (step['maneuver'] as Map<String, dynamic>?)?['instruction'] as String?;
                final dist = (step['distance'] as num?)?.toDouble() ?? 0.0;
                if (instr != null) {
                  stepsList.add({'instruction': instr, 'distance': dist, 'raw': step});
                }
              }
            }
          } catch (_) {}

          // Compute start/end indices on the route coords for each step
          if (stepsList.isNotEmpty && _currentRouteCoords != null) {
            final coords = _currentRouteCoords!;
            int lastIdx = 0;
            final enriched = <Map<String, dynamic>>[];
            for (final step in stepsList) {
              int startIdx = lastIdx;
              int endIdx = coords.length - 1;
              try {
                final raw = step['raw'] as Map<String, dynamic>?;
                final maneuver = (raw?['maneuver'] as Map<String, dynamic>?)?['location'] as List<dynamic>?;
                if (maneuver != null && maneuver.length >= 2) {
                  final mLon = (maneuver[0] as num).toDouble();
                  final mLat = (maneuver[1] as num).toDouble();
                  double bestDist = double.infinity;
                  int bestIdx = lastIdx;
                  for (int i = lastIdx; i < coords.length; i++) {
                    final d = _haversineDistanceCoords([coords[i][0], coords[i][1]], [mLon, mLat]);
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
                    final seg = _haversineDistanceCoords(coords[i], coords[i + 1]);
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

          // Draw the route
          await _drawRoute(coordsList.cast<List<dynamic>>());

          // Show success message
          if (isLocal) {
            _showMessage('Route to ${feature['text']} from local dataset');
          } else {
            _showMessage('Route found');
          }

          // Trigger a state update to show the RouteNavigator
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
      if (lat > maxLat) maxLat = lat;
    }
    return {
      'minLon': minLon,
      'minLat': minLat,
      'maxLon': maxLon,
      'maxLat': maxLat
    };
  }

  // Haversine distance helper (meters)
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
    final aHarv =
        (math.sin(dLat / 2) * math.sin(dLat / 2)) +
            (math.cos(radLat1) * math.cos(radLat2) * math.sin(dLon / 2) * math.sin(dLon / 2));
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

    // remove old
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

    final bbox = _computeBBoxFromCoordsList(coordsList);
    final centerLon = (bbox['minLon']! + bbox['maxLon']!) / 2;
    final centerLat = (bbox['minLat']! + bbox['maxLat']!) / 2;

  final points = coordsList
    .map((p) => mapbox.Point(
      coordinates: mapbox.Position(
        (p[0] as num).toDouble(), (p[1] as num).toDouble())))
    .toList();

    try {
      final cameraOptions = await mapboxMapController?.cameraForCoordinatesPadding(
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
              center: mapbox.Point(coordinates: mapbox.Position(centerLon, centerLat)),
              zoom: 12.0),
        );
      }
    } catch (_) {
  await mapboxMapController?.setCamera(
    mapbox.CameraOptions(
    center: mapbox.Point(coordinates: mapbox.Position(centerLon, centerLat)),
    zoom: 12.0),
  );
    }
  }

  void _showMessage(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  GeoJsonFeature? _findFeatureByName(String query) {
    final q = query.toLowerCase();
    for (final f in _uvaFeatures) {
      final props = f.properties ?? {};
      final nameFields = [
        props['name']?.toString().toLowerCase(),
        props['building']?.toString().toLowerCase(),
        props['entrance']?.toString().toLowerCase(),
      ];
      for (final name in nameFields) {
        if (name != null && name.contains(q)) return f;
      }
    }
    return null;
  }


}
