import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;
import 'package:geolocator/geolocator.dart' as geolocator;

// A small, self-contained widget that provides a "Start Route" button
// and a simple simulated turn-by-turn progression along a provided polyline.
//
// Usage:
// - Provide the route coordinates as a List<List<double>> where each inner
//   list is [lon, lat].
// - Provide a reference to the active `mapbox.MapboxMap` controller so the
//   navigator can move the camera and (optionally) place a marker to show
//   current simulated position.
//
// This intentionally keeps things simple and does not attempt to replace a
// full navigation SDK. It provides animated camera movement along the route,
// a Start/Stop button, and a small panel showing remaining distance and
// an ETA estimate.

class RouteNavigator extends StatefulWidget {
  final List<List<double>> routeCoords; // each entry: [lon, lat]
  final mapbox.MapboxMap? mapController;
  final List<Map<String, dynamic>>? steps; // optional step-by-step instructions
  final VoidCallback onEndRoute;
  // Optional callback provided by the parent to obtain the device's
  // current position. When supplied, arrival detection will require the
  // device to be within the configured threshold of the final route
  // coordinate before declaring arrival.
  final Future<geolocator.Position?> Function()? getCurrentPosition;
  // Notify parent when navigation starts or fully stops (cancel/arrival).
  final VoidCallback? onNavigationStarted;
  final VoidCallback? onNavigationStopped;

  const RouteNavigator({
    super.key,
    required this.routeCoords,
    this.mapController,
    this.steps,
    required this.onEndRoute,
    this.getCurrentPosition,
    this.onNavigationStarted,
    this.onNavigationStopped,
  });

  @override
  State<RouteNavigator> createState() => _RouteNavigatorState();
}

class _RouteNavigatorState extends State<RouteNavigator> {
  Timer? _tickTimer;
  int _index = 0; // index into routeCoords
  double _totalRouteMeters = 0.0; // total route distance
  double _distanceTraveled = 0.0; // actual distance traveled
  double _remainingMeters = 0.0;
  Duration _eta = Duration.zero;
  bool _navigating = false;
  String _status = 'Ready';
  geolocator.Position? _lastUserPosition; // track user position for real movement
  DateTime? _navigationStartTime; // track when navigation started
  // source/layer ids used for the navigator puck and remaining route
  static const _puckSourceId = 'navigator_puck_source';
  static const _puckLayerId = 'navigator_puck_layer';
  static const _remainingSrcId = 'remaining_route_source';
  static const _remainingLayerId = 'remaining_route_layer';
  static const _traveledSrcId = 'traveled_route_source';
  static const _traveledLayerId = 'traveled_route_layer';

  @override
  void initState() {
    super.initState();
    _computeTotals();
  }

  /// Check whether the device is within the arrival threshold of [destLon,destLat].
  /// If no getter was supplied by the parent, return true to preserve
  /// previous behavior.
  Future<bool> _checkArrival(double destLon, double destLat) async {
    final getter = widget.getCurrentPosition;
    if (getter == null) return true; // fallback: previous behavior
    try {
      final pos = await getter();
      if (pos == null) return false;
      final dist = _distMeters(destLon, destLat, pos.longitude, pos.latitude);
      return dist <= 10.0; // within 10 meters counts as arrived
    } catch (_) {
      return false;
    }
  }

  @override
  void didUpdateWidget(covariant RouteNavigator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.routeCoords != widget.routeCoords) {
      _reset();
      _computeTotals();
    }
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _removeNavigatorSourcesAndLayers();
    super.dispose();
  }

  void _reset() {
    _tickTimer?.cancel();
    _index = 0;
    _navigating = false;
    _status = 'Ready';
    _remainingMeters = 0.0;
    _eta = Duration.zero;
    _distanceTraveled = 0.0;
    _lastUserPosition = null;
    _navigationStartTime = null;
    setState(() {});
    _removeNavigatorSourcesAndLayers();
  }

  // Haversine distance in meters
  double _distMeters(double lon1, double lat1, double lon2, double lat2) {
    const r = 6371000.0; // earth radius meters
    final dLat = _degToRad(lat2 - lat1);
    final dLon = _degToRad(lon2 - lon1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_degToRad(lat1)) * math.cos(_degToRad(lat2)) *
            math.sin(dLon / 2) * math.sin(dLon / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return r * c;
  }

  double _degToRad(double d) => d * (math.pi / 180.0);

  void _computeTotals() {
    final coords = widget.routeCoords;
    double total = 0.0;
    for (var i = 0; i + 1 < coords.length; i++) {
      total += _distMeters(coords[i][0], coords[i][1], coords[i + 1][0], coords[i + 1][1]);
    }
    _totalRouteMeters = total;
    _remainingMeters = total;
    _eta = Duration.zero; // ETA will be calculated based on actual movement
    setState(() {});
  }

  void _updateProgressIndex() {
    final totalSegments = math.max(1, widget.routeCoords.length - 1);
    if (_totalRouteMeters <= 0) {
      _index = 0;
      return;
    }
    final progress = (_distanceTraveled / _totalRouteMeters).clamp(0.0, 1.0);
    final segIdx = (progress * totalSegments).floor();
    _index = segIdx.clamp(0, widget.routeCoords.length - 1);
  }

  Future<void> _moveCameraTo(double lon, double lat) async {
    try {
      if (widget.mapController == null) return;
      final opts = mapbox.CameraOptions(center: mapbox.Point(coordinates: mapbox.Position(lon, lat)), zoom: 18.5);
      await widget.mapController!.setCamera(opts);
    } catch (_) {}
  }

  void _startNavigation() {
    if (widget.routeCoords.length < 2) return;
    if (_navigating) return;
    _navigating = true;
    _status = 'Navigating';
    _distanceTraveled = 0.0;
    _navigationStartTime = DateTime.now();
    _lastUserPosition = null;
    widget.onNavigationStarted?.call();
    // tick every second to update based on actual user location
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    setState(() {});
  }

  void _stopNavigation({bool paused = false}) {
    _tickTimer?.cancel();
    _navigating = false;
    _status = paused ? 'Paused' : 'Stopped';
    if (!paused) widget.onNavigationStopped?.call();
    setState(() {});
  }

  void _endRouteImmediate() {
    _stopNavigation(paused: false);
    // Ensure navigator visuals (puck + remaining route) are removed
    _removeNavigatorSourcesAndLayers();
    widget.onEndRoute();
  }

  Future<void> _endRouteWithConfirm(BuildContext context) async {
    final shouldEnd = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Route'),
        content: const Text('Are you sure you want to cancel the route?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('No'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Yes'),
          ),
        ],
      ),
    );
    if (shouldEnd == true) {
      _endRouteImmediate();
    }
  }

  Future<void> _updateNavigatorVisuals() async {
    final mc = widget.mapController;
    if (mc == null) return;
    try {
      final idx = _index.clamp(0, widget.routeCoords.length - 1);
      final pos = widget.routeCoords[idx];

      final puckGeo = {
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'geometry': {'type': 'Point', 'coordinates': [pos[0], pos[1]]},
            'properties': {}
          }
        ]
      };

      final remainingCoords = widget.routeCoords.sublist(idx).map((c) => [c[0], c[1]]).toList();
      final remGeo = {
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'geometry': {'type': 'LineString', 'coordinates': remainingCoords},
            'properties': {}
          }
        ]
      };

      final traveledCoords = widget.routeCoords.sublist(0, idx + 1).map((c) => [c[0], c[1]]).toList();
      if (traveledCoords.length == 1 && widget.routeCoords.length > 1) {
        // Duplicate first point to keep LineString valid until movement occurs
        traveledCoords.add(widget.routeCoords[1]);
      }
      final travGeo = {
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'geometry': {'type': 'LineString', 'coordinates': traveledCoords},
            'properties': {}
          }
        ]
      };


      // Ensure puck layer exists. We create the layer once and then update
      // only the source data each tick to avoid visual flicker from
      // repeatedly removing/adding layers.
      try {
        if (await mc.style.styleLayerExists(_puckLayerId) != true) {
          // Add source then layer
          if (await mc.style.styleSourceExists(_puckSourceId) == true) {
            try { await mc.style.removeStyleSource(_puckSourceId); } catch (_) {}
          }
          await mc.style.addSource(mapbox.GeoJsonSource(id: _puckSourceId, data: jsonEncode(puckGeo)));
          await mc.style.addLayer(mapbox.CircleLayer(id: _puckLayerId, sourceId: _puckSourceId, circleRadius: 6.0, circleColor: 0xFF0000FF));
        } else {
          // Update source by removing and re-adding source only (keep layer)
          try {
            if (await mc.style.styleSourceExists(_puckSourceId) == true) {
              await mc.style.removeStyleSource(_puckSourceId);
            }
          } catch (_) {}
          await mc.style.addSource(mapbox.GeoJsonSource(id: _puckSourceId, data: jsonEncode(puckGeo)));
        }
      } catch (_) {}


      // Ensure remaining-route layer exists. Create layer once and then
      // update just the source data each tick to keep rendering stable.
      try {
        if (await mc.style.styleLayerExists(_remainingLayerId) != true) {
          if (await mc.style.styleSourceExists(_remainingSrcId) == true) {
            try { await mc.style.removeStyleSource(_remainingSrcId); } catch (_) {}
          }
          await mc.style.addSource(mapbox.GeoJsonSource(id: _remainingSrcId, data: jsonEncode(remGeo)));
          await mc.style.addLayer(mapbox.LineLayer(
            id: _remainingLayerId,
            sourceId: _remainingSrcId,
            lineColor: 0xFF007AFF,
            lineWidth: 5.0,
          ));
        } else {
          try {
            if (await mc.style.styleSourceExists(_remainingSrcId) == true) {
              await mc.style.removeStyleSource(_remainingSrcId);
            }
          } catch (_) {}
          await mc.style.addSource(mapbox.GeoJsonSource(id: _remainingSrcId, data: jsonEncode(remGeo)));
        }
      } catch (_) {}

      // Ensure traveled-route layer exists. Create layer once and then update source data.
      try {
        if (await mc.style.styleLayerExists(_traveledLayerId) != true) {
          if (await mc.style.styleSourceExists(_traveledSrcId) == true) {
            try { await mc.style.removeStyleSource(_traveledSrcId); } catch (_) {}
          }
          await mc.style.addSource(mapbox.GeoJsonSource(id: _traveledSrcId, data: jsonEncode(travGeo)));
          await mc.style.addLayer(mapbox.LineLayer(
            id: _traveledLayerId,
            sourceId: _traveledSrcId,
            lineColor: 0xFFFFA500, // orange for traveled path
            lineWidth: 4.0,
          ));
        } else {
          try {
            if (await mc.style.styleSourceExists(_traveledSrcId) == true) {
              await mc.style.removeStyleSource(_traveledSrcId);
            }
          } catch (_) {}
          await mc.style.addSource(mapbox.GeoJsonSource(id: _traveledSrcId, data: jsonEncode(travGeo)));
        }
      } catch (_) {}
    } catch (_) {}
  }

  Future<void> _removeNavigatorSourcesAndLayers() async {
    final mc = widget.mapController;
    if (mc == null) return;
    try {
      if (await mc.style.styleLayerExists(_puckLayerId) == true) {
        await mc.style.removeStyleLayer(_puckLayerId);
      }
    } catch (_) {}
    try {
      if (await mc.style.styleSourceExists(_puckSourceId) == true) {
        await mc.style.removeStyleSource(_puckSourceId);
      }
    } catch (_) {}
    try {
      if (await mc.style.styleLayerExists(_remainingLayerId) == true) {
        await mc.style.removeStyleLayer(_remainingLayerId);
      }
    } catch (_) {}
    try {
      if (await mc.style.styleSourceExists(_remainingSrcId) == true) {
        await mc.style.removeStyleSource(_remainingSrcId);
      }
    } catch (_) {}
    try {
      if (await mc.style.styleLayerExists(_traveledLayerId) == true) {
        await mc.style.removeStyleLayer(_traveledLayerId);
      }
    } catch (_) {}
    try {
      if (await mc.style.styleSourceExists(_traveledSrcId) == true) {
        await mc.style.removeStyleSource(_traveledSrcId);
      }
    } catch (_) {}
  }

  void _onTick() async {
    if (!mounted || !_navigating) return;
    
    final getter = widget.getCurrentPosition;
    if (getter == null) return; // Need location callback to function properly
    
    try {
      // Get current user position
      final currentPos = await getter();
      if (currentPos == null) return;
      
      final coords = widget.routeCoords;
      final destLon = coords.last[0];
      final destLat = coords.last[1];
      
      // Check arrival (within 10 meters of destination)
      final distToEnd = _distMeters(destLon, destLat, currentPos.longitude, currentPos.latitude);
      if (distToEnd <= 10.0) {
        _tickTimer?.cancel();
        _navigating = false;
        _status = 'Arrived';
        _remainingMeters = 0.0;
        _eta = Duration.zero;
        widget.onNavigationStopped?.call();
        setState(() {});
        return;
      }
      
      // Calculate distance traveled since last tick
      if (_lastUserPosition != null) {
        final distThisTick = _distMeters(
          _lastUserPosition!.longitude,
          _lastUserPosition!.latitude,
          currentPos.longitude,
          currentPos.latitude,
        );
        _distanceTraveled += distThisTick;
      }
      
      _lastUserPosition = currentPos;
      _remainingMeters = math.max(0.0, _totalRouteMeters - _distanceTraveled);
      
      // Calculate ETA based on actual speed
      if (_distanceTraveled > 0 && _navigationStartTime != null) {
        final elapsedSeconds = DateTime.now().difference(_navigationStartTime!).inSeconds;
        if (elapsedSeconds > 0) {
          final actualSpeedMetersPerSec = _distanceTraveled / elapsedSeconds;
          if (actualSpeedMetersPerSec > 0) {
            final etaSeconds = (_remainingMeters / actualSpeedMetersPerSec).round();
            _eta = Duration(seconds: etaSeconds);
          }
        }
      }
      
      _updateProgressIndex();
      setState(() {});
      await _updateNavigatorVisuals();
    } catch (_) {
      // Silently fail if location is unavailable
    }
  }

  String _formatMeters(double m) {
    if (m >= 1000) return '${(m / 1000).toStringAsFixed(1)} km';
    return '${m.round()} m';
  }

  String _formatEta(Duration d) {
    if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes.remainder(60)}m';
    if (d.inMinutes > 0) return '${d.inMinutes}m';
    return '${d.inSeconds}s';
  }

  @override
  Widget build(BuildContext context) {
    // determine a current step index (best-effort) by mapping progress along
    // the route coords to the provided steps list length.
    String currentInstruction = '';
    if ((widget.steps ?? []).isNotEmpty && widget.routeCoords.isNotEmpty) {
      final steps = widget.steps!;
      // Prefer steps that have startIndex/endIndex metadata.
      int found = -1;
      for (int i = 0; i < steps.length; i++) {
        final s = steps[i];
        final si = s['startIndex'] as int?;
        final ei = s['endIndex'] as int?;
        if (si != null && ei != null) {
          if (_index >= si && _index <= ei) {
            found = i;
            break;
          }
        }
      }
      if (found >= 0) {
        currentInstruction = (steps[found]['instruction'] as String?) ?? '';
      } else {
        // fallback: uniform mapping
        final totalSegments = math.max(1, widget.routeCoords.length - 1);
        final frac = _index / totalSegments;
        final stepIdx = (frac * steps.length).floor().clamp(0, steps.length - 1);
        currentInstruction = (steps[stepIdx]['instruction'] as String?) ?? '';
      }
    }
    if (_status == 'Arrived' || _remainingMeters <= 0.0) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 16.0),
          child: Center(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'You have arrived!',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: _endRouteImmediate,
                      child: const Text('Clear route'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }


    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.max,
            children: [
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: _navigating
                  ? () => _stopNavigation(paused: true)
                  : _startNavigation,
                icon: Icon(_navigating ? Icons.pause : Icons.play_arrow),
                label: Text(_navigating ? 'Pause' : 'Start route'),
              ),
              const SizedBox(width: 8),
              // Change button appearance and label based on navigation state
              _navigating
                  ? ElevatedButton(
                      onPressed: () => _endRouteWithConfirm(context),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      child: const Text('Cancel'),
                    )
                  : ElevatedButton(
                      onPressed: _endRouteImmediate,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                        minimumSize: const Size(48, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: const Text('X'),
                    ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_status, style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text('Remaining: ${_formatMeters(_remainingMeters)} • ETA: ${_formatEta(_eta)}'),
                    if (currentInstruction.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text('Next: $currentInstruction', style: const TextStyle(fontSize: 14)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ],
      ),
    );
  }
}
