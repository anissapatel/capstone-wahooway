// lib/map/search_controller.dart
//
// A lightweight search + routing engine for MapScreen.
// - Avoids name clash with Flutter's material SearchController by exporting AppSearchController.
// - Provides: suggestions, routeCoords, routeSteps, searchPlaces(), attach(), selectSuggestion().

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

typedef CurrentLocationGetter = Future<({double? lat, double? lon})> Function();

class AppSearchController {
  AppSearchController({required VoidCallback onRouteChanged})
      : _onRouteChanged = onRouteChanged;

  // ---- public state the MapScreen reads ----
  final List<Map<String, dynamic>> suggestions = [];
  List<List<double>>? routeCoords; // [[lon,lat], ...]
  List<Map<String, dynamic>>? routeSteps;

  // ---- internals ----
  late mapbox.MapboxMap _map;
  late CurrentLocationGetter _onNeedCurrentLocation;

  final VoidCallback _onRouteChanged;

  // Route style ids
  static const _srcId = 'route_source';
  static const _layerId = 'route_layer';

  void attach({
    required mapbox.MapboxMap map,
    required CurrentLocationGetter onNeedCurrentLocation,
  }) {
    _map = map;
    _onNeedCurrentLocation = onNeedCurrentLocation;
  }

  String? _mapboxToken() => dotenv.env['MAPBOX_ACCESS_TOKEN'];

  Future<void> searchPlaces(String query) async {
    suggestions.clear();
    routeCoords = null;
    routeSteps = null;

    final q = query.trim();
    if (q.isEmpty) {
      _onRouteChanged();
      return;
    }

    final token = _mapboxToken();
    if (token == null) {
      // Still update UI to clear any old list.
      _onRouteChanged();
      return;
    }

    final url = Uri.parse(
      'https://api.mapbox.com/geocoding/v5/mapbox.places/${Uri.encodeComponent(q)}.json'
      '?access_token=$token&autocomplete=true&limit=7',
    );

    try {
      final resp = await http.get(url);
      if (resp.statusCode == 200) {
        final data = json.decode(resp.body) as Map<String, dynamic>;
        final feats = (data['features'] as List<dynamic>? ?? [])
            .cast<Map<String, dynamic>>();
        suggestions.addAll(feats);
      }
    } catch (_) {
      // ignore network errors; suggestions stays empty
    }

    _onRouteChanged();
  }

  Future<void> selectSuggestion(Map<String, dynamic> feature) async {
    // Set search field text handled by caller; here we compute route and draw it
    final center = (feature['center'] as List<dynamic>?)?.cast<num>();
    if (center == null || center.length < 2) return;
    final destLon = center[0].toDouble();
    final destLat = center[1].toDouble();

    final loc = await _onNeedCurrentLocation();
    final curLat = loc.lat;
    final curLon = loc.lon;
    if (curLat == null || curLon == null) {
      // No current location; do nothing
      return;
    }

    final token = _mapboxToken();
    if (token == null) return;

    final coordsStr = '$curLon,$curLat;$destLon,$destLat';
    final url = Uri.parse(
      'https://api.mapbox.com/directions/v5/mapbox/walking/$coordsStr'
      '?geometries=geojson&steps=true&access_token=$token',
    );

    List<List<double>>? newRoute;
    List<Map<String, dynamic>>? steps;

    try {
      final resp = await http.get(url);
      if (resp.statusCode == 200) {
        final data = json.decode(resp.body) as Map<String, dynamic>;
        final routes = (data['routes'] as List<dynamic>? ?? []);
        if (routes.isNotEmpty) {
          final route = routes.first as Map<String, dynamic>;
          final geometry = route['geometry'] as Map<String, dynamic>?;
          final coordsList =
              (geometry?['coordinates'] as List<dynamic>? ?? [])
                  .cast<List<dynamic>>();

          if (coordsList.isNotEmpty) {
            newRoute = coordsList
                .map((c) => [(c[0] as num).toDouble(), (c[1] as num).toDouble()])
                .toList();

            // parse steps
            final legs = (route['legs'] as List<dynamic>? ?? []);
            final s = <Map<String, dynamic>>[];
            for (final l in legs) {
              final leg = l as Map<String, dynamic>;
              final rawSteps = (leg['steps'] as List<dynamic>? ?? []);
              for (final rs in rawSteps) {
                final step = rs as Map<String, dynamic>;
                final instr = (step['maneuver'] as Map<String, dynamic>?)?['instruction'] as String?;
                final dist = (step['distance'] as num?)?.toDouble() ?? 0.0;
                if (instr != null) {
                  s.add({'instruction': instr, 'distance': dist});
                }
              }
            }
            steps = s;
          }
        }
      }
    } catch (_) {
      // ignore, leave newRoute null
    }

    // Update state
    routeCoords = newRoute;
    routeSteps = steps;
    await _drawRouteOnMap(newRoute);

    _onRouteChanged();
  }

  Future<void> _drawRouteOnMap(List<List<double>>? coords) async {
    // Clear old
    try {
      if (await _map.style.styleLayerExists(_layerId) == true) {
        await _map.style.removeStyleLayer(_layerId);
      }
    } catch (_) {}
    try {
      if (await _map.style.styleSourceExists(_srcId) == true) {
        await _map.style.removeStyleSource(_srcId);
      }
    } catch (_) {}

    if (coords == null || coords.isEmpty) return;

    final geojson = {
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'geometry': {'type': 'LineString', 'coordinates': coords},
          'properties': {}
        }
      ]
    };

    await _map.style.addSource(
      mapbox.GeoJsonSource(id: _srcId, data: json.encode(geojson)),
    );
    await _map.style.addLayer(
      mapbox.LineLayer(
        id: _layerId,
        sourceId: _srcId,
        lineJoin: mapbox.LineJoin.ROUND,
        lineCap: mapbox.LineCap.ROUND,
        lineColor: 0xFFFF0000,
        lineWidth: 4.0,
      ),
    );

    // Fit camera
    final points = coords
        .map((p) => mapbox.Point(coordinates: mapbox.Position(p[0], p[1])))
        .toList();
    try {
      final cam = await _map.cameraForCoordinatesPadding(
        points,
        mapbox.CameraOptions(),
        mapbox.MbxEdgeInsets(top: 40, left: 40, bottom: 40, right: 40),
        null,
        null,
      );
      if (cam != null) {
        await _map.setCamera(cam);
      }
    } catch (_) {}
  }
}
