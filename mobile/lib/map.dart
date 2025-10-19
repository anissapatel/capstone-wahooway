import 'package:flutter/material.dart';
import 'dart:async';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'login_page.dart';
import 'package:geolocator/geolocator.dart' as geolocator;

class Map extends StatefulWidget {
  const Map({super.key});

  @override
  State<Map> createState() => _MapState();
}

class _MapState extends State<Map> {
  Future<void> _logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log out'),
        content: const Text('Are you sure you want to log out?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Log out')),
        ],
      ),
    );

    if (confirm != true) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('loggedIn', false);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const LoginPage()));
  }

  MapboxMap? mapboxMapController;
  CameraOptions? _initialCameraOptions;
  StreamSubscription<geolocator.Position>? _positionStreamSub;
  
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Map'),
        actions: [
          IconButton(
            tooltip: 'Log out',
            icon: const Icon(Icons.logout),
            onPressed: _logout,
          ),
        ],
      ),
      body: MapWidget(
        onMapCreated: _onMapCreated,
        cameraOptions: _initialCameraOptions,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _prepareInitialCamera();
  }

  @override
  void dispose() {
    _positionStreamSub?.cancel();
    super.dispose();
  }

  Future<void> _prepareInitialCamera() async {
    // Ensure location services are enabled on the device
    final serviceEnabled = await geolocator.Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      // Location services disabled; skip initial camera
      return;
    }

    // Check/request runtime permissions
    geolocator.LocationPermission permission = await geolocator.Geolocator.checkPermission();
    if (permission == geolocator.LocationPermission.denied) {
      permission = await geolocator.Geolocator.requestPermission();
    }
    if (permission == geolocator.LocationPermission.denied || permission == geolocator.LocationPermission.deniedForever) {
      // Permission not granted - skip initial camera
      return;
    }

    try {
      final pos = await geolocator.Geolocator.getCurrentPosition(desiredAccuracy: geolocator.LocationAccuracy.best);
      // The plugin expects CameraOptions with center as a Point object
      _initialCameraOptions = CameraOptions(
        center: Point(coordinates: Position(pos.longitude, pos.latitude)),
        zoom: 17.0,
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
      // ignore errors
    }
  }

  Future<void> _onMapCreated(MapboxMap controller) async {
    setState(() {
      mapboxMapController = controller;
    });

    // Enable the location puck.
    await mapboxMapController?.location.updateSettings(
      LocationComponentSettings(
        enabled: true,
        pulsingEnabled: true,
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

    // Start listening to location updates and follow the user when they move.
    try {
      geolocator.LocationPermission permission = await geolocator.Geolocator.checkPermission();
      if (permission == geolocator.LocationPermission.always || permission == geolocator.LocationPermission.whileInUse) {
        final settings = geolocator.LocationSettings(
          accuracy: geolocator.LocationAccuracy.best,
          distanceFilter: 3, // meters - minimum movement to trigger update
        );
        _positionStreamSub = geolocator.Geolocator.getPositionStream(locationSettings: settings).listen((pos) async {
          if (pos == null) return;
          if (mapboxMapController == null) return;
          try {
            final cam = CameraOptions(
              center: Point(coordinates: Position(pos.longitude, pos.latitude)),
              zoom: _initialCameraOptions?.zoom,
            );
            // Smoothly animate camera to the new location to avoid jumps while walking
            await mapboxMapController?.flyTo(
              cam,
              MapAnimationOptions(duration: 300, startDelay: 0),
            );
          } catch (e) {
            // ignore camera errors
          }
        });
      }
    } catch (e) {
      // ignore stream setup errors
    }
  }
}