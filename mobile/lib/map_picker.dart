import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;
import 'package:geolocator/geolocator.dart' as geolocator;
import 'theme_controller.dart';

// Mapbox style URLs (keep consistent with main map)
const _pickerLightStyle = 'mapbox://styles/mapbox/standard';
const _pickerDarkStyle = 'mapbox://styles/mapbox/dark-v10';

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

  Future<void> _onMapCreated(mapbox.MapboxMap controller) async {
    setState(() {
      _mapController = controller;
      _mapReady = true;
    });
    // Set initial style and listen for theme changes
    _updateMapStyle();
    ThemeController.instance.mode.addListener(_updateMapStyle);
  }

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
    // Default to the campus center so the picker shows a sensible area immediately
    _initialCam = mapbox.CameraOptions(
      center: mapbox.Point(coordinates: mapbox.Position(-78.51168591844747, 38.03302785156142)),
      zoom: 16.0,
    );

    _loadCurrentPosition();
  }

  Future<void> _loadCurrentPosition() async {
    // Fast path: try last known position first (usually immediate) so the picker
    // jumps to the user's recent location quickly if available.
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
            // instant jump to be as fast as possible
            await _mapController?.setCamera(_initialCam!);
          } catch (_) {}
        } else {
          if (mounted) setState(() {});
        }
      }
    } catch (_) {}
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
      // Use the found position as the initial camera so the MapWidget starts there
      _initialCam = mapbox.CameraOptions(
        center: mapbox.Point(coordinates: mapbox.Position(_initLon!, _initLat!)),
        zoom: 16.0,
      );
      // If the map is already created, move the camera instantly for fastest UX.
      if (_mapController != null) {
        try {
          await _mapController?.setCamera(_initialCam!);
        } catch (_) {}
      } else {
        if (mounted) setState(() {});
      }
    } catch (_) {}
  }

  // Previous, more complex headless camera polling implementation removed.
  // The simpler _selectCenter() implementation below is used instead.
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
          mapbox.MapWidget(
            styleUri: ThemeController.instance.mode.value == ThemeMode.dark ? _pickerDarkStyle : _pickerLightStyle,
            cameraOptions: _initialCam,
            onMapCreated: _onMapCreated,
          ),
          // crosshair
          Center(
             child: IgnorePointer(
              child: Transform.translate(
                // 👇 move the pin UP so the tip sits on the true center
                offset: Offset(0, -20),
                child: Icon(Icons.place, size: 40, color: Colors.redAccent),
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
        label: _isSelecting ? const SizedBox(height: 16, width: 100, child: Center(child: CircularProgressIndicator())) : const Text('Select this spot'),
        icon: _isSelecting ? const SizedBox.shrink() : const Icon(Icons.check),
      ),
    );
  }
}
