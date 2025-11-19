import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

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

  const RouteNavigator({
    super.key,
    required this.routeCoords,
    this.mapController,
    this.steps,
    required this.onEndRoute,
  });

  @override
  State<RouteNavigator> createState() => _RouteNavigatorState();
}

class _RouteNavigatorState extends State<RouteNavigator> {
  Timer? _tickTimer;
  int _index = 0; // index into routeCoords
  final double _speedMetersPerSec = 10.0; // simulated travel speed (~36 km/h)
  double _remainingMeters = 0.0;
  Duration _eta = Duration.zero;
  bool _navigating = false;
  String _status = 'Ready';
  // source/layer ids used for the navigator puck and remaining route
  static const _puckSourceId = 'navigator_puck_source';
  static const _puckLayerId = 'navigator_puck_layer';
  static const _remainingSrcId = 'remaining_route_source';
  static const _remainingLayerId = 'remaining_route_layer';

  @override
  void initState() {
    super.initState();
    _computeTotals();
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
    _remainingMeters = total;
    if (_speedMetersPerSec > 0) {
      _eta = Duration(seconds: (total / _speedMetersPerSec).round());
    } else {
      _eta = Duration.zero;
    }
  setState(() {});
  }

  Future<void> _moveCameraTo(double lon, double lat) async {
    try {
      if (widget.mapController == null) return;
      final opts = mapbox.CameraOptions(center: mapbox.Point(coordinates: mapbox.Position(lon, lat)), zoom: 15.0);
      await widget.mapController!.setCamera(opts);
    } catch (_) {}
  }

  void _startNavigation() {
    if (widget.routeCoords.length < 2) return;
    if (_navigating) return;
    _navigating = true;
    _status = 'Navigating';
    // tick every second to advance along the polyline
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    setState(() {});
  }

  void _stopNavigation({bool paused = false}) {
  _tickTimer?.cancel();
  _navigating = false;
  _status = paused ? 'Paused' : 'Stopped';
  setState(() {});
}

  void _endRoute() {
    _stopNavigation(paused: false);
  //  _removeNavigatorSourcesAndLayers();
    widget.onEndRoute();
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

      // remove existing puck source/layer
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

      await mc.style.addSource(mapbox.GeoJsonSource(id: _puckSourceId, data: jsonEncode(puckGeo)));
      await mc.style.addLayer(mapbox.CircleLayer(id: _puckLayerId, sourceId: _puckSourceId, circleRadius: 6.0, circleColor: 0xFF0000FF));

      // remove existing remaining route source/layer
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

      await mc.style.addSource(mapbox.GeoJsonSource(id: _remainingSrcId, data: jsonEncode(remGeo)));
      await mc.style.addLayer(mapbox.LineLayer(id: _remainingLayerId, sourceId: _remainingSrcId, lineColor: 0xFF00AAFF, lineWidth: 5.0));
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
  }

  void _onTick() async {
    if (!mounted) return;
    final coords = widget.routeCoords;
    if (_index >= coords.length - 1) {
      _tickTimer?.cancel();
      _navigating = false;
      _status = 'Arrived';
      _remainingMeters = 0.0;
      _eta = Duration.zero;
      setState(() {});
      return;
    }


    // distance between current index and next point
    final cur = coords[_index];
    final nxt = coords[_index + 1];
    final segDist = _distMeters(cur[0], cur[1], nxt[0], nxt[1]);

    // move along the segment by speed
    final move = _speedMetersPerSec * 1.0; // meters per tick (1s)
    if (move >= segDist) {
    // advance index
      _index++;
      _remainingMeters = math.max(0.0, _remainingMeters - segDist);
      if (_index >= coords.length - 1) {
        await _moveCameraTo(nxt[0], nxt[1]);
        _tickTimer?.cancel();
        _navigating = false;
        _status = 'Arrived';
        _remainingMeters = 0.0;
        _eta = Duration.zero;
        setState(() {});
        return;
      }
    }

    else {
      // interpolate position
      final frac = move / segDist;
      final lon = cur[0] + (nxt[0] - cur[0]) * frac;
      final lat = cur[1] + (nxt[1] - cur[1]) * frac;
      _remainingMeters = math.max(0.0, _remainingMeters - move);
      await _moveCameraTo(lon, lat);
    }

    if (_speedMetersPerSec > 0) {
      _eta = Duration(seconds: (_remainingMeters / _speedMetersPerSec).round());
    }

    setState(() {});

    await _updateNavigatorVisuals();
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
      return const SafeArea(
        child: Padding(
          padding: EdgeInsets.only(bottom: 16.0),
          child: Center(
            child: Card(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Text(
                  'You have arrived!',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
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
              ElevatedButton(
                onPressed: _endRoute,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
               ),
                child: const Text('End'),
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
