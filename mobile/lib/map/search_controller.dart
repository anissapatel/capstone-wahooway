// lib/map/search_controller.dart
// ignore_for_file: avoid_print
//
// A lightweight search + routing engine for MapScreen.
// - Avoids name clash with Flutter's material SearchController by exporting AppSearchController.
// - Provides: suggestions, routeCoords, routeSteps, searchPlaces(), attach(), selectSuggestion().

import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;
import 'package:google_polyline_algorithm/google_polyline_algorithm.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'accessible_points.dart';
import 'alerts_controller.dart';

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
  AlertsController? _alertsController;

  final VoidCallback _onRouteChanged;
  bool _accessiblePointsLoaded = false;

  // Route style ids
  static const _srcId = 'route_source';
  static const _layerId = 'route_layer';
  
  /// Clear current route from state and from the map.
  Future<void> clearRoute() async {
    routeCoords = null;
     routeSteps = null;
     await _drawRouteOnMap(null); // removes layer/source
     _onRouteChanged();
 }

  void attach({
    required mapbox.MapboxMap map,
    required CurrentLocationGetter onNeedCurrentLocation,
    AlertsController? alertsController,
  }) {
    _map = map;
    _onNeedCurrentLocation = onNeedCurrentLocation;
    _alertsController = alertsController;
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

  /// Get user's routing preference from Firebase (defaults to 'wheelchair')
  Future<String> _getRoutingPreference() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return 'wheelchair';
      
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      
      if (snap.exists) {
        final data = snap.data()!;
        final preference = data['routingPreference'] as String?;
        return preference ?? 'wheelchair';
      }
    } catch (e) {
      print('⚠️ Error fetching routing preference: $e');
    }
    return 'wheelchair'; // Default to wheelchair
  }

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

    // Get user's routing preference
    final routingPreference = await _getRoutingPreference();
    print("🛣️ Using routing preference: $routingPreference");

    // Calculate route using OpenRouteService with user's preferred profile
    var routeResult = await _calculateRouteWithOpenRouteService(
      curLon, curLat, destLon, destLat, orsApiKey, routingPreference,
    );

    if (routeResult.$1 == null) {
      print("❌ Failed to calculate route with OpenRouteService.");
      return;
    }

    List<List<double>>? finalRoute = routeResult.$1;
    List<Map<String, dynamic>>? finalSteps = routeResult.$2;

    // Check if route passes near any non-elevator alerts and reroute using avoid_polygons
    if (finalRoute != null && _alertsController != null) {
      final nonElevatorAlerts = _alertsController!.getNonElevatorAlerts();
      
      if (nonElevatorAlerts.isNotEmpty) {
        print('🔍 Checking route against ${nonElevatorAlerts.length} non-elevator alerts...');
        
        // First, filter alerts to those within a buffer of the route (100m buffer)
        final routeBufferPolygon = _createRouteBufferPolygon(finalRoute, bufferMeters: 100.0);
        final alertsInRouteArea = <Map<String, dynamic>>[];
        
        for (final alert in nonElevatorAlerts) {
          final alertLat = (alert['lat'] as num?)?.toDouble();
          final alertLon = (alert['lon'] as num?)?.toDouble();
          
          if (alertLat != null && alertLon != null) {
            // Check if alert is within route buffer area
            if (_pointInPolygon(alertLon, alertLat, routeBufferPolygon)) {
              // Then check actual distance to route (10m threshold)
              final minDist = _minDistanceToRoute(alertLon, alertLat, finalRoute);
              if (minDist <= 10.0) { // 10 meters threshold - only avoid very close alerts
                alertsInRouteArea.add(alert);
                print('⚠️ Alert "${alert['title']}" is ${minDist.toStringAsFixed(1)}m from route');
              }
            }
          }
        }
        
        // If there are alerts near the route, reroute using avoid_polygons
        if (alertsInRouteArea.isNotEmpty) {
          print('🔄 Rerouting to avoid ${alertsInRouteArea.length} alert(s) using avoid_polygons...');
          
          // Try different buffer radii, starting small and increasing
          // This helps when a large buffer blocks all routes
          final bufferRadii = [5.0, 10.0, 15.0]; // Start with 5m, then 10m, then 15m
          bool rerouteSuccess = false;
          
          for (final radius in bufferRadii) {
            // Create buffer polygons around each alert
            final avoidPolygons = <List<List<double>>>[];
            bool startOrEndInsidePolygon = false;
            
            for (final alert in alertsInRouteArea) {
              final alertLat = (alert['lat'] as num?)?.toDouble();
              final alertLon = (alert['lon'] as num?)?.toDouble();
              if (alertLat != null && alertLon != null) {
                final bufferPoly = _createCircularBufferPolygon(
                  alertLon, alertLat,
                  radiusMeters: radius,
                  resolution: 8, // 8 points for a simple circle
                );
                if (bufferPoly.length >= 4) { // Need at least 4 points for a valid polygon
                  avoidPolygons.add(bufferPoly);
                  
                  // Check if start or end point is inside this polygon
                  if (_pointInPolygon(curLon, curLat, bufferPoly) ||
                      _pointInPolygon(destLon, destLat, bufferPoly)) {
                    startOrEndInsidePolygon = true;
                    print('⚠️ Start or end point is inside avoidance polygon, skipping this radius');
                    break;
                  }
                }
              }
            }
            
            if (startOrEndInsidePolygon) {
              continue; // Try next radius
            }
            
            if (avoidPolygons.isNotEmpty) {
              print('📦 Created ${avoidPolygons.length} avoidance polygon(s) with ${radius}m radius');
              
              // Reroute with avoid_polygons using user's routing preference
              final rerouteResult = await _calculateRouteWithAvoidPolygons(
                curLon, curLat, destLon, destLat, avoidPolygons, orsApiKey, routingPreference,
              );
              
              if (rerouteResult.$1 != null) {
                print('✅ Successfully rerouted to avoid alerts using ${radius}m buffer');
                finalRoute = rerouteResult.$1;
                finalSteps = rerouteResult.$2;
                rerouteSuccess = true;
                break; // Success, stop trying other radii
              } else {
                print('⚠️ Failed to reroute with ${radius}m buffer, trying next radius...');
              }
            }
          }
          
          if (!rerouteSuccess) {
            print('⚠️ Failed to reroute with avoid_polygons after trying all buffer sizes, using original route');
          }
        } else {
          print('✅ Route does not pass near any non-elevator alerts');
        }
      }
    }

    // Update state and draw route
    routeCoords = finalRoute;
    routeSteps = finalSteps;

    await _drawRouteOnMap(finalRoute);
    suggestions.clear();
    _onRouteChanged();
  }

  /// Calculate route using OpenRouteService with specified profile
  /// routingPreference: 'wheelchair', 'crutches', or 'normal'
  /// Returns route coordinates and steps
  Future<(List<List<double>>?, List<Map<String, dynamic>>?)> _calculateRouteWithOpenRouteService(
    double startLon, double startLat, double destLon, double destLat, String apiKey, String routingPreference,
  ) async {
    // Determine ORS endpoint and profile options based on routing preference
    String endpoint;
    Map<String, dynamic> requestBody;
    
    switch (routingPreference) {
      case 'crutches':
        // Use foot-walking with crutches-specific options
        // Note: foot-walking profile doesn't support profile_params restrictions,
        // so we just avoid steps and prefer shortest route
        endpoint = 'foot-walking';
        requestBody = {
          'coordinates': [
            [startLon, startLat],
            [destLon, destLat]
          ],
          'format': 'geojson',
          'instructions': true,
          'geometry': true,
          'preference': 'shortest', // Less distance is better for crutches users
          'options': {
            'avoid_features': ['steps'], // Avoid steps for crutches users
          }
        };
        print('🔄 Calling OpenRouteService crutches routing (foot-walking, avoiding steps)...');
        break;
        
      case 'normal':
        // Use standard foot-walking
        endpoint = 'foot-walking';
        requestBody = {
          'coordinates': [
            [startLon, startLat],
            [destLon, destLat]
          ],
          'format': 'geojson',
          'instructions': true,
          'geometry': true,
        };
        print('🔄 Calling OpenRouteService normal walking routing (foot-walking)...');
        break;
        
      case 'wheelchair':
      default:
        // Use wheelchair profile (default)
        endpoint = 'wheelchair';
        requestBody = {
          'coordinates': [
            [startLon, startLat],
            [destLon, destLat]
          ],
          'format': 'geojson',
          'instructions': true,
          'geometry': true,
        };
        print('🔄 Calling OpenRouteService wheelchair routing...');
        break;
    }

    final url = Uri.parse('https://api.openrouteservice.org/v2/directions/$endpoint');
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
                        (point[1]).toDouble(), // longitude
                        (point[0]).toDouble()  // latitude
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

  /// Calculate minimum distance from a point to any segment of the route (in meters)
  double _minDistanceToRoute(double lon, double lat, List<List<double>> route) {
    if (route.isEmpty) return double.infinity;
    
    double minDist = double.infinity;
    
    // Check distance to each route segment
    for (int i = 0; i < route.length - 1; i++) {
      final p1 = route[i];
      final p2 = route[i + 1];
      
      // Distance to segment using Haversine formula
      final dist = _pointToSegmentDistance(lon, lat, p1[0], p1[1], p2[0], p2[1]);
      if (dist < minDist) {
        minDist = dist;
      }
    }
    
    return minDist;
  }

  /// Calculate distance from point to line segment (in meters using Haversine)
  double _pointToSegmentDistance(double px, double py, double x1, double y1, double x2, double y2) {
    // Convert to meters for distance calculation
    // First, calculate the perpendicular distance in degrees
    final dx = x2 - x1;
    final dy = y2 - y1;
    
    if (dx == 0 && dy == 0) {
      // Segment is a point, just return distance to that point
      return _haversineDistance(px, py, x1, y1);
    }
    
    // Calculate t - the parameter for the closest point on the segment
    final t = ((px - x1) * dx + (py - y1) * dy) / (dx * dx + dy * dy);
    
    // Clamp t to [0, 1] to ensure point is on the segment
    final clampedT = t.clamp(0.0, 1.0);
    
    // Find the closest point on the segment
    final closestLon = x1 + clampedT * dx;
    final closestLat = y1 + clampedT * dy;
    
    // Return distance using Haversine formula
    return _haversineDistance(px, py, closestLon, closestLat);
  }

  /// Haversine distance formula (in meters)
  double _haversineDistance(double lon1, double lat1, double lon2, double lat2) {
    const R = 6371000; // Earth radius in meters
    final dLat = (lat2 - lat1) * math.pi / 180;
    final dLon = (lon2 - lon1) * math.pi / 180;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180) *
            math.cos(lat2 * math.pi / 180) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return R * c;
  }

  /// Calculate waypoints that route around alerts
  List<(double lon, double lat)> _calculateWaypointsAroundAlerts(
    double startLon, double startLat,
    double destLon, double destLat,
    List<List<double>> route,
    List<Map<String, dynamic>> alerts,
  ) {
    final waypoints = <(double lon, double lat)>[];
    waypoints.add((startLon, startLat));
    
    // For each alert, add waypoints that route around it
    // Sort alerts by distance from start
    final sortedAlerts = List<Map<String, dynamic>>.from(alerts);
    sortedAlerts.sort((a, b) {
      final aLat = (a['lat'] as num?)?.toDouble() ?? 0.0;
      final aLon = (a['lon'] as num?)?.toDouble() ?? 0.0;
      final bLat = (b['lat'] as num?)?.toDouble() ?? 0.0;
      final bLon = (b['lon'] as num?)?.toDouble() ?? 0.0;
      
      final distA = _haversineDistance(startLon, startLat, aLon, aLat);
      final distB = _haversineDistance(startLon, startLat, bLon, bLat);
      return distA.compareTo(distB);
    });
    
    // Add waypoints around each alert (offset by 50 meters perpendicular to route)
    for (final alert in sortedAlerts) {
      final alertLat = (alert['lat'] as num?)?.toDouble();
      final alertLon = (alert['lon'] as num?)?.toDouble();
      if (alertLat == null || alertLon == null) continue;
      
      // Calculate bearing from alert to destination
      final bearing = _bearing(alertLon, alertLat, destLon, destLat);
      
      // Offset 50 meters perpendicular to route (try both sides)
      final offsetMeters = 50.0;
      final offsetDegrees = offsetMeters / 111000.0; // approximate degrees
      
      // Try both sides of the alert
      final perpBearing1 = bearing + math.pi / 2;
      final perpBearing2 = bearing - math.pi / 2;
      
      // Calculate offset points
      final offset1Lat = alertLat + offsetDegrees * math.cos(perpBearing1);
      final offset1Lon = alertLon + offsetDegrees * math.sin(perpBearing1) / math.cos(alertLat * math.pi / 180);
      
      final offset2Lat = alertLat + offsetDegrees * math.cos(perpBearing2);
      final offset2Lon = alertLon + offsetDegrees * math.sin(perpBearing2) / math.cos(alertLat * math.pi / 180);
      
      // Choose the side closer to destination
      final dist1 = _haversineDistance(offset1Lon, offset1Lat, destLon, destLat);
      final dist2 = _haversineDistance(offset2Lon, offset2Lat, destLon, destLat);
      
      if (dist1 < dist2) {
        waypoints.add((offset1Lon, offset1Lat));
      } else {
        waypoints.add((offset2Lon, offset2Lat));
      }
    }
    
    waypoints.add((destLon, destLat));
    return waypoints;
  }

  /// Calculate bearing from point 1 to point 2 (in radians)
  double _bearing(double lon1, double lat1, double lon2, double lat2) {
    final dLon = (lon2 - lon1) * math.pi / 180;
    final lat1Rad = lat1 * math.pi / 180;
    final lat2Rad = lat2 * math.pi / 180;
    
    final y = math.sin(dLon) * math.cos(lat2Rad);
    final x = math.cos(lat1Rad) * math.sin(lat2Rad) - math.sin(lat1Rad) * math.cos(lat2Rad) * math.cos(dLon);
    
    return math.atan2(y, x);
  }

  /// Create a circular buffer polygon around a point (simple approximation)
  /// Returns polygon coordinates as [[lon, lat], ...]
  /// Polygon is wound counter-clockwise (exterior ring, following right-hand rule)
  List<List<double>> _createCircularBufferPolygon(
    double lon, double lat,
    {required double radiusMeters, int resolution = 8}
  ) {
    // Convert radius from meters to degrees (approximate)
    // 1 degree latitude ≈ 111km
    final radiusDegrees = radiusMeters / 111000.0;
    
    final polygon = <List<double>>[];
    
    // Create a circle using the specified resolution
    // Wound counter-clockwise (exterior ring should be counter-clockwise per right-hand rule)
    for (int i = 0; i < resolution; i++) {
      // Counter-clockwise: angle increases from 0 to 2π
      final angle = 2 * math.pi * i / resolution;
      // Adjust longitude by cosine of latitude for accurate distance
      final offsetLon = radiusDegrees * math.cos(angle) / math.cos(lat * math.pi / 180);
      final offsetLat = radiusDegrees * math.sin(angle);
      
      polygon.add([lon + offsetLon, lat + offsetLat]);
    }
    
    // Close the polygon by adding the first point again (required for GeoJSON)
    if (polygon.isNotEmpty) {
      polygon.add([polygon.first[0], polygon.first[1]]);
    }
    
    // Validate polygon has at least 4 points (3 + closing point)
    if (polygon.length < 4) {
      print('⚠️ Warning: Buffer polygon has only ${polygon.length} points, minimum is 4');
                }
    
    return polygon;
  }

  /// Create a buffer polygon around the route
  /// Returns polygon coordinates as [[lon, lat], ...]
  List<List<double>> _createRouteBufferPolygon(
    List<List<double>> route,
    {required double bufferMeters}
  ) {
    if (route.isEmpty) return [];
    
    // Simple approach: create a bounding box around the route with buffer
    double minLon = double.infinity;
    double maxLon = -double.infinity;
    double minLat = double.infinity;
    double maxLat = -double.infinity;
    
    for (final coord in route) {
      minLon = math.min(minLon, coord[0]);
      maxLon = math.max(maxLon, coord[0]);
      minLat = math.min(minLat, coord[1]);
      maxLat = math.max(maxLat, coord[1]);
    }
    
    // Add buffer (convert meters to degrees)
    final bufferDegrees = bufferMeters / 111000.0;
    final avgLat = (minLat + maxLat) / 2;
    
    minLon -= bufferDegrees / math.cos(avgLat * math.pi / 180);
    maxLon += bufferDegrees / math.cos(avgLat * math.pi / 180);
    minLat -= bufferDegrees;
    maxLat += bufferDegrees;
    
    // Return as rectangle polygon
    return [
      [minLon, minLat],
      [maxLon, minLat],
      [maxLon, maxLat],
      [minLon, maxLat],
      [minLon, minLat], // Close polygon
    ];
  }

  /// Check if a point is inside a polygon (using ray casting algorithm)
  bool _pointInPolygon(double lon, double lat, List<List<double>> polygon) {
    if (polygon.length < 3) return false;
    
    bool inside = false;
    for (int i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final xi = polygon[i][0];
      final yi = polygon[i][1];
      final xj = polygon[j][0];
      final yj = polygon[j][1];
      
      final intersect = ((yi > lat) != (yj > lat)) &&
          (lon < (xj - xi) * (lat - yi) / (yj - yi) + xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  /// Calculate route with avoid_polygons using OpenRouteService
  /// routingPreference: 'wheelchair', 'crutches', or 'normal'
  Future<(List<List<double>>?, List<Map<String, dynamic>>?)> _calculateRouteWithAvoidPolygons(
    double startLon, double startLat,
    double destLon, double destLat,
    List<List<List<double>>> avoidPolygons,
    String apiKey,
    String routingPreference,
  ) async {
    // Determine ORS endpoint and profile options based on routing preference
    String endpoint;
    Map<String, dynamic> baseOptions;
    
    switch (routingPreference) {
      case 'crutches':
        // Use foot-walking with crutches-specific options
        // Note: foot-walking profile doesn't support profile_params restrictions,
        // so we just avoid steps
        endpoint = 'foot-walking';
        baseOptions = {
          'avoid_features': ['steps'], // Avoid steps for crutches users
        };
        break;
        
      case 'normal':
        // Use standard foot-walking (no special restrictions)
        endpoint = 'foot-walking';
        baseOptions = {};
        break;
        
      case 'wheelchair':
      default:
        // Use wheelchair profile (default)
        endpoint = 'wheelchair';
        baseOptions = {};
        break;
    }
    
    final url = Uri.parse('https://api.openrouteservice.org/v2/directions/$endpoint');
    
    // Validate and fix polygons first
    final validPolygons = <List<List<double>>>[];
    for (int i = 0; i < avoidPolygons.length; i++) {
      final poly = List<List<double>>.from(avoidPolygons[i]); // Copy to avoid modifying original
      
      if (poly.length < 4) {
        print('⚠️ Warning: Polygon $i has only ${poly.length} points, skipping');
        continue;
      }
      
      // Check if polygon is closed (first and last points should match)
      final first = poly.first;
      final last = poly.last;
      if ((first[0] - last[0]).abs() > 0.0001 || (first[1] - last[1]).abs() > 0.0001) {
        print('⚠️ Warning: Polygon $i is not closed, closing it...');
        poly.add([first[0], first[1]]);
      }
      
      validPolygons.add(poly);
    }
    
    if (validPolygons.isEmpty) {
      print('⚠️ No valid polygons to avoid');
      return (null, null);
    }
    
    // Use validated polygons
    final finalPolygons = validPolygons;
    
    // Convert polygons to GeoJSON MultiPolygon format
    // MultiPolygon format: [[[[lon, lat], ...]]] where outer array is polygons, inner array is rings
    // Each polygon has at least one ring (exterior ring), and optionally interior rings (holes)
    final avoidPolygonsGeoJson = {
      'type': 'MultiPolygon',
      'coordinates': finalPolygons.map((poly) => [poly]).toList(), // Wrap each polygon in array (for rings)
    };
    
    print('🔍 MultiPolygon structure: ${finalPolygons.length} polygons');
    if (finalPolygons.isNotEmpty) {
      print('🔍 First polygon has ${finalPolygons.first.length} points');
      print('🔍 First point: ${finalPolygons.first.first}');
      print('🔍 Last point: ${finalPolygons.first.last}');
    }
    
    // Build request body with avoid_polygons and profile options
    final options = Map<String, dynamic>.from(baseOptions);
    options['avoid_polygons'] = avoidPolygonsGeoJson;
    
    final requestBody = {
      'coordinates': [[startLon, startLat], [destLon, destLat]],
      'format': 'geojson',
      'instructions': true,
      'geometry': true,
      'options': options,
    };
    
    // Add preference for crutches (shortest route)
    if (routingPreference == 'crutches') {
      requestBody['preference'] = 'shortest';
    }

    try {
      print('📤 Requesting route with avoid_polygons...');
      print('📦 Avoid polygons count: ${finalPolygons.length}');
      print('📍 Start: [$startLon, $startLat], End: [$destLon, $destLat]');
      
      // Debug: Print a sample of the GeoJSON structure (first few coordinates)
      if (finalPolygons.isNotEmpty && finalPolygons.first.isNotEmpty) {
        final sampleCoords = finalPolygons.first.take(3).toList();
        print('🔍 Sample polygon coordinates: $sampleCoords');
      }
      
      final resp = await http.post(
        url,
        headers: {
          'Authorization': apiKey.startsWith('Bearer ') ? apiKey : 'Bearer $apiKey',
          'Content-Type': 'application/json',
          'Accept': 'application/json, application/geo+json',
        },
        body: json.encode(requestBody),
      );

      print('📡 ORS avoid_polygons Response Status: ${resp.statusCode}');
      
      if (resp.statusCode == 200) {
        final data = json.decode(resp.body) as Map<String, dynamic>;
        
        Map<String, dynamic>? route;
        final routes = data['routes'] as List<dynamic>?;
        final features = data['features'] as List<dynamic>?;
        
        if (routes != null && routes.isNotEmpty) {
          route = routes.first as Map<String, dynamic>;
        } else if (features != null && features.isNotEmpty) {
          route = features.first as Map<String, dynamic>;
        } else if (data['type'] == 'Feature') {
          route = data;
        }
        
        if (route != null) {
          final geometryValue = route['geometry'];
          
          if (geometryValue != null) {
            List<List<double>>? routeCoords;
            
            if (geometryValue is Map<String, dynamic>) {
              // Geometry is GeoJSON format
              final geometry = geometryValue;
              final coordsList = (geometry['coordinates'] as List<dynamic>? ?? [])
                  .cast<List<dynamic>>();
              if (coordsList.isNotEmpty) {
                routeCoords = coordsList
                    .map((c) => [(c[0] as num).toDouble(), (c[1] as num).toDouble()])
                    .toList();
              }
            } else if (geometryValue is String) {
              // Geometry is encoded polyline (String)
              print('✅ Geometry is encoded polyline (String), decoding...');
              print('📍 Polyline length: ${geometryValue.length} characters');
              final decodedPolyline = decodePolyline(geometryValue);
              print('✅ Decoded ${decodedPolyline.length} coordinate points from polyline');
              if (decodedPolyline.isNotEmpty) {
                routeCoords = decodedPolyline
                    .map((point) => [
                          (point[1]).toDouble(),
                          (point[0]).toDouble()
                        ])
                    .toList();
              }
            }
            
            // Parse steps
            final properties = route['properties'] as Map<String, dynamic>?;
            final segments = properties?['segments'] as List<dynamic>? ?? [];
            final steps = <Map<String, dynamic>>[];
            
            for (final segmentData in segments) {
              final segment = segmentData as Map<String, dynamic>;
              final segmentSteps = (segment['steps'] as List<dynamic>? ?? []);
              for (final stepData in segmentSteps) {
                final step = stepData as Map<String, dynamic>;
                final instruction = step['instruction'] as String?;
                final distance = (step['distance'] as num?)?.toDouble() ?? 0.0;
                if (instruction != null && instruction.isNotEmpty) {
                  steps.add({'instruction': instruction, 'distance': distance});
                }
              }
            }
            
            print('✅ Successfully parsed rerouted route with ${routeCoords?.length ?? 0} points');
            return (routeCoords, steps.isNotEmpty ? steps : null);
          }
        }
      } else {
        // Non-200 response
        print('❌ ORS avoid_polygons request failed with status ${resp.statusCode}');
        print('Response body: ${resp.body}');
        try {
          final errorData = json.decode(resp.body) as Map<String, dynamic>?;
          if (errorData != null) {
            print('Error details: ${errorData['error'] ?? errorData}');
          }
        } catch (_) {}
      }
    } catch (e, stackTrace) {
      print('❌ Exception calculating route with avoid_polygons: $e');
      print('Stack trace: $stackTrace');
    }
    return (null, null);
  }

  Future<void> loadSavedRoute(List<List<double>> coords) async {
    routeCoords = coords;
    routeSteps = null; 
    await _drawRouteOnMap(coords);
    _onRouteChanged();
  }

  /// Compute a fresh route from the device's current location to [dest]
  /// where [dest] is a `[lon, lat]` pair. Uses the same ORS routing
  /// machinery as search suggestions. If routing fails this method
  /// leaves existing state untouched and returns.
  Future<void> loadRouteFromCurrentTo(List<double> dest) async {
    if (dest.length < 2) return;
    final loc = await _onNeedCurrentLocation();
    final curLat = loc.lat;
    final curLon = loc.lon;
    if (curLat == null || curLon == null) return;

    final orsApiKey = _orsApiKey();
    if (orsApiKey == null || orsApiKey.isEmpty) return;

    final routingPreference = await _getRoutingPreference();

    final routeResult = await _calculateRouteWithOpenRouteService(
      curLon, curLat, dest[0], dest[1], orsApiKey, routingPreference,
    );

    if (routeResult.$1 == null) return;

    routeCoords = routeResult.$1;
    routeSteps = routeResult.$2;
    await _drawRouteOnMap(routeCoords);
    suggestions.clear();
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
        // Color: orange for the "behind" path (user's traveled path)
        lineColor: 0xFFFFA500,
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
      await _map.setCamera(cam);
        } catch (_) {}
  }
}
