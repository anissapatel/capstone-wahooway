import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart'; // for Timestamp
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:geolocator/geolocator.dart' as geolocator;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;
import 'package:shared_preferences/shared_preferences.dart';

import '../firebase_auth_service.dart';
import '../login_page.dart';
import '../profile_page.dart';
import '../alerts_page.dart';
import '../theme_controller.dart';
import '../widgets/taskbar.dart';
import '../widgets/wahoo_logo.dart';

import 'alerts_controller.dart';
import 'search_controller.dart';
import 'map_utils.dart';

class MapScreen extends StatefulWidget {
  final double? focusLat;
  final double? focusLon;
  final double? focusZoom;
  final String? focusToast;

  const MapScreen({
    super.key,
    this.focusLat,
    this.focusLon,
    this.focusZoom,
    this.focusToast,
  });

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final TextEditingController _searchController = TextEditingController();

  // Styles
  static const _lightStyleUrl = 'mapbox://styles/mapbox/streets-v12';
  static const _darkStyleUrl  = 'mapbox://styles/mapbox/navigation-night-v1';

  void _updateMapStyle() {
    if (mapboxMapController == null) return;
    final isDark = ThemeController.instance.mode.value == ThemeMode.dark;
    mapboxMapController?.style.setStyleURI(isDark ? _darkStyleUrl : _lightStyleUrl);
  }

  mapbox.MapboxMap? mapboxMapController;
  mapbox.CameraOptions? _initialCameraOptions;

  StreamSubscription<geolocator.Position>? _positionStreamSub;
  geolocator.Position? _latestPosition;
  Timer? _cameraDebounceTimer;
  bool _isAnimating = false;
  geolocator.Position? _pendingPosition;
  int _lastCameraUpdateMs = 0;
  static const int _minCameraIntervalMs = 250;

  double? _currentLat;
  double? _currentLon;

  // controllers
  AlertsController? _alerts;
  PlacesSearchController? _search;

  @override
  void initState() {
    super.initState();
    _prepareInitialCamera();
  }

  @override
  void dispose() {
    ThemeController.instance.mode.removeListener(_updateMapStyle);
    _positionStreamSub?.cancel();
    _cameraDebounceTimer?.cancel();
    _alerts?.dispose();
    super.dispose();
  }

  // UI ------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: SizedBox(
          height: 40,
          child: ValueListenableBuilder<ThemeMode>(
            valueListenable: ThemeController.instance.mode,
            builder: (_, mode, __) {
              final isDark = mode == ThemeMode.dark;
              return TextField(
                controller: _searchController,
                textInputAction: TextInputAction.search,
                style: TextStyle(color: isDark ? Colors.white : Colors.black),
                decoration: InputDecoration(
                  hintText: 'Search places',
                  hintStyle: TextStyle(color: isDark ? Colors.white70 : Colors.black45),
                  filled: true,
                  fillColor: isDark ? Colors.grey[850] : Colors.white,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  border: const OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(8)),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (v) => _search?.searchPlaces(v).then((_) => setState(() {})),
                onSubmitted: (v) async {
                  await _search?.searchPlaces(v);
                  if (_search?.suggestions.isNotEmpty == true) {
                    await _search?.selectSuggestion(_search!.suggestions.first);
                  } else {
                    _showMessage('No results for "$v"');
                  }
                  setState(() {});
                },
              );
            },
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Search',
            icon: const Icon(Icons.search),
            onPressed: () async {
              final v = _searchController.text;
              await _search?.searchPlaces(v);
              if (_search?.suggestions.isNotEmpty == true) {
                await _search?.selectSuggestion(_search!.suggestions.first);
              } else {
                _showMessage('No results for "$v"');
              }
              setState(() {});
            },
          ),
          ValueListenableBuilder<ThemeMode>(
            valueListenable: ThemeController.instance.mode,
            builder: (context, mode, child) {
              return IconButton(
                tooltip: 'Toggle theme',
                icon: Icon(mode == ThemeMode.dark ? Icons.light_mode : Icons.dark_mode),
                onPressed: () => ThemeController.instance.toggle(),
              );
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          mapbox.MapWidget(
            onMapCreated: _onMapCreated,
            cameraOptions: _initialCameraOptions,
          ),
          if (_search?.suggestions.isNotEmpty == true)
            Positioned(
              top: kToolbarHeight + 8,
              left: 8,
              right: 8,
              child: Card(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _search!.suggestions.length,
                  itemBuilder: (_, i) {
                    final f = _search!.suggestions[i];
                    final name = f['place_name'] ?? f['text'] ?? '';
                    return ListTile(
                      title: Text(name),
                      onTap: () async {
                        _searchController.text = name;
                        _search!.suggestions.clear();
                        setState(() {});
                        await _search!.selectSuggestion(f);
                      },
                    );
                  },
                ),
              ),
            ),
          Positioned(
            top: 16,
            right: 16,
            child: WahooLogo(opacity: 0.6),
          ),
        ],
      ),
      bottomNavigationBar: Taskbar(currentIndex: 1, onTap: (idx) async {
        if (idx == 1) return;
        if (idx == 0) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const ProfilePage()),
          );
        } else if (idx == 2) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const AlertsPage()),
          );
        }
      }),
    );
  }

  // Auth/logout ---------------------------------------------------------------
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

    await FirebaseAuthService.signOut();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('loggedIn', false);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const LoginPage()));
  }

  // Map setup -----------------------------------------------------------------
  Future<void> _prepareInitialCamera() async {
    final serviceEnabled = await geolocator.Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return;

    var permission = await geolocator.Geolocator.checkPermission();
    if (permission == geolocator.LocationPermission.denied) {
      permission = await geolocator.Geolocator.requestPermission();
    }
    if (permission == geolocator.LocationPermission.denied ||
        permission == geolocator.LocationPermission.deniedForever) {
      return;
    }

    try {
      final pos = await geolocator.Geolocator.getCurrentPosition(
        locationSettings: const geolocator.LocationSettings(accuracy: geolocator.LocationAccuracy.best),
      );
      _currentLat = pos.latitude;
      _currentLon = pos.longitude;

      _initialCameraOptions = mapbox.CameraOptions(
        center: mapbox.Point(coordinates: mapbox.Position(pos.longitude, pos.latitude)),
        zoom: 17.0,
      );
      setState(() {});
    } catch (_) {}
  }

  Future<geolocator.Position?> _getCurrentPosition() async {
    try {
      final pos = await geolocator.Geolocator.getCurrentPosition(
        locationSettings: const geolocator.LocationSettings(accuracy: geolocator.LocationAccuracy.best),
      );
      _currentLat = pos.latitude;
      _currentLon = pos.longitude;
      return pos;
    } catch (_) {
      return null;
    }
  }

  String? _loadTokenFromEnv() => dotenv.env['MAPBOX_ACCESS_TOKEN'];

  Future<void> _onMapCreated(mapbox.MapboxMap controller) async {
    mapboxMapController = controller;

    // style + theme
    _updateMapStyle();
    ThemeController.instance.mode.addListener(_updateMapStyle);

    // puck
    await mapboxMapController?.location.updateSettings(
      mapbox.LocationComponentSettings(enabled: true, pulsingEnabled: true),
    );

    // focus (from Alerts) or initial camera
    if (widget.focusLat != null && widget.focusLon != null) {
      await mapboxMapController?.setCamera(
        mapbox.CameraOptions(
          center: mapbox.Point(coordinates: mapbox.Position(widget.focusLon!, widget.focusLat!)),
          zoom: widget.focusZoom ?? 18.0,
        ),
      );
      if (widget.focusToast != null) _showMessage(widget.focusToast!);
    } else if (_initialCameraOptions != null) {
      await mapboxMapController?.setCamera(_initialCameraOptions!);
    }

    // follow user (debounced)
    try {
      final permission = await geolocator.Geolocator.checkPermission();
      if (permission == geolocator.LocationPermission.always ||
          permission == geolocator.LocationPermission.whileInUse) {
        final settings = const geolocator.LocationSettings(
          accuracy: geolocator.LocationAccuracy.best,
          distanceFilter: 3,
        );
        _positionStreamSub = geolocator.Geolocator.getPositionStream(locationSettings: settings)
            .listen((pos) {
          _latestPosition = pos;
          _cameraDebounceTimer?.cancel();
          _cameraDebounceTimer = Timer(const Duration(milliseconds: 450), () {
            final latest = _latestPosition;
            if (latest == null) return;
            _performCameraTo(latest);
          });
        });
      }
    } catch (_) {}

    // controllers
    _alerts = AlertsController(
      map: mapboxMapController!,
      onTapDetails: _showAlertDetails,
      showMessage: _showMessage,
    );
    await _alerts!.init();

    _search = PlacesSearchController(
      map: mapboxMapController!,
      loadToken: _loadTokenFromEnv,
      getCurrentPosition: _getCurrentPosition,
      showMessage: _showMessage,
      onRouteChanged: () => setState(() {}),
    );
    await _search!.loadLocalDataset();
  }

  void _performCameraTo(geolocator.Position pos) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final elapsed = now - _lastCameraUpdateMs;
    if (elapsed < _minCameraIntervalMs) {
      _pendingPosition = pos;
      return;
    }

    _lastCameraUpdateMs = now;
    if (_isAnimating) {
      _pendingPosition = pos;
      return;
    }

    _isAnimating = true;
    final cam = mapbox.CameraOptions(
      center: mapbox.Point(coordinates: mapbox.Position(pos.longitude, pos.latitude)),
      zoom: _initialCameraOptions?.zoom,
    );
    () async {
      try {
        await mapboxMapController?.flyTo(
          cam,
          mapbox.MapAnimationOptions(duration: 300, startDelay: 0),
        );
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 500));
      _isAnimating = false;
      if (_pendingPosition != null) {
        final p = _pendingPosition!;
        _pendingPosition = null;
        Future.delayed(const Duration(milliseconds: 200), () => _performCameraTo(p));
      }
    }();
  }

  // Details bottom sheet with "Is this still an issue?" -----------------------
  void _showAlertDetails(String docId, Map<String, dynamic> meta) {
    Timestamp? ts = meta['reportedDate'] as Timestamp?;
    DateTime? when;
    if (ts != null) when = ts.toDate();
    final whenStr = when != null
        ? '${when.year}-${when.month.toString().padLeft(2, '0')}-${when.day.toString().padLeft(2, '0')}'
        : 'N/A';

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                (meta['title'] as String?)?.isNotEmpty == true ? meta['title'] : 'Alert',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              if ((meta['specificLocation'] as String?)?.isNotEmpty == true)
                Text('Location: ${meta['specificLocation']}'),
              const SizedBox(height: 6),
              Text('Date: $whenStr'),
              const SizedBox(height: 12),
              if ((meta['description'] as String?)?.isNotEmpty == true)
                Text(meta['description']),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(Icons.location_on, size: 18),
                  const SizedBox(width: 6),
                  Text('(${(meta['lat'] as double).toStringAsFixed(6)}, ${(meta['lon'] as double).toStringAsFixed(6)})'),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 8),
              Text('Is this issue still occurring?', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.check_circle_outline),
                      label: const Text('Yes'),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      icon: const Icon(Icons.done_all),
                      label: const Text('No, resolved'),
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Resolve alert'),
                            content: const Text(
                                'Mark this issue as resolved and remove it for everyone?'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                              TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Resolve')),
                            ],
                          ),
                        );
                        if (ok == true) {
                          await _alerts?.deleteAlert(docId);
                          if (mounted) Navigator.pop(context);
                          _showMessage('Alert removed');
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showMessage(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}
