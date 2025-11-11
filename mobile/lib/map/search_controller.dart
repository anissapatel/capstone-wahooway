import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter/services.dart' show rootBundle;
import 'package:geojson/geojson.dart';
import 'package:http/http.dart' as http;
import 'package:geolocator/geolocator.dart' as geolocator;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import 'map_utils.dart';

/// Handles local+Mapbox search and draws the route on the map.
class PlacesSearchController {
  PlacesSearchController({
    required this.map,
    required this.loadToken,
    required this.getCurrentPosition,
    required this.showMessage,
    required this.onRouteChanged,
  });

  final mapbox.MapboxMap map;
  final String? Function() loadToken;
  final Future<geolocator.Position?> Function() getCurrentPosition;
  final void Function(String message) showMessage;
  final VoidCallback onRouteChanged;

  final List<Map<String, dynamic>> suggestions = [];
  List<List<double>>? currentRouteCoords;
  List<Map<String, dynamic>>? currentRouteSteps;

  List<GeoJsonFeature> _uvaFeatures = [];
  bool _datasetLoaded = false;

  Future<void> loadLocalDataset() async {
    try {
      final data =
          await rootBundle.loadString('assets/Engineering_Way_Buildings.geojson');
      final geo = GeoJson();
      await geo.parse(data, nameProperty: 'name');
      _uvaFeatures = geo.features;
      _datasetLoaded = true;
    } catch (e) {
      showMessage('Failed to load local dataset: $e');
    }
  }

  List<GeoJsonFeature> _findAllFeaturesByName(String query) {
    final q = query.toLowerCase();
    final matches = <GeoJsonFeature>[];
    for (final f in _uvaFeatures) {
      final props = f.properties ?? {};
      final name = props['name']?.toString().toLowerCase() ??
          props['entrance']?.toString().toLowerCase() ??
          props['building']?.toString().toLowerCase();
      if (name != null && name.contains(q)) matches.add(f);
    }
    return matches;
  }

  Future<void> searchPlaces(String query) async {
    suggestions.clear();
    if (query.trim().isEmpty) return;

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

          suggestions.add({
            'place_name': name,
            'text': name,
            'center': [point.longitude, point.latitude],
            'isLocal': true,
            'properties': feature.properties,
          });
        }
      }
    }

    final token = loadToken();
    if (token != null && token.isNotEmpty) {
      final url = Uri.parse(
          'https://api.mapbox.com/geocoding/v5/mapbox.places/${Uri.encodeComponent(query)}.json?access_token=$token&autocomplete=true&limit=5');
      try {
        final resp = await http.get(url);
        if (resp.statusCode == 200) {
          final data = json.decode(resp.body) as Map<String, dynamic>;
          final feats = (data['features'] as List<dynamic>?) ?? [];
          suggestions.addAll(
            feats.map((f) => {...(f as Map<String, dynamic>), 'isLocal': false}).toList(),
          );
        }
      } catch (e) {
        showMessage('Mapbox search error: $e');
      }
    }
  }

  Future<void> selectSuggestion(Map<String, dynamic> feature) async {
    final coords = (feature['center'] as List<dynamic>?)?.cast<num>();
    if (coords == null || coords.length < 2) return;
    final destLon = coords[0].toDouble();
    final destLat = coords[1].toDouble();

    final pos = await getCurrentPosition();
    if (pos == null) {
      showMessage('Current location not available');
      return;
    }

    final token = loadToken();
    if (token == null || token.isEmpty) {
      showMessage('Mapbox token not found');
      return;
    }

    final coordsStr = '${pos.longitude},${pos.latitude};$destLon,$destLat';
    final url = Uri.parse(
        'https://api.mapbox.com/directions/v5/mapbox/walking/$coordsStr?geometries=geojson&steps=true&access_token=$token');

    try {
      final resp = await http.get(url);
      if (resp.statusCode != 200) {
        showMessage('Directions request failed (${resp.statusCode})');
        return;
      }

      final data = json.decode(resp.body) as Map<String, dynamic>;
      final routes = (data['routes'] as List<dynamic>?) ?? [];
      if (routes.isEmpty) {
        showMessage('No routes found');
        return;
      }

      final route = routes[0] as Map<String, dynamic>;
      final geometry = route['geometry'] as Map<String, dynamic>?;
      final raw = (geometry?['coordinates'] as List<dynamic>?) ?? [];
      if (raw.isEmpty) {
        showMessage('No route geometry found');
        return;
      }

      final coordsList = raw
          .cast<List<dynamic>>()
          .map((c) => [(c[0] as num).toDouble(), (c[1] as num).toDouble()])
          .toList();

      currentRouteCoords = coordsList;

      // (Optional) steps parsing could go here; omitted for brevity

      await _drawRoute(coordsList);
      onRouteChanged();
      showMessage('Route found');
    } catch (e) {
      showMessage('Error fetching directions: $e');
    }
  }

  Future<void> _drawRoute(List<List<double>> coordsList) async {
    const srcId = 'route_source';
    const layerId = 'route_layer';

    // remove old
    try {
      if (await map.style.styleLayerExists(layerId) == true) {
        await map.style.removeStyleLayer(layerId);
      }
    } catch (_) {}
    try {
      if (await map.style.styleSourceExists(srcId) == true) {
        await map.style.removeStyleSource(srcId);
      }
    } catch (_) {}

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

    await map.style.addSource(
      mapbox.GeoJsonSource(id: srcId, data: json.encode(geojson)),
    );
    await map.style.addLayer(
      mapbox.LineLayer(
        id: layerId,
        sourceId: srcId,
        lineJoin: mapbox.LineJoin.ROUND,
        lineCap: mapbox.LineCap.ROUND,
        lineColor: 0xFFFF0000,
        lineWidth: 4.0,
      ),
    );

    await fitCameraToLine(map, coordsList);
  }
}
