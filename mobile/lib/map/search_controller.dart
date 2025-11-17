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
import 'package:google_polyline_algorithm/google_polyline_algorithm.dart';
import 'accessible_points.dart';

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
  bool _accessiblePointsLoaded = false;

  // Route style ids
  static const _srcId = 'route_source';
  static const _layerId = 'route_layer';

  void attach({
    required mapbox.MapboxMap map,
    required CurrentLocationGetter onNeedCurrentLocation,
  }) {
    _map = map;
    _onNeedCurrentLocation = onNeedCurrentLocation;
    // Load accessible points asynchronously
    _loadAccessiblePoints();
  }

  Future<void> _loadAccessiblePoints() async {
    if (_accessiblePointsLoaded) return;
    try {
      await AccessiblePoints.loadPoints();
      _accessiblePointsLoaded = true;
    } catch (e) {
      print('Warning: Failed to load accessible points: $e');
    }
  }

  String? _mapboxToken() => dotenv.env['MAPBOX_ACCESS_TOKEN'];
  String? _orsApiKey() => dotenv.env['ORS_API_KEY'];

  Future<void> searchPlaces(String query) async {
    suggestions.clear();
    routeCoords = null;
    routeSteps = null;

    final q = query.trim();
    if (q.isEmpty) {
      _onRouteChanged();
      return;
    }

    // Ensure accessible points are loaded
    if (!_accessiblePointsLoaded) {
      await _loadAccessiblePoints();
    }

    // Search local accessible points first (these are prioritized)
    final localResults = AccessiblePoints.searchAsMapboxFeatures(q);
    
    // Also search Mapbox for general places
    final token = _mapboxToken();
    final mapboxResults = <Map<String, dynamic>>[];
    
    if (token != null) {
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
          mapboxResults.addAll(feats);
        }
      } catch (_) {
        // ignore network errors
      }
    }

    // Combine results: local accessible points first, then Mapbox results
    // Limit total results to 5
    suggestions.addAll(localResults);
    
    // Add Mapbox results, but avoid duplicates (by name)
    final localNames = localResults
        .map((r) => (r['place_name'] ?? r['text'] ?? r['properties']?['name'] ?? '').toString().toLowerCase())
        .toSet();
    
    for (final result in mapboxResults) {
      final name = (result['place_name'] ?? result['text'] ?? '').toString().toLowerCase();
      if (name.isNotEmpty && !localNames.contains(name) && suggestions.length < 5) {
        suggestions.add(result);
      }
    }
    
    // Ensure we only return maximum 5 results
    if (suggestions.length > 5) {
      suggestions.removeRange(5, suggestions.length);
    }

    _onRouteChanged();
  }

  Future<void> selectSuggestion(Map<String, dynamic> feature) async {
    // Extract destination coordinates
    final center = (feature['center'] as List<dynamic>?)?.cast<num>();
    if (center == null || center.length < 2) return;

    final destLon = center[0].toDouble();
    final destLat = center[1].toDouble();

    // Get current location
    final loc = await _onNeedCurrentLocation();
    final curLat = loc.lat;
    final curLon = loc.lon;

    if (curLat == null || curLon == null) {
      print("⚠️ No current location available.");
      return;
    }

    // Get ORS API key
    final orsApiKey = _orsApiKey();
    if (orsApiKey == null || orsApiKey.isEmpty) {
      print("❌ No OpenRouteService API key found. Please add ORS_API_KEY to .env");
      return;
    }
    
    print("🔑 Using ORS API Key: ${orsApiKey.substring(0, orsApiKey.length > 10 ? 10 : orsApiKey.length)}...");

    // Calculate route using OpenRouteService wheelchair profile
    final routeResult = await _calculateRouteWithOpenRouteService(
      curLon, curLat, destLon, destLat, orsApiKey,
    );

    if (routeResult.$1 == null) {
      print("❌ Failed to calculate route with OpenRouteService.");
      return;
    }

    // Update state and draw route
    routeCoords = routeResult.$1;
    routeSteps = routeResult.$2;

    await _drawRouteOnMap(routeResult.$1);

    _onRouteChanged();
  }

  /// Calculate route using OpenRouteService wheelchair profile
  /// Returns route coordinates and steps
  Future<(List<List<double>>?, List<Map<String, dynamic>>?)> _calculateRouteWithOpenRouteService(
    double startLon, double startLat, double destLon, double destLat, String apiKey,
  ) async {
    final url = Uri.parse('https://api.openrouteservice.org/v2/directions/wheelchair');

    final requestBody = {
      'coordinates': [
        [startLon, startLat],
        [destLon, destLat]
      ],
      'format': 'geojson',
      'instructions': true,
      'geometry': true,
    };

    print('🔄 Calling OpenRouteService wheelchair routing...');
    print('📍 Start: ($startLat, $startLon)');
    print('📍 End: ($destLat, $destLon)');

    try {
      // OpenRouteService uses Authorization header with API key
      // Try with Bearer prefix first, fallback to direct key if needed
      final resp = await http.post(
        url,
        headers: {
          'Authorization': apiKey.startsWith('Bearer ') ? apiKey : 'Bearer $apiKey',
          'Content-Type': 'application/json',
          'Accept': 'application/json, application/geo+json',
        },
        body: json.encode(requestBody),
      );

      print('📡 ORS Response Status: ${resp.statusCode}');

      if (resp.statusCode == 200) {
        final data = json.decode(resp.body) as Map<String, dynamic>;
        print('📦 ORS Response keys: ${data.keys.toList()}');
        
        // ORS with format: 'geojson' returns a GeoJSON FeatureCollection
        // The structure is: { "type": "FeatureCollection", "features": [...] }
        Map<String, dynamic>? route;
        
        // Check for FeatureCollection format
        if (data['type'] == 'FeatureCollection') {
          final features = data['features'] as List<dynamic>?;
          if (features != null && features.isNotEmpty) {
            route = features.first as Map<String, dynamic>;
            print('✅ Found route in FeatureCollection (${features.length} features)');
          }
        } 
        // Check for direct Feature format
        else if (data['type'] == 'Feature') {
          route = data;
          print('✅ Found route as direct Feature');
        }
        // Fallback: check for routes array (standard format without geojson)
        else {
          final routes = data['routes'] as List<dynamic>?;
          if (routes != null && routes.isNotEmpty) {
            route = routes.first as Map<String, dynamic>;
            print('✅ Found route in routes array');
          }
        }
        
        if (route == null) {
          print('❌ No route found in response. Response structure: ${data.keys.toList()}');
          print('📄 Full response (first 500 chars): ${resp.body.substring(0, resp.body.length > 500 ? 500 : resp.body.length)}');
          return (null, null);
        }
        
        // Extract geometry - ORS can return it as either a String (polyline) or Map (GeoJSON)
        final geometryValue = route['geometry'];
        print('🔍 Geometry type: ${geometryValue.runtimeType}');
        print('🔍 Route keys: ${route.keys.toList()}');
        
        List<List<double>>? routeCoords;
        
        if (geometryValue is Map<String, dynamic>) {
          // GeoJSON format
          final geometry = geometryValue;
          print('✅ Found geometry as GeoJSON: ${geometry['type']}');
          
          // Extract coordinates from GeoJSON LineString
          final coordsList = (geometry['coordinates'] as List<dynamic>? ?? [])
              .cast<List<dynamic>>();

          if (coordsList.isNotEmpty) {
            // ORS returns coordinates as [lon, lat]
            routeCoords = coordsList
                .map((c) => [(c[0] as num).toDouble(), (c[1] as num).toDouble()])
                .toList();
            print('✅ Extracted ${routeCoords.length} coordinate points from GeoJSON');
          } else {
            print('⚠️ No coordinates found in GeoJSON geometry');
          }
        } else if (geometryValue is String) {
          // Encoded polyline format - decode it
          print('✅ Geometry is encoded polyline (String), decoding...');
          print('📍 Polyline length: ${geometryValue.length} characters');
          
          try {
            // Decode polyline string to list of [lat, lon] pairs
            // decodePolyline returns List<List<num>> where each pair is [latitude, longitude]
            final decodedPolyline = decodePolyline(geometryValue);
            
            if (decodedPolyline.isNotEmpty) {
              // Convert from [lat, lon] to [lon, lat] format for consistency
              routeCoords = decodedPolyline
                  .map((point) => [
                        (point[1] as num).toDouble(), // longitude
                        (point[0] as num).toDouble()  // latitude
                      ])
                  .toList();
              print('✅ Decoded ${routeCoords.length} coordinate points from polyline');
            } else {
              print('⚠️ Decoded polyline is empty');
            }
          } catch (e) {
            print('❌ Error decoding polyline: $e');
            return (null, null);
          }
        } else {
          print('❌ Geometry is neither String nor Map. Type: ${geometryValue.runtimeType}');
          return (null, null);
        }

        // Parse instructions/steps from properties
        final properties = route['properties'] as Map<String, dynamic>?;
        final steps = <Map<String, dynamic>>[];
        
        if (properties != null) {
          print('📋 Properties keys: ${properties.keys.toList()}');
          
          // Try to get segments from properties
          final segments = properties['segments'] as List<dynamic>?;
          if (segments != null && segments.isNotEmpty) {
            for (final segmentData in segments) {
              final segment = segmentData as Map<String, dynamic>;
              final segmentSteps = (segment['steps'] as List<dynamic>? ?? []);
              
              for (final stepData in segmentSteps) {
                final step = stepData as Map<String, dynamic>;
                final instruction = step['instruction'] as String?;
                final distance = (step['distance'] as num?)?.toDouble() ?? 0.0;
                
                if (instruction != null && instruction.isNotEmpty) {
                  steps.add({
                    'instruction': instruction,
                    'distance': distance,
                  });
                }
              }
            }
            print('✅ Extracted ${steps.length} navigation steps');
          } else {
            print('⚠️ No segments found in properties');
          }
        } else {
          print('⚠️ No properties found in route');
        }

        if (routeCoords != null && routeCoords.isNotEmpty) {
          print('✅ Successfully parsed route with ${routeCoords.length} points');
          return (routeCoords, steps.isNotEmpty ? steps : null);
        } else {
          print('❌ Route coordinates are empty');
          return (null, null);
        }
      } else {
        print('❌ OpenRouteService API error: ${resp.statusCode}');
        print('📄 Error response body: ${resp.body}');
      }
    } catch (e, stackTrace) {
      print('❌ Exception calculating route with OpenRouteService: $e');
      print('📍 Stack trace: $stackTrace');
    }
    return (null, null);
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
