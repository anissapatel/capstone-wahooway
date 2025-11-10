import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;
import 'package:geolocator/geolocator.dart' as geolocator;
import 'theme_controller.dart';

// Mapbox style URLs (keep consistent with main map)
const _pickerLightStyle = 'mapbox://styles/mapbox/streets-v12';
const _pickerDarkStyle = 'mapbox://styles/mapbox/navigation-night-v1';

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

    // If we have an initial location, move the camera there.
    if (_initLat != null && _initLon != null) {
      try {
        await _mapController?.setCamera(
          mapbox.CameraOptions(
            // Note: Position expects (lon, lat)
            center: mapbox.Point(coordinates: mapbox.Position(_initLon!, _initLat!)),
            zoom: 16.0,
          ),
        );
      } catch (_) {}
    }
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
    _loadCurrentPosition();
  }

  Future<void> _loadCurrentPosition() async {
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
      final pos = await geolocator.Geolocator.getCurrentPosition(locationSettings: const geolocator.LocationSettings(accuracy: geolocator.LocationAccuracy.best));
      _initLat = pos.latitude;
      _initLon = pos.longitude;
      // if map already created, move camera
      if (_mapController != null) {
        try {
          await _mapController?.setCamera(
            mapbox.CameraOptions(
              center: mapbox.Point(coordinates: mapbox.Position(_initLon!, _initLat!)),
              zoom: 16.0,
            ),
          );
        } catch (_) {}
      }
    } catch (_) {}
  }

  // Future<Map<String, double>?> _selectCenter() async {
  //   // Try polling the camera state for a short duration until we get a valid center.
  //   const int maxAttempts = 15;
  //   const Duration delayBetween = Duration(milliseconds: 200);
  //   for (int attempt = 0; attempt < maxAttempts; attempt++) {
  //     try {
  //       final camState = await _mapController?.getCameraState();
  //       final center = camState?.center;
  //       if (center != null) {
  //         try {
  //           final dyn = center as dynamic;
  //           double? lat;
  //           double? lon;
  //           try {
  //             lat = (dyn.latitude ?? dyn.lat) as double?;
  //             lon = (dyn.longitude ?? dyn.lon) as double?;
  //           } catch (_) {}
  //           if (lat == null || lon == null) {
  //             try {
  //               final a0 = dyn[0];
  //               final a1 = dyn[1];
  //               if (a0 != null && a1 != null) {
  //                 final v0 = (a0 as num).toDouble();
  //                 final v1 = (a1 as num).toDouble();
  //                 if (v0.abs() > 90) {
  //                   lon = v0;
  //                   lat = v1;
  //                 } else {
  //                   lat = v0;
  //                   lon = v1;
  //                 }
  //               }
  //             } catch (_) {}
  //           }
  //           if (lat != null && lon != null) return {'lat': lat, 'lon': lon};
  //         } catch (_) {}
  //       }
  //     } catch (_) {}
  //     // wait a bit and retry
  //     await Future.delayed(delayBetween);
  //   }
  //   return null;
  // }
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
            onMapCreated: _onMapCreated,
          ),
          // crosshair
          const Center(
            child: Icon(Icons.place, size: 40, color: Colors.redAccent),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: !_mapReady || _isSelecting
            ? null
            : () async {
                setState(() => _isSelecting = true);
                final picked = await _selectCenter();
                setState(() => _isSelecting = false);
                if (picked == null) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not read map center')));
                  return;
                }
                if (!mounted) return;
                Navigator.of(context).pop(picked);
              },
        label: _isSelecting ? const SizedBox(height: 16, width: 100, child: Center(child: CircularProgressIndicator())) : const Text('Select this spot'),
        icon: _isSelecting ? const SizedBox.shrink() : const Icon(Icons.check),
      ),
    );
  }
}
