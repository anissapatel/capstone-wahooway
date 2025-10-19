import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:geolocator/geolocator.dart' hide Position;

class Map extends StatefulWidget {
  const Map({super.key});

  @override
  State<Map> createState() => _MapState();
}

class _MapState extends State<Map> {

  MapboxMap? mapboxMapController;
  CameraOptions? _initialCameraOptions;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: MapWidget(
        onMapCreated: _onMapCreated,
        // If we have an initial camera (user location) use it, otherwise default
        cameraOptions: _initialCameraOptions,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _prepareInitialCamera();
  }

  Future<void> _prepareInitialCamera() async {
    // Ensure location services are enabled on the device
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      // Location services disabled; skip initial camera
      return;
    }

    // Check/request runtime permissions
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      // Permission not granted - skip initial camera
      return;
    }

    try {
      final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.best);
      // The plugin expects CameraOptions with center as a Point object
      _initialCameraOptions = CameraOptions(
        center: Point(coordinates: Position(pos.longitude, pos.latitude)),
        zoom: 14.0,
      );
      setState(() {});

      // If the map is already created, set the camera instantly to the user's location
      if (mapboxMapController != null && _initialCameraOptions != null) {
        try {
          await mapboxMapController!.setCamera(_initialCameraOptions!);
        } catch (e) {
          // ignore camera errors
        }
      }
    } catch (e) {
      // ignore errors - initial camera remains null
    }
  }

  Future<void> _onMapCreated(MapboxMap controller) async {
    setState(() {
      mapboxMapController = controller;
    });

    // At this point we've already requested permission in initState; enable the location puck.
    await mapboxMapController?.location.updateSettings(
      LocationComponentSettings(
        enabled: true,
      ),
    );

    // If we already have an initial camera (user location) set, immediately apply it now.
    if (_initialCameraOptions != null) {
      try {
        await mapboxMapController?.setCamera(_initialCameraOptions!);
      } catch (e) {
        // ignore camera errors
      }
    }
  }
}