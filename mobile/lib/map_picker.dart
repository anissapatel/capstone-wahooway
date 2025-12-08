import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;
import 'package:geolocator/geolocator.dart' as geolocator;
import 'theme_controller.dart';

// Mapbox style URLs for light and dark modes
const _pickerLightStyle = 'mapbox://styles/mapbox/standard';
const _pickerDarkStyle = 'mapbox://styles/mapbox/dark-v10';

/// A map-based location picker that allows users to select a point on the map.
/// Returns the selected latitude and longitude as a Map when the user confirms.
class MapPickerPage extends StatefulWidget {
  const MapPickerPage({super.key});

  @override
  State<MapPickerPage> createState() => _MapPickerPageState();
}

class _MapPickerPageState extends State<MapPickerPage> {
  mapbox.MapboxMap? _mapController;
  bool _mapReady = false;
  double? _initLat;
  double? _initLon;
  mapbox.CameraOptions? _initialCam;
  bool _isSelecting = false;

  @override
  void dispose() {
    try {
      ThemeController.instance.mode.removeListener(_updateMapStyle);
    } catch (_) {}
    super.dispose();
  }

  /// Called when the map is created. Sets up the map and starts listening for theme changes.
  Future<void> _onMapCreated(mapbox.MapboxMap controller) async {
    setState(() {
      _mapController = controller;
      _mapReady = true;
    });
    _updateMapStyle();
    ThemeController.instance.mode.addListener(_updateMapStyle);
  }

  /// Updates the map style to match the current theme (light or dark mode).
  void _updateMapStyle() {
    if (_mapController == null) return;
    final isDark = ThemeController.instance.mode.value == ThemeMode.dark;
    final style = isDark ? _pickerDarkStyle : _pickerLightStyle;
    try {
      _mapController?.style.setStyleURI(style);
    } catch (e) {
      debugPrint('Failed to set picker style: $e');
    }
  }

  @override
  void initState() {
    super.initState();
    // Default to UVA campus center
    _initialCam = mapbox.CameraOptions(
      center: mapbox.Point(coordinates: mapbox.Position(-78.51168591844747, 38.03302785156142)),
      zoom: 16.0,
    );

    _loadCurrentPosition();
  }

  /// Loads the user's current location and moves the map camera there.
  /// First tries the last known position for speed, then requests current position.
  Future<void> _loadCurrentPosition() async {
    // Try last known position first for immediate feedback
    try {
      final last = await geolocator.Geolocator.getLastKnownPosition();
      if (last != null) {
        _initLat = last.latitude;
        _initLon = last.longitude;
        _initialCam = mapbox.CameraOptions(
          center: mapbox.Point(coordinates: mapbox.Position(_initLon!, _initLat!)),
          zoom: 16.0,
        );
        if (_mapController != null) {
          try {
            await _mapController?.setCamera(_initialCam!);
          } catch (_) {}
        } else {
          if (mounted) setState(() {});
        }
      }
    } catch (_) {}
    
    // Now try to get precise current position
    try {
      final serviceEnabled = await geolocator.Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return;
      
      var permission = await geolocator.Geolocator.checkPermission();
      if (permission == geolocator.LocationPermission.denied) {
        permission = await geolocator.Geolocator.requestPermission();
      }
      if (permission == geolocator.LocationPermission.denied || permission == geolocator.LocationPermission.deniedForever) {
        return;
      }
      
      final pos = await geolocator.Geolocator.getCurrentPosition(
          locationSettings: const geolocator.LocationSettings(accuracy: geolocator.LocationAccuracy.best));
      _initLat = pos.latitude;
      _initLon = pos.longitude;
      _initialCam = mapbox.CameraOptions(
        center: mapbox.Point(coordinates: mapbox.Position(_initLon!, _initLat!)),
        zoom: 16.0,
      );
      if (_mapController != null) {
        try {
          await _mapController?.setCamera(_initialCam!);
        } catch (_) {}
      } else {
        if (mounted) setState(() {});
      }
    } catch (_) {}
  }

  /// Reads the current center point of the map camera and returns it as lat/lon coordinates.
  Future<Map<String, double>?> _selectCenter() async {
    if (_mapController == null) return null;

    try {
      final cam = await _mapController!.getCameraState();
      final center = cam.center;

      final lat = center.coordinates.lat;
      final lon = center.coordinates.lng;

      return {
        'lat': lat.toDouble(),
        'lon': lon.toDouble(),
      };
    } catch (e) {
      debugPrint("Error getting center: $e");
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Pick location')),
      body: Stack(
        children: [
          // The map display
          mapbox.MapWidget(
            styleUri: ThemeController.instance.mode.value == ThemeMode.dark ? _pickerDarkStyle : _pickerLightStyle,
            cameraOptions: _initialCam,
            onMapCreated: _onMapCreated,
          ),
          // Crosshair overlay at center of screen
          Center(
             child: IgnorePointer(
              child: Transform.translate(
                offset: const Offset(0, -20),
                child: const Icon(Icons.place, size: 40, color: Colors.redAccent),
              ),
             ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: !_mapReady || _isSelecting
            ? null
            : () async {
                final messenger = ScaffoldMessenger.of(context);
                final navigator = Navigator.of(context);
                setState(() => _isSelecting = true);
                final picked = await _selectCenter();
                setState(() => _isSelecting = false);
                if (picked == null) {
                  if (!mounted) return;
                  messenger.showSnackBar(const SnackBar(content: Text('Could not read map center')));
                  return;
                }
                if (!mounted) return;
                navigator.pop(picked);
              },
        label: _isSelecting 
          ? const SizedBox(height: 16, width: 100, child: Center(child: CircularProgressIndicator())) 
          : const Text('Select this spot'),
        icon: _isSelecting ? const SizedBox.shrink() : const Icon(Icons.check),
      ),
    );
  }
}
