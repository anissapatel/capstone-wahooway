// lib/map/route_avoidance.dart
//
// Utility for detecting route intersections with avoidance zones
// and calculating via points to route around obstacles.
//
// This implements the heuristic approach mentioned in the GitHub comment:
// - Check if route intersects avoidance LineStrings (with isValid: false)
// - If yes, calculate via points around obstacles
// - Recalculate route with via points

import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kDebugMode, compute;

/// Top-level parser for avoidance GeoJSON to run in an isolate via `compute()`.
List<Map<String, dynamic>> _parseAvoidanceZones(String jsonString) {
  final out = <Map<String, dynamic>>[];
  try {
    String trimmed = jsonString.trim();

    bool isFeatureCollection = trimmed.startsWith('{"type":"FeatureCollection') ||
        trimmed.startsWith('{\n  "features"') ||
        trimmed.startsWith('{\n "features"') ||
        (trimmed.startsWith('{') && trimmed.contains('"features"'));

    if (!isFeatureCollection && trimmed.contains('\n') && trimmed.split('\n').length > 1) {
      final lines = jsonString.split('\n').where((line) => line.trim().isNotEmpty).toList();
      for (final line in lines) {
        try {
          String cleanLine = line.trim();
          final citeIndex = cleanLine.indexOf(' [cite:');
          if (citeIndex >= 0) {
            cleanLine = cleanLine.substring(0, citeIndex);
          }
          final feature = json.decode(cleanLine) as Map<String, dynamic>;
          final geometry = feature['geometry'] as Map<String, dynamic>?;
          final properties = feature['properties'] as Map<String, dynamic>?;
          if (geometry?['type'] == 'LineString') {
            final coords = (geometry?['coordinates'] as List<dynamic>? ?? []).map((c) {
              final list = (c as List<dynamic>);
              return [(list[0] as num).toDouble(), (list[1] as num).toDouble()];
            }).toList();
            out.add({'coordinates': coords, 'id': feature['id'], 'properties': properties});
          }
        } catch (_) {
          continue;
        }
      }
    } else {
      final data = json.decode(jsonString) as Map<String, dynamic>;
      final features = (data['features'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
      for (final feature in features) {
        final geometry = feature['geometry'] as Map<String, dynamic>?;
        final properties = feature['properties'] as Map<String, dynamic>?;
        if (geometry?['type'] == 'LineString') {
          final coords = (geometry?['coordinates'] as List<dynamic>? ?? []).map((c) {
            final list = (c as List<dynamic>);
            return [(list[0] as num).toDouble(), (list[1] as num).toDouble()];
          }).toList();
          out.add({'coordinates': coords, 'id': feature['id'], 'properties': properties});
        }
      }
    }
  } catch (_) {
    // Return whatever we have on error
  }
  return out;
}

/// Represents a LineString from the avoidance zone GeoJSON
class AvoidanceLineString {
  final List<List<double>> coordinates; // [[lon, lat], ...]
  final String? id;
  final Map<String, dynamic>? properties;

  AvoidanceLineString({
    required this.coordinates,
    this.id,
    this.properties,
  });

  /// Check if this LineString is invalid (should be avoided)
  /// Returns false (invalid) if isValid is explicitly false (boolean or string "false")
  bool get isValid {
    final isValidValue = properties?['isValid'];
    // Check for boolean false
    if (isValidValue == false) return false;
    // Check for string "false"
    if (isValidValue == "false" || (isValidValue is String && isValidValue.toLowerCase() == "false")) {
      return false;
    }
    // Default to true (valid) if not explicitly false
    return true;
  }

  /// Get bounding box of LineString
  ({double minLon, double maxLon, double minLat, double maxLat}) getBoundingBox() {
    double minLon = double.infinity;
    double maxLon = -double.infinity;
    double minLat = double.infinity;
    double maxLat = -double.infinity;

    for (final coord in coordinates) {
      minLon = math.min(minLon, coord[0]);
      maxLon = math.max(maxLon, coord[0]);
      minLat = math.min(minLat, coord[1]);
      maxLat = math.max(maxLat, coord[1]);
    }

    return (minLon: minLon, maxLon: maxLon, minLat: minLat, maxLat: maxLat);
  }

  /// Calculate center point of LineString (midpoint)
  (double lon, double lat) getCenter() {
    if (coordinates.isEmpty) {
      throw StateError('LineString has no coordinates');
    }
    if (coordinates.length == 1) {
      return (coordinates[0][0], coordinates[0][1]);
    }
    
    // Calculate midpoint (average of all coordinates)
    double sumLon = 0;
    double sumLat = 0;
    for (final coord in coordinates) {
      sumLon += coord[0];
      sumLat += coord[1];
    }
    return (sumLon / coordinates.length, sumLat / coordinates.length);
  }

  /// Check if route intersects this LineString
  /// Checks both points inside LineString buffer AND line segment intersections
  bool intersectsRoute(List<List<double>> routeCoords, {double bufferMeters = 10.0}) {
    if (routeCoords.isEmpty || coordinates.isEmpty) return false;
    
    // Check if any route segment intersects this LineString
    for (int i = 0; i < routeCoords.length - 1; i++) {
      final p1 = routeCoords[i];
      final p2 = routeCoords[i + 1];
      
      // Check if this route segment intersects any segment of the LineString
      for (int j = 0; j < coordinates.length - 1; j++) {
        final lsP1 = coordinates[j];
        final lsP2 = coordinates[j + 1];
        
        if (_segmentsIntersect(
            p1[0], p1[1], p2[0], p2[1],
            lsP1[0], lsP1[1], lsP2[0], lsP2[1])) {
          return true;
        }
      }
    }
    
    // Also check if route passes close to LineString (within buffer)
    return _routePassesNearby(routeCoords, bufferMeters: bufferMeters);
  }

  /// Check if route passes nearby LineString (within a buffer distance)
  bool _routePassesNearby(List<List<double>> routeCoords, {double bufferMeters = 10.0}) {
    // Convert buffer from meters to approximate degrees
    final bufferDegrees = bufferMeters / 111000.0;
    final bbox = getBoundingBox();
    
    // Expand bounding box by buffer
    final expandedMinLon = bbox.minLon - bufferDegrees;
    final expandedMaxLon = bbox.maxLon + bufferDegrees;
    final expandedMinLat = bbox.minLat - bufferDegrees;
    final expandedMaxLat = bbox.maxLat + bufferDegrees;

    // Check if any route segment is near the LineString
    for (int i = 0; i < routeCoords.length - 1; i++) {
      final p1 = routeCoords[i];
      final p2 = routeCoords[i + 1];
      
      // Check if route segment is in expanded bounding box
      final segmentInBbox = (p1[0] >= expandedMinLon || p2[0] >= expandedMinLon) &&
          (p1[0] <= expandedMaxLon || p2[0] <= expandedMaxLon) &&
          (p1[1] >= expandedMinLat || p2[1] >= expandedMinLat) &&
          (p1[1] <= expandedMaxLat || p2[1] <= expandedMaxLat);
      
      if (segmentInBbox) {
        // Check distance from route segment to LineString
        for (int j = 0; j < coordinates.length - 1; j++) {
          final lsP1 = coordinates[j];
          final lsP2 = coordinates[j + 1];
          
          final dist = _segmentToSegmentDistance(
              p1[0], p1[1], p2[0], p2[1],
              lsP1[0], lsP1[1], lsP2[0], lsP2[1]);
          
          if (dist < bufferMeters) {
            return true;
          }
        }
      }
    }
    
    return false;
  }

  /// Check if two line segments intersect
  static bool _segmentsIntersect(
      double x1, double y1, double x2, double y2,
      double x3, double y3, double x4, double y4) {
    // Calculate direction vectors
    final d1 = (x4 - x3) * (y1 - y3) - (y4 - y3) * (x1 - x3);
    final d2 = (x4 - x3) * (y2 - y3) - (y4 - y3) * (x2 - x3);
    final d3 = (x2 - x1) * (y3 - y1) - (y2 - y1) * (x3 - x1);
    final d4 = (x2 - x1) * (y4 - y1) - (y2 - y1) * (x4 - x1);
    
    // Check if segments are on opposite sides
    if (((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
        ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))) {
      return true;
    }
    
    // Check if segments are collinear and overlapping
    if (d1 == 0 && _pointOnSegment(x1, y1, x3, y3, x4, y4)) return true;
    if (d2 == 0 && _pointOnSegment(x2, y2, x3, y3, x4, y4)) return true;
    if (d3 == 0 && _pointOnSegment(x3, y3, x1, y1, x2, y2)) return true;
    if (d4 == 0 && _pointOnSegment(x4, y4, x1, y1, x2, y2)) return true;
    
    return false;
  }

  /// Check if a point is on a line segment
  static bool _pointOnSegment(double px, double py, double x1, double y1, double x2, double y2) {
    return (px >= math.min(x1, x2) && px <= math.max(x1, x2) &&
            py >= math.min(y1, y2) && py <= math.max(y1, y2));
  }

  /// Calculate distance between two line segments
  static double _segmentToSegmentDistance(
      double x1, double y1, double x2, double y2,
      double x3, double y3, double x4, double y4) {
    // If segments intersect, distance is 0
    if (_segmentsIntersect(x1, y1, x2, y2, x3, y3, x4, y4)) {
      return 0.0;
    }
    
    // Otherwise, find minimum distance between endpoints and segments
    final dist1 = _pointToLineSegmentDistance(x1, y1, x3, y3, x4, y4);
    final dist2 = _pointToLineSegmentDistance(x2, y2, x3, y3, x4, y4);
    final dist3 = _pointToLineSegmentDistance(x3, y3, x1, y1, x2, y2);
    final dist4 = _pointToLineSegmentDistance(x4, y4, x1, y1, x2, y2);
    
    return math.min(math.min(dist1, dist2), math.min(dist3, dist4)) * 111000; // Convert to meters
  }

  /// Calculate distance from point to line segment
  static double _pointToLineSegmentDistance(
      double px, double py, double x1, double y1, double x2, double y2) {
    final dx = x2 - x1;
    final dy = y2 - y1;
    if (dx == 0 && dy == 0) {
      // Line segment is a point
      return math.sqrt((px - x1) * (px - x1) + (py - y1) * (py - y1));
    }

    final t = math.max(0, math.min(1, ((px - x1) * dx + (py - y1) * dy) / (dx * dx + dy * dy)));
    final projX = x1 + t * dx;
    final projY = y1 + t * dy;
    return math.sqrt((px - projX) * (px - projX) + (py - projY) * (py - projY));
  }
}

/// Represents a polygon from the avoidance zone GeoJSON (DEPRECATED - kept for backward compatibility)
class AvoidancePolygon {
  final List<List<double>> coordinates; // [[lon, lat], ...]
  final String? id;

  AvoidancePolygon({required this.coordinates, this.id});

  /// Check if a point is inside this polygon using ray casting algorithm
  bool containsPoint(double lon, double lat) {
    bool inside = false;
    for (int i = 0, j = coordinates.length - 1; i < coordinates.length; j = i++) {
      final xi = coordinates[i][0];
      final yi = coordinates[i][1];
      final xj = coordinates[j][0];
      final yj = coordinates[j][1];

      final intersect = ((yi > lat) != (yj > lat)) &&
          (lon < (xj - xi) * (lat - yi) / (yj - yi) + xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  /// Get bounding box of polygon
  ({double minLon, double maxLon, double minLat, double maxLat}) getBoundingBox() {
    double minLon = double.infinity;
    double maxLon = -double.infinity;
    double minLat = double.infinity;
    double maxLat = -double.infinity;

    for (final coord in coordinates) {
      minLon = math.min(minLon, coord[0]);
      maxLon = math.max(maxLon, coord[0]);
      minLat = math.min(minLat, coord[1]);
      maxLat = math.max(maxLat, coord[1]);
    }

    return (minLon: minLon, maxLon: maxLon, minLat: minLat, maxLat: maxLat);
  }

  /// Calculate center point of polygon
  (double lon, double lat) getCenter() {
    double sumLon = 0;
    double sumLat = 0;
    for (final coord in coordinates) {
      sumLon += coord[0];
      sumLat += coord[1];
    }
    return (sumLon / coordinates.length, sumLat / coordinates.length);
  }

  /// Check if route segment intersects polygon
  /// Checks both points inside polygon AND line segment intersections
  bool intersectsRoute(List<List<double>> routeCoords) {
    if (routeCoords.isEmpty) return false;
    
    // Check if any route point is inside polygon
    for (final coord in routeCoords) {
      if (containsPoint(coord[0], coord[1])) {
        return true;
      }
    }
    
    // Check if any route segment intersects polygon edges
    for (int i = 0; i < routeCoords.length - 1; i++) {
      final p1 = routeCoords[i];
      final p2 = routeCoords[i + 1];
      
      // Check if this route segment intersects any polygon edge
      for (int j = 0; j < coordinates.length; j++) {
        final polyP1 = coordinates[j];
        final polyP2 = coordinates[(j + 1) % coordinates.length];
        
        if (_segmentsIntersect(
            p1[0], p1[1], p2[0], p2[1],
            polyP1[0], polyP1[1], polyP2[0], polyP2[1])) {
          return true;
        }
      }
    }
    
    // Also check if route passes close to polygon (within buffer)
    return _routePassesNearby(routeCoords);
  }

  /// Check if two line segments intersect
  bool _segmentsIntersect(
      double x1, double y1, double x2, double y2,
      double x3, double y3, double x4, double y4) {
    // Calculate direction vectors
    final d1 = (x4 - x3) * (y1 - y3) - (y4 - y3) * (x1 - x3);
    final d2 = (x4 - x3) * (y2 - y3) - (y4 - y3) * (x2 - x3);
    final d3 = (x2 - x1) * (y3 - y1) - (y2 - y1) * (x3 - x1);
    final d4 = (x2 - x1) * (y4 - y1) - (y2 - y1) * (x4 - x1);
    
    // Check if segments are on opposite sides
    if (((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
        ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))) {
      return true;
    }
    
    // Check if segments are collinear and overlapping
    if (d1 == 0 && _pointOnSegment(x1, y1, x3, y3, x4, y4)) return true;
    if (d2 == 0 && _pointOnSegment(x2, y2, x3, y3, x4, y4)) return true;
    if (d3 == 0 && _pointOnSegment(x3, y3, x1, y1, x2, y2)) return true;
    if (d4 == 0 && _pointOnSegment(x4, y4, x1, y1, x2, y2)) return true;
    
    return false;
  }

  /// Check if a point is on a line segment
  bool _pointOnSegment(double px, double py, double x1, double y1, double x2, double y2) {
    return (px >= math.min(x1, x2) && px <= math.max(x1, x2) &&
            py >= math.min(y1, y2) && py <= math.max(y1, y2));
  }

  /// Check if route passes nearby polygon (within a buffer distance)
  bool _routePassesNearby(List<List<double>> routeCoords, {double bufferMeters = 10.0}) {
    // Increased buffer to 10 meters for better avoidance
    // Convert buffer from meters to approximate degrees
    // 1 degree latitude ≈ 111km, so buffer ≈ bufferMeters / 111000
    final bufferDegrees = bufferMeters / 111000.0;
    final bbox = getBoundingBox();
    
    // Expand bounding box by buffer
    final expandedMinLon = bbox.minLon - bufferDegrees;
    final expandedMaxLon = bbox.maxLon + bufferDegrees;
    final expandedMinLat = bbox.minLat - bufferDegrees;
    final expandedMaxLat = bbox.maxLat + bufferDegrees;

    // Check if any route point or segment is near the polygon
    for (int i = 0; i < routeCoords.length; i++) {
      final coord = routeCoords[i];
      
      // Check if point is in expanded bounding box
      if (coord[0] >= expandedMinLon &&
          coord[0] <= expandedMaxLon &&
          coord[1] >= expandedMinLat &&
          coord[1] <= expandedMaxLat) {
        // Check distance to polygon (point to polygon distance)
        if (_distanceToPolygon(coord[0], coord[1]) < bufferMeters) {
          return true;
        }
      }
      
      // Also check route segments for proximity to polygon
      if (i < routeCoords.length - 1) {
        final p1 = routeCoords[i];
        final p2 = routeCoords[i + 1];
        
        // Check if route segment is close to any polygon edge
        for (int j = 0; j < coordinates.length; j++) {
          final polyP1 = coordinates[j];
          final polyP2 = coordinates[(j + 1) % coordinates.length];
          
          // Calculate distance from route segment to polygon edge
          final dist = _segmentToSegmentDistance(
              p1[0], p1[1], p2[0], p2[1],
              polyP1[0], polyP1[1], polyP2[0], polyP2[1]);
          
          if (dist < bufferMeters) {
            return true;
          }
        }
      }
    }
    
    return false;
  }
  
  /// Calculate distance between two line segments
  double _segmentToSegmentDistance(
      double x1, double y1, double x2, double y2,
      double x3, double y3, double x4, double y4) {
    // If segments intersect, distance is 0
    if (_segmentsIntersect(x1, y1, x2, y2, x3, y3, x4, y4)) {
      return 0.0;
    }
    
    // Otherwise, find minimum distance between endpoints and segments
    final dist1 = _pointToLineSegmentDistance(x1, y1, x3, y3, x4, y4);
    final dist2 = _pointToLineSegmentDistance(x2, y2, x3, y3, x4, y4);
    final dist3 = _pointToLineSegmentDistance(x3, y3, x1, y1, x2, y2);
    final dist4 = _pointToLineSegmentDistance(x4, y4, x1, y1, x2, y2);
    
    return math.min(math.min(dist1, dist2), math.min(dist3, dist4)) * 111000; // Convert to meters
  }

  /// Calculate distance from point to polygon (minimum distance to any edge)
  double _distanceToPolygon(double lon, double lat) {
    double minDistance = double.infinity;
    for (int i = 0; i < coordinates.length; i++) {
      final p1 = coordinates[i];
      final p2 = coordinates[(i + 1) % coordinates.length];
      final dist = _pointToLineSegmentDistance(lon, lat, p1[0], p1[1], p2[0], p2[1]);
      minDistance = math.min(minDistance, dist);
    }
    return minDistance * 111000; // Convert to meters
  }

  /// Calculate distance from point to line segment
  double _pointToLineSegmentDistance(
      double px, double py, double x1, double y1, double x2, double y2) {
    final dx = x2 - x1;
    final dy = y2 - y1;
    if (dx == 0 && dy == 0) {
      // Line segment is a point
      return math.sqrt((px - x1) * (px - x1) + (py - y1) * (py - y1));
    }

    final t = math.max(0, math.min(1, ((px - x1) * dx + (py - y1) * dy) / (dx * dx + dy * dy)));
    final projX = x1 + t * dx;
    final projY = y1 + t * dy;
    return math.sqrt((px - projX) * (px - projX) + (py - projY) * (py - projY));
  }
}

/// Loads avoidance zones from GeoJSON file
class RouteAvoidance {
  static List<AvoidanceLineString>? _avoidanceLineStrings;
  static bool _loaded = false;

  /// Load avoidance zones from GeoJSON file
  /// Only loads LineStrings with isValid: false property
  static Future<void> loadAvoidanceZones() async {
    if (_loaded) return;

    try {
      final jsonString =
          await rootBundle.loadString('assets/Zone_Avoidance_Map.geojson');
      // Parse avoidance zones in an isolate to avoid blocking the UI
      final parsed = await compute(_parseAvoidanceZones, jsonString);
      _avoidanceLineStrings = parsed.map((m) {
        final coords = (m['coordinates'] as List<dynamic>).cast<List<double>>();
        return AvoidanceLineString(coordinates: coords, id: m['id'] as String?, properties: (m['properties'] as Map<String, dynamic>?));
      }).toList();
      
      _loaded = true;
      if (kDebugMode) print('Loaded ${_avoidanceLineStrings?.length ?? 0} invalid LineStrings (isValid: false)');
    } catch (e) {
      if (kDebugMode) print('Error loading avoidance zones: $e');
      _avoidanceLineStrings = [];
      _loaded = true;
    }
  }

  /// Process a GeoJSON feature and add LineStrings with isValid: false
  static void _processFeature(Map<String, dynamic> feature) {
    final geometry = feature['geometry'] as Map<String, dynamic>?;
    final properties = feature['properties'] as Map<String, dynamic>?;
    
    // Only process LineStrings
    if (geometry?['type'] == 'LineString') {
      // Check if isValid is false (can be boolean false, string "false", or missing/null)
      // Also check for excludeRouting: "true" as an alternative
      final isValid = properties?['isValid'];
      final excludeRouting = properties?['excludeRouting'];
      
      // Determine if this LineString should be avoided
      bool shouldAvoid = false;
      
      // Check if isValid is explicitly false (boolean false OR string "false")
      // Handle both boolean false and string "false"
      if (isValid == false || isValid == "false" || (isValid is String && isValid.toLowerCase() == "false")) {
        shouldAvoid = true;
      }
      // Also check if excludeRouting is "true" (string or boolean)
      else if (excludeRouting == "true" || excludeRouting == true || (excludeRouting is String && excludeRouting.toLowerCase() == "true")) {
        shouldAvoid = true;
      }
      // If isValid property doesn't exist but excludeRouting exists, use excludeRouting
      else if (isValid == null && excludeRouting != null) {
        shouldAvoid = (excludeRouting == "true" || excludeRouting == true || (excludeRouting is String && excludeRouting.toLowerCase() == "true"));
      }
      
      if (shouldAvoid) {
        final coords = geometry!['coordinates'] as List<dynamic>?;
        if (coords != null && coords.isNotEmpty) {
          // LineString coordinates: [[lon, lat], ...]
          final lineStringCoords = coords
              .map((c) => [
                    (c[0] as num).toDouble(),
                    (c[1] as num).toDouble()
                  ])
              .toList();
          
          final id = feature['id'] as String?;
          
          // Ensure properties has isValid: false for consistency
          final processedProperties = Map<String, dynamic>.from(properties ?? {});
          processedProperties['isValid'] = false;
          
          final lineString = AvoidanceLineString(
            coordinates: lineStringCoords,
            id: id,
            properties: processedProperties,
          );
          
          // Double-check isValid is false before adding
          if (!lineString.isValid) {
            _avoidanceLineStrings!.add(lineString);
            if (kDebugMode) print('✅ Loaded LineString with isValid: false (id: ${id ?? 'no id'}, coords: ${lineStringCoords.length})');
          } else {
            if (kDebugMode) print('⚠️ LineString was marked shouldAvoid but isValid check returned true');
          }
        }
      } else {
        // Debug: log LineStrings that are skipped
        if (kDebugMode) print('⏭️ Skipped LineString - isValid: $isValid, excludeRouting: $excludeRouting');
      }
    }
  }

  /// Get loaded avoidance LineStrings (only those with isValid: false)
  static List<AvoidanceLineString> getAvoidanceLineStrings() {
    if (!_loaded) {
      throw StateError('Avoidance zones not loaded. Call loadAvoidanceZones() first.');
    }
    return _avoidanceLineStrings ?? [];
  }

  /// Check if route intersects any avoidance LineStrings (with isValid: false)
  static List<AvoidanceLineString> findIntersectingLineStrings(
      List<List<double>> routeCoords) {
    if (!_loaded || _avoidanceLineStrings == null) {
      if (kDebugMode) print('⚠️ Avoidance zones not loaded yet');
      return [];
    }

    if (_avoidanceLineStrings!.isEmpty) {
      if (kDebugMode) print('⚠️ No avoidance LineStrings loaded');
      return [];
    }

    final intersecting = <AvoidanceLineString>[];
    for (final lineString in _avoidanceLineStrings!) {
      // Only check LineStrings that are invalid (isValid: false)
      if (!lineString.isValid) {
        final intersects = lineString.intersectsRoute(routeCoords);
        if (intersects) {
          if (kDebugMode) print('🔴 Route intersects LineString (id: ${lineString.id ?? 'no id'})');
          intersecting.add(lineString);
        }
      }
    }
    return intersecting;
  }

  /// Legacy method for backward compatibility (now redirects to LineStrings)
  static List<AvoidancePolygon> findIntersectingPolygons(
      List<List<double>> routeCoords) {
    // Convert LineStrings to polygons for backward compatibility
    // This is a workaround - ideally update callers to use findIntersectingLineStrings
    final intersecting = findIntersectingLineStrings(routeCoords);
    return intersecting.map((ls) {
      // Create a dummy polygon from LineString bounding box
      final bbox = ls.getBoundingBox();
      return AvoidancePolygon(
        coordinates: [
          [bbox.minLon, bbox.minLat],
          [bbox.maxLon, bbox.minLat],
          [bbox.maxLon, bbox.maxLat],
          [bbox.minLon, bbox.maxLat],
          [bbox.minLon, bbox.minLat],
        ],
        id: ls.id,
      );
    }).toList();
  }

  /// Calculate waypoints that route around obstacles entirely
  /// This routes around the obstacles by adding waypoints perpendicular to the route
  /// at distances that force Mapbox to go around the obstacle
  static List<(double lon, double lat)> calculateWaypointsAroundObstacles(
      double startLon, double startLat,
      double destLon, double destLat,
      List<List<double>> routeCoords,
      List<AvoidanceLineString> obstacles, {
      double offsetMeters = 50.0,
    }) {
    if (obstacles.isEmpty || routeCoords.length < 2) {
      return [(startLon, startLat), (destLon, destLat)];
    }

    final waypoints = <(double lon, double lat)>[];
    waypoints.add((startLon, startLat));

    // Calculate overall route direction
    final routeAngle = _bearing(startLon, startLat, destLon, destLat);
    final perpAngle = routeAngle + math.pi / 2;

    // For each obstacle, calculate waypoint that routes around it
    // Sort obstacles by distance from start
    final sortedObstacles = List<AvoidanceLineString>.from(obstacles);
    sortedObstacles.sort((a, b) {
      final centerA = a.getCenter();
      final centerB = b.getCenter();
      final distA = haversineDistance(startLon, startLat, centerA.$1, centerA.$2);
      final distB = haversineDistance(startLon, startLat, centerB.$1, centerB.$2);
      return distA.compareTo(distB);
    });

    for (final obstacle in sortedObstacles) {
      if (obstacle.isValid) continue;
      
      final center = obstacle.getCenter();
      final bbox = obstacle.getBoundingBox();
      
      // Calculate obstacle size
      final width = bbox.maxLon - bbox.minLon;
      final height = bbox.maxLat - bbox.minLat;
      final maxDim = math.max(width, height);
      
      // Calculate offset distance (obstacle size + buffer to ensure we route around it)
      final obstacleSizeMeters = maxDim * 111000.0; // Convert degrees to meters
      final totalOffsetMeters = offsetMeters + (obstacleSizeMeters / 2);
      final offsetDegrees = totalOffsetMeters / 111000.0;
      
        // (removed unused center-to-route distance and side calculations)
      
      // Create waypoint offset perpendicular to route
      final offsetLat = offsetDegrees * math.cos(perpAngle);
      final offsetLon = offsetDegrees * math.sin(perpAngle) / math.cos(center.$2 * math.pi / 180);
      
      // Try both sides, choose the one further from the obstacle and closer to destination
      final waypoint1Lon = center.$1 - offsetLon;
      final waypoint1Lat = center.$2 - offsetLat;
      final waypoint2Lon = center.$1 + offsetLon;
      final waypoint2Lat = center.$2 + offsetLat;
      
      // Check distances to obstacle (in meters)
      final dist1 = _distanceToLineString(waypoint1Lon, waypoint1Lat, obstacle);
      final dist2 = _distanceToLineString(waypoint2Lon, waypoint2Lat, obstacle);
      
      // Check which waypoint is closer to destination (in meters)
      final destDist1 = haversineDistance(waypoint1Lon, waypoint1Lat, destLon, destLat);
      final destDist2 = haversineDistance(waypoint2Lon, waypoint2Lat, destLon, destLat);
      
      // Choose waypoint: prefer one that's far enough from obstacle AND closer to destination
      // dist1 and dist2 are in meters, so compare directly to offsetMeters
      if (dist1 >= offsetMeters && dist2 >= offsetMeters) {
        // Both are far enough, choose one closer to destination
        if (destDist1 < destDist2) {
          waypoints.add((waypoint1Lon, waypoint1Lat));
        } else {
          waypoints.add((waypoint2Lon, waypoint2Lat));
        }
      } else if (dist1 >= offsetMeters) {
        waypoints.add((waypoint1Lon, waypoint1Lat));
      } else if (dist2 >= offsetMeters) {
        waypoints.add((waypoint2Lon, waypoint2Lat));
      } else {
        // Neither is far enough, use larger offset (double the offset)
        final largerOffset = offsetDegrees * 2;
        final largerOffsetLat = largerOffset * math.cos(perpAngle);
        final largerOffsetLon = largerOffset * math.sin(perpAngle) / math.cos(center.$2 * math.pi / 180);
        
        // Create waypoints with larger offset
        final largeWaypoint1Lon = center.$1 - largerOffsetLon;
        final largeWaypoint1Lat = center.$2 - largerOffsetLat;
        final largeWaypoint2Lon = center.$1 + largerOffsetLon;
        final largeWaypoint2Lat = center.$2 + largerOffsetLat;
        
        // Check distances with larger offset
        final largeDist1 = _distanceToLineString(largeWaypoint1Lon, largeWaypoint1Lat, obstacle);
        final largeDist2 = _distanceToLineString(largeWaypoint2Lon, largeWaypoint2Lat, obstacle);
        final largeDestDist1 = haversineDistance(largeWaypoint1Lon, largeWaypoint1Lat, destLon, destLat);
        final largeDestDist2 = haversineDistance(largeWaypoint2Lon, largeWaypoint2Lat, destLon, destLat);
        
        // Choose waypoint: prefer one that's far enough AND closer to destination
        if (largeDist1 >= offsetMeters && largeDist2 >= offsetMeters) {
          if (largeDestDist1 < largeDestDist2) {
            waypoints.add((largeWaypoint1Lon, largeWaypoint1Lat));
          } else {
            waypoints.add((largeWaypoint2Lon, largeWaypoint2Lat));
          }
        } else if (largeDist1 >= offsetMeters) {
          waypoints.add((largeWaypoint1Lon, largeWaypoint1Lat));
        } else if (largeDist2 >= offsetMeters) {
          waypoints.add((largeWaypoint2Lon, largeWaypoint2Lat));
        } else {
          // Still not far enough, use the one further from obstacle
          if (largeDist1 > largeDist2) {
            waypoints.add((largeWaypoint1Lon, largeWaypoint1Lat));
          } else {
            waypoints.add((largeWaypoint2Lon, largeWaypoint2Lat));
          }
        }
      }
    }

    waypoints.add((destLon, destLat));
    
    // Remove duplicate waypoints (if waypoints are too close together)
    // But ALWAYS preserve the first (start) and last (destination) waypoints
    final uniqueWaypoints = <(double lon, double lat)>[];
    for (int i = 0; i < waypoints.length; i++) {
      final wp = waypoints[i];
      final isFirst = i == 0;
      final isLast = i == waypoints.length - 1;
      
      if (isFirst || isLast) {
        // Always keep start and end points
        uniqueWaypoints.add(wp);
      } else if (uniqueWaypoints.isEmpty || 
          haversineDistance(uniqueWaypoints.last.$1, uniqueWaypoints.last.$2, wp.$1, wp.$2) > 15.0) {
        // Only add intermediate waypoints if they're far enough from the previous one
        uniqueWaypoints.add(wp);
      }
    }
    
    // Ensure start and end are still at the beginning and end
    if (uniqueWaypoints.isNotEmpty) {
      final first = uniqueWaypoints.first;
      final last = uniqueWaypoints.last;
      final startDist = haversineDistance(first.$1, first.$2, startLon, startLat);
      final endDist = haversineDistance(last.$1, last.$2, destLon, destLat);
      
      // If start/end were somehow removed or replaced, restore them
      if (startDist > 10.0) {
        uniqueWaypoints.insert(0, (startLon, startLat));
      }
      if (endDist > 10.0) {
        uniqueWaypoints.add((destLon, destLat));
      }
    }
    
    return uniqueWaypoints;
  }

  /// Calculate simple offset waypoints around intersection points
  /// This is a simpler approach: find where route intersects LineString,
  /// add waypoints offset perpendicular to the route at intersection points
  /// DEPRECATED: Use calculateWaypointsAroundObstacles instead
  static List<(double lon, double lat)> calculateOffsetWaypoints(
      List<List<double>> routeCoords,
      List<AvoidanceLineString> obstacles) {
    if (obstacles.isEmpty || routeCoords.length < 2) {
      return [(routeCoords.first[0], routeCoords.first[1]), 
              (routeCoords.last[0], routeCoords.last[1])];
    }

    final waypoints = <(double lon, double lat)>[];
    waypoints.add((routeCoords.first[0], routeCoords.first[1]));

    // Find all intersection points and add waypoints around them
    final intersections = <(double lon, double lat, int routeIdx)>[];
    
    for (final obstacle in obstacles) {
      if (obstacle.isValid) continue;
      
      // Find where route intersects this obstacle
      final intersection = _findIntersectionPoint(routeCoords, obstacle);
      if (intersection != null) {
        intersections.add(intersection);
      }
    }

    // Sort intersections by route index (order along route)
    intersections.sort((a, b) => a.$3.compareTo(b.$3));

    // Add waypoints for each intersection
    for (final intersection in intersections) {
      final (intersectionLon, intersectionLat, routeIdx) = intersection;
      
      // Get route segment that intersects
      if (routeIdx < routeCoords.length - 1) {
        final p1 = routeCoords[routeIdx];
        final p2 = routeCoords[routeIdx + 1];
        
        // Calculate direction of route segment
        final segmentAngle = _bearing(p1[0], p1[1], p2[0], p2[1]);
        
        // Calculate perpendicular direction (both sides)
        final perpAngle = segmentAngle + math.pi / 2;
        
        // Offset distance (25 meters from LineString for safety)
        const offsetMeters = 25.0;
        final offsetDegrees = offsetMeters / 111000.0;
        
        // Create waypoints on both sides
        final offsetLat = offsetDegrees * math.cos(perpAngle);
        final offsetLon = offsetDegrees * math.sin(perpAngle) / math.cos(intersectionLat * math.pi / 180);
        
        final waypoint1Lon = intersectionLon - offsetLon;
        final waypoint1Lat = intersectionLat - offsetLat;
        final waypoint2Lon = intersectionLon + offsetLon;
        final waypoint2Lat = intersectionLat + offsetLat;
        
        // Find which obstacle this intersection belongs to
        AvoidanceLineString? intersectingObstacle;
        for (final obstacle in obstacles) {
          if (!obstacle.isValid && _pointNearLineString(intersectionLon, intersectionLat, obstacle)) {
            intersectingObstacle = obstacle;
            break;
          }
        }
        
        // Choose the waypoint further from ALL obstacles
        if (intersectingObstacle != null) {
          final dist1 = _distanceToLineString(waypoint1Lon, waypoint1Lat, intersectingObstacle);
          final dist2 = _distanceToLineString(waypoint2Lon, waypoint2Lat, intersectingObstacle);
          
          // Use the waypoint further from the LineString
          if (dist1 >= offsetMeters && (dist1 > dist2 || dist2 < offsetMeters)) {
            waypoints.add((waypoint1Lon, waypoint1Lat));
          } else if (dist2 >= offsetMeters) {
            waypoints.add((waypoint2Lon, waypoint2Lat));
          } else {
            // If neither is far enough, use larger offset
            final largerOffset = offsetDegrees * 3;
            final largerOffsetLat = largerOffset * math.cos(perpAngle);
            final largerOffsetLon = largerOffset * math.sin(perpAngle) / math.cos(intersectionLat * math.pi / 180);
            
            // Try both sides with larger offset
            final largeWaypoint1Lon = intersectionLon - largerOffsetLon;
            final largeWaypoint1Lat = intersectionLat - largerOffsetLat;
            final largeWaypoint2Lon = intersectionLon + largerOffsetLon;
            final largeWaypoint2Lat = intersectionLat + largerOffsetLat;
            
            final largeDist1 = _distanceToLineString(largeWaypoint1Lon, largeWaypoint1Lat, intersectingObstacle);
            final largeDist2 = _distanceToLineString(largeWaypoint2Lon, largeWaypoint2Lat, intersectingObstacle);
            
            if (largeDist1 >= offsetMeters && (largeDist1 > largeDist2 || largeDist2 < offsetMeters)) {
              waypoints.add((largeWaypoint1Lon, largeWaypoint1Lat));
            } else if (largeDist2 >= offsetMeters) {
              waypoints.add((largeWaypoint2Lon, largeWaypoint2Lat));
            }
          }
        }
      }
    }

    waypoints.add((routeCoords.last[0], routeCoords.last[1]));
    
    // Remove duplicate waypoints (if waypoints are too close together)
    final uniqueWaypoints = <(double lon, double lat)>[];
    for (final wp in waypoints) {
      if (uniqueWaypoints.isEmpty || 
          haversineDistance(uniqueWaypoints.last.$1, uniqueWaypoints.last.$2, wp.$1, wp.$2) > 15.0) {
        uniqueWaypoints.add(wp);
      }
    }
    
    return uniqueWaypoints;
  }

  /// Check if a point is near a LineString (within a small threshold)
  static bool _pointNearLineString(double lon, double lat, AvoidanceLineString lineString) {
    final dist = _distanceToLineString(lon, lat, lineString);
    return dist < 0.0001; // Very close (about 10 meters)
  }

  /// Find where route intersects a LineString
  /// Returns (intersectionLon, intersectionLat, routeSegmentIndex) or null
  static (double lon, double lat, int routeIdx)? _findIntersectionPoint(
      List<List<double>> routeCoords,
      AvoidanceLineString lineString) {
    for (int i = 0; i < routeCoords.length - 1; i++) {
      final p1 = routeCoords[i];
      final p2 = routeCoords[i + 1];
      
      // Check if this route segment intersects LineString
      for (int j = 0; j < lineString.coordinates.length - 1; j++) {
        final lsP1 = lineString.coordinates[j];
        final lsP2 = lineString.coordinates[j + 1];
        
        final intersection = _segmentIntersectionPoint(
            p1[0], p1[1], p2[0], p2[1],
            lsP1[0], lsP1[1], lsP2[0], lsP2[1]);
        
        if (intersection != null) {
          final (lon, lat) = intersection;
          return (lon, lat, i);
        }
      }
    }
    return null;
  }

  /// Calculate intersection point of two line segments
  /// Returns (lon, lat) of intersection or null
  static (double lon, double lat)? _segmentIntersectionPoint(
      double x1, double y1, double x2, double y2,
      double x3, double y3, double x4, double y4) {
    final denom = (x1 - x2) * (y3 - y4) - (y1 - y2) * (x3 - x4);
    if (denom.abs() < 1e-10) return null; // Parallel lines
    
    final t = ((x1 - x3) * (y3 - y4) - (y1 - y3) * (x3 - x4)) / denom;
    final u = -((x1 - x2) * (y1 - y3) - (y1 - y2) * (x1 - x3)) / denom;
    
    if (t >= 0 && t <= 1 && u >= 0 && u <= 1) {
      // Segments intersect
      final lon = x1 + t * (x2 - x1);
      final lat = y1 + t * (y2 - y1);
      return (lon, lat);
    }
    
    return null;
  }

  /// Adjust route endpoints slightly to try different routes
  /// attempt: 1-8 for different combinations of start/end adjustments
  static ({double startLon, double startLat, double destLon, double destLat}) adjustRouteEndpoints(
      double startLon, double startLat, double destLon, double destLat,
      int attempt, {double offsetMeters = 30.0}) {
    final offsetDegrees = offsetMeters / 111000.0;
    
    double newStartLon = startLon;
    double newStartLat = startLat;
    double newDestLon = destLon;
    double newDestLat = destLat;
    
    // Adjust in different directions based on attempt
    // Try 8 different combinations: N, S, E, W for start, and N, S, E, W for end
    switch (attempt % 4) {
      case 1:
        // Adjust start point north
        newStartLat += offsetDegrees;
        break;
      case 2:
        // Adjust start point east
        newStartLon += offsetDegrees / math.cos(startLat * math.pi / 180);
        break;
      case 3:
        // Adjust start point south
        newStartLat -= offsetDegrees;
        break;
      case 0:
        // Adjust start point west
        newStartLon -= offsetDegrees / math.cos(startLat * math.pi / 180);
        break;
    }
    
    // Also adjust destination in different direction
    if (attempt > 4) {
      switch ((attempt - 1) % 4) {
        case 1:
          // Adjust destination point north
          newDestLat += offsetDegrees;
          break;
        case 2:
          // Adjust destination point east
          newDestLon += offsetDegrees / math.cos(destLat * math.pi / 180);
          break;
        case 3:
          // Adjust destination point south
          newDestLat -= offsetDegrees;
          break;
        case 0:
          // Adjust destination point west
          newDestLon -= offsetDegrees / math.cos(destLat * math.pi / 180);
          break;
      }
    }
    
    return (startLon: newStartLon, startLat: newStartLat, destLon: newDestLon, destLat: newDestLat);
  }

  /// Calculate bearing (direction) from point A to point B in radians
  static double _bearing(double lon1, double lat1, double lon2, double lat2) {
    final dLon = (lon2 - lon1) * math.pi / 180;
    final lat1Rad = lat1 * math.pi / 180;
    final lat2Rad = lat2 * math.pi / 180;
    
    final y = math.sin(dLon) * math.cos(lat2Rad);
    final x = math.cos(lat1Rad) * math.sin(lat2Rad) -
        math.sin(lat1Rad) * math.cos(lat2Rad) * math.cos(dLon);
    
    return math.atan2(y, x);
  }

  /// Calculate distance from a point to a line (not just a line segment)
  static double _pointToLineDistance(
      double px, double py, double x1, double y1, double x2, double y2) {
    final dx = x2 - x1;
    final dy = y2 - y1;
    
    if (dx == 0 && dy == 0) {
      // Line is a point
      return math.sqrt((px - x1) * (px - x1) + (py - y1) * (py - y1));
    }
    
    // Calculate distance from point to line using formula:
    // distance = |ax + by + c| / sqrt(a^2 + b^2)
    // For line through (x1, y1) and (x2, y2):
    // a = dy, b = -dx, c = dx * y1 - dy * x1
    final a = dy;
    final b = -dx;
    final c = dx * y1 - dy * x1;
    
    final numerator = (a * px + b * py + c).abs();
    final denominator = math.sqrt(a * a + b * b);
    
    return numerator / denominator;
  }

  /// Determine which side of a line a point is on
  /// Returns positive value if point is on one side, negative on the other, 0 if on the line
  static double _pointSideOfLine(
      double px, double py, double x1, double y1, double x2, double y2) {
    // Use cross product to determine side
    // (x2 - x1) * (py - y1) - (y2 - y1) * (px - x1)
    return (x2 - x1) * (py - y1) - (y2 - y1) * (px - x1);
  }

  /// Calculate Haversine distance between two points in meters
  /// Calculate distance between two points in meters (Haversine formula)
  /// Public accessor for use in search_controller
  static double haversineDistance(
      double lon1, double lat1, double lon2, double lat2) {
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

  /// Calculate distance from a point to a LineString in meters
  static double _distanceToLineString(
      double lon, double lat, AvoidanceLineString lineString) {
    if (lineString.coordinates.isEmpty) return double.infinity;
    if (lineString.coordinates.length == 1) {
      // LineString is a point
      return haversineDistance(
          lon, lat, lineString.coordinates[0][0], lineString.coordinates[0][1]);
    }
    
    // Find minimum distance to any segment of the LineString
    double minDistance = double.infinity;
    for (int i = 0; i < lineString.coordinates.length - 1; i++) {
      final p1 = lineString.coordinates[i];
      final p2 = lineString.coordinates[i + 1];
      
      // Calculate distance from point to line segment
      final dist = AvoidanceLineString._pointToLineSegmentDistance(
          lon, lat, p1[0], p1[1], p2[0], p2[1]);
      final distMeters = dist * 111000; // Convert to meters
      minDistance = math.min(minDistance, distMeters);
    }
    
    return minDistance;
  }
}

