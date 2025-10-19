import 'package:flutter/material.dart';
import 'dart:async';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'login_page.dart';
import 'package:geolocator/geolocator.dart' as geolocator;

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

  MapboxMap? mapboxMapController;
  CameraOptions? _initialCameraOptions;
  StreamSubscription<geolocator.Position>? _positionStreamSub;

  @override
  void initState() {
    super.initState();
    _prepareInitialCamera();
  }

  @override
  void dispose() {
    _positionStreamSub?.cancel();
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
          MapWidget(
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
        ],
      ),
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

      _initialCameraOptions = CameraOptions(
        center: Point(coordinates: Position(pos.longitude, pos.latitude)),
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

  Future<void> _onMapCreated(MapboxMap controller) async {
    setState(() {
      mapboxMapController = controller;
    });

    // Show the user puck.
    await mapboxMapController?.location.updateSettings(
      LocationComponentSettings(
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
        _positionStreamSub = geolocator.Geolocator
            .getPositionStream(locationSettings: settings)
            .listen((pos) async {
          if (mapboxMapController == null) return;
          try {
            final cam = CameraOptions(
              center:
                  Point(coordinates: Position(pos.longitude, pos.latitude)),
              zoom: _initialCameraOptions?.zoom,
            );
            await mapboxMapController?.flyTo(
              cam,
              MapAnimationOptions(duration: 300, startDelay: 0),
            );
          } catch (_) {}
        });
      }
    } catch (_) {}
  }

  String? _loadTokenFromEnv() => dotenv.env['MAPBOX_ACCESS_TOKEN'];

  Future<void> _searchPlaces(String query) async {
    if (query.trim().isEmpty) {
      setState(() => _suggestions = []);
      return;
    }

    final token = _loadTokenFromEnv();
    if (token == null) return;

    final url = Uri.parse(
        'https://api.mapbox.com/geocoding/v5/mapbox.places/${Uri.encodeComponent(query)}.json?access_token=$token&autocomplete=true&limit=5');
    try {
      final resp = await http.get(url);
      if (resp.statusCode == 200) {
        final data = json.decode(resp.body) as Map<String, dynamic>;
        final features = (data['features'] as List<dynamic>?) ?? [];
        setState(() {
          _suggestions =
              features.map((f) => f as Map<String, dynamic>).toList();
        });
      }
    } catch (_) {}
  }

  Future<void> _onSearchSubmit(String query) async {
    if (_suggestions.isNotEmpty) {
      final first = _suggestions.first;
      setState(() {
        _suggestions = [];
        _searchController.text =
            first['place_name'] ?? first['text'] ?? '';
      });
      try {
        FocusScope.of(context).unfocus();
      } catch (_) {}
      await _selectSuggestion(first);
      return;
    }

    await _searchPlaces(query);
    if (!mounted) return;

    if (_suggestions.isNotEmpty) {
      final first = _suggestions.first;
      setState(() {
        _suggestions = [];
        _searchController.text =
            first['place_name'] ?? first['text'] ?? '';
      });
      try {
        FocusScope.of(context).unfocus();
      } catch (_) {}
      await _selectSuggestion(first);
      return;
    }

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
      } catch (_) {}
    }
    if (_currentLat == null || _currentLon == null) return;

    final coordsStr = '${_currentLon!},${_currentLat!};$destLon,$destLat';
    final token = _loadTokenFromEnv();
    if (token == null) return;

    final url = Uri.parse(
        'https://api.mapbox.com/directions/v5/mapbox/driving/$coordsStr?geometries=geojson&access_token=$token');
    try {
      final resp = await http.get(url);
      if (resp.statusCode == 200) {
        final data = json.decode(resp.body) as Map<String, dynamic>;
        final routes = (data['routes'] as List<dynamic>?) ?? [];
        if (routes.isNotEmpty) {
          final route = routes[0] as Map<String, dynamic>;
          final geometry = route['geometry'] as Map<String, dynamic>?;
          final coordsList =
              (geometry?['coordinates'] as List<dynamic>?) ?? [];
          if (coordsList.isEmpty) {
            _showMessage('No route geometry found');
            return;
          }
          await _drawRoute(coordsList.cast<List<dynamic>>());
        } else {
          _showMessage('No routes returned from Directions API');
        }
      } else {
        _showMessage('Directions request failed (${resp.statusCode})');
      }
    } catch (_) {}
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
      GeoJsonSource(id: srcId, data: json.encode(geojson)),
    );
    await mapboxMapController?.style.addLayer(
      LineLayer(
        id: layerId,
        sourceId: srcId,
        lineJoin: LineJoin.ROUND,
        lineCap: LineCap.ROUND,
        lineColor: 0xFFFF0000,
        lineWidth: 4.0,
      ),
    );

    final bbox = _computeBBoxFromCoordsList(coordsList);
    final centerLon = (bbox['minLon']! + bbox['maxLon']!) / 2;
    final centerLat = (bbox['minLat']! + bbox['maxLat']!) / 2;

    final points = coordsList
        .map((p) => Point(
            coordinates: Position(
                (p[0] as num).toDouble(), (p[1] as num).toDouble())))
        .toList();

    try {
      final cameraOptions = await mapboxMapController?.cameraForCoordinatesPadding(
        points,
        CameraOptions(),
        MbxEdgeInsets(top: 40, left: 40, bottom: 40, right: 40),
        null,
        null,
      );
      if (cameraOptions != null) {
        await mapboxMapController?.setCamera(cameraOptions);
      } else {
        await mapboxMapController?.setCamera(
          CameraOptions(
              center: Point(coordinates: Position(centerLon, centerLat)),
              zoom: 12.0),
        );
      }
    } catch (_) {
      await mapboxMapController?.setCamera(
        CameraOptions(
            center: Point(coordinates: Position(centerLon, centerLat)),
            zoom: 12.0),
      );
    }
  }

  void _showMessage(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }
}
