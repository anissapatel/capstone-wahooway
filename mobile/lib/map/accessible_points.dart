// Loads and manages accessible building entrance points from GeoJSON
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kDebugMode, compute;

/// Parses GeoJSON features and extracts Point geometries with names.
/// This function runs in an isolate to avoid blocking the UI thread during large file parsing.
List<Map<String, dynamic>> _parseAccessiblePoints(String jsonString) {
  final data = json.decode(jsonString) as Map<String, dynamic>;
  final features = (data['features'] as List<dynamic>? ?? []);
  final out = <Map<String, dynamic>>[];
  for (final fRaw in features) {
    final feature = fRaw as Map<String, dynamic>;
    final geometry = feature['geometry'] as Map<String, dynamic>?;
    if (geometry?['type'] == 'Point') {
      final coords = geometry!['coordinates'] as List<dynamic>?;
      if (coords != null && coords.length >= 2) {
        final lon = (coords[0] as num).toDouble();
        final lat = (coords[1] as num).toDouble();
        final properties = feature['properties'] as Map<String, dynamic>?;
        final name = properties?['name'] as String?;
        if (name != null && name.isNotEmpty) {
          out.add({
            'name': name,
            'lon': lon,
            'lat': lat,
            'id': feature['id'],
            'properties': properties,
          });
        }
      }
    }
  }
  return out;
}

/// Represents a single accessible entrance point on campus with location and metadata.
class AccessiblePoint {
  final String name;
  final double lon;
  final double lat;
  final String? id;
  final Map<String, dynamic>? properties;

  AccessiblePoint({
    required this.name,
    required this.lon,
    required this.lat,
    this.id,
    this.properties,
  });

  /// Converts this accessible point to a Mapbox-compatible feature object
  /// for seamless integration with map search and routing features.
  Map<String, dynamic> toMapboxFeature() {
    return {
      'type': 'Feature',
      'id': id,
      'properties': {
        ...?properties,
        'name': name,
      },
      'geometry': {
        'type': 'Point',
        'coordinates': [lon, lat],
      },
      'center': [lon, lat],
      'place_name': name,
      'text': name,
      'place_type': ['poi'],
      'relevance': 1.0,
    };
  }
}

/// Manages the loading and searching of accessible entrance points.
/// Points are loaded once from the GeoJSON asset file and cached in memory.
class AccessiblePoints {
  static List<AccessiblePoint>? _points;
  static bool _loaded = false;

  /// Loads all accessible entrance points from the Engineering_Way_Buildings.geojson asset file.
  /// Uses a background isolate to avoid blocking the UI thread.
  /// Safe to call multiple times - only loads once.
  static Future<void> loadPoints() async {
    if (_loaded) return;

    try {
      final jsonString =
          await rootBundle.loadString('assets/Engineering_Way_Buildings.geojson');
      // Parse in an isolate to avoid blocking the UI thread
      final parsed = await compute(_parseAccessiblePoints, jsonString);

      _points = parsed.map((m) => AccessiblePoint(
            name: m['name'] as String,
            lon: (m['lon'] as num).toDouble(),
            lat: (m['lat'] as num).toDouble(),
            id: m['id'] as String?,
            properties: (m['properties'] as Map<String, dynamic>?) ,
          )).toList();

      _loaded = true;
    } catch (e) {
      if (kDebugMode) print('Error loading accessible points: $e');
      _points = [];
      _loaded = true;
    }
  }

  /// Returns all loaded accessible points.
  /// Throws [StateError] if [loadPoints] hasn't been called yet.
  static List<AccessiblePoint> getPoints() {
    if (!_loaded) {
      throw StateError('Accessible points not loaded. Call loadPoints() first.');
    }
    return _points ?? [];
  }

  /// Searches accessible points by name using case-insensitive partial matching.
  /// Results are sorted by relevance: exact matches first, then matches by word prefix,
  /// then by position in the name, and finally alphabetically.
  static List<AccessiblePoint> searchPoints(String query) {
    if (!_loaded || _points == null) {
      return [];
    }

    final queryLower = query.toLowerCase().trim();
    if (queryLower.isEmpty) {
      return [];
    }

    // Find all points that match the query (case-insensitive, partial match)
    final matches = _points!.where((point) {
      final nameLower = point.name.toLowerCase();
      // Check if query matches name directly
      if (nameLower.contains(queryLower)) {
        return true;
      }
      // Also check if any word in the name matches the query
      final nameWords = nameLower.split(RegExp(r'[\s-]+'));
      final queryWords = queryLower.split(RegExp(r'[\s-]+'));
      return queryWords.any((qWord) =>
          nameWords.any((nWord) => nWord.contains(qWord) || nWord.startsWith(qWord)));
    }).toList();

    // Sort results by relevance to show most relevant matches first
    matches.sort((a, b) {
      final aName = a.name.toLowerCase();
      final bName = b.name.toLowerCase();
      
      // Exact match gets highest priority
      if (aName == queryLower && bName != queryLower) return -1;
      if (aName != queryLower && bName == queryLower) return 1;
      
      // Starts with query gets second priority
      if (aName.startsWith(queryLower) && !bName.startsWith(queryLower)) return -1;
      if (!aName.startsWith(queryLower) && bName.startsWith(queryLower)) return 1;
      
      // Otherwise, sort by position of match in the name
      final aIndex = aName.indexOf(queryLower);
      final bIndex = bName.indexOf(queryLower);
      if (aIndex != bIndex) {
        return aIndex.compareTo(bIndex);
      }
      
      // Finally, sort alphabetically as tiebreaker
      return aName.compareTo(bName);
    });

    return matches;
  }

  /// Converts search results to Mapbox-compatible feature format for unified handling with Mapbox search results.
  static List<Map<String, dynamic>> searchAsMapboxFeatures(String query) {
    final points = searchPoints(query);
    return points.map((point) => point.toMapboxFeature()).toList();
  }
}

