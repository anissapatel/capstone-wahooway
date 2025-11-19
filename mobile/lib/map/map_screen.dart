import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart' as geolocator;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;
import 'package:shared_preferences/shared_preferences.dart';

import '../login_page.dart';
import '../route_navigator.dart';
import '../widgets/taskbar.dart';
import '../profile_page.dart';
import '../alerts_page.dart';
import '../firebase_auth_service.dart';
import '../theme_controller.dart';
import '../favorites_page.dart';
import '../widgets/favorite_route_button.dart';
import '../widgets/wahoo_logo.dart';


import 'alerts_controller.dart';
import 'map_utils.dart';
import 'search_controller.dart' as appsearch;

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
  final TextEditingController _searchField = TextEditingController();
  late final appsearch.AppSearchController _search =
      appsearch.AppSearchController(onRouteChanged: () => setState(() {}));

  // Map + camera follow
  mapbox.MapboxMap? _map;
  mapbox.CameraOptions? _initialCam;
  StreamSubscription<geolocator.Position>? _posSub;
  geolocator.Position? _latestPos;
  Timer? _camDebounce;
  bool _animating = false;
  geolocator.Position? _pending;
  int _lastUpdateMs = 0;
  static const _minIntervalMs = 250;

  double? _currLat, _currLon;

  // Alerts
  late final AlertsController _alerts =
      AlertsController((docId, meta) => _showAlertSheet(docId, meta));

  // UI
  String get _styleUrl =>
      ThemeController.instance.mode.value == ThemeMode.dark
        ? 'mapbox://styles/mapbox/dark-v10'
        : 'mapbox://styles/mapbox/standard';

  @override
  void initState() {
    super.initState();
    // Default initial camera: UVA campus-ish center (lon, lat) — helps avoid a blank/shift on startup
    _initialCam = mapbox.CameraOptions(
      center: mapbox.Point(
        coordinates: mapbox.Position(-78.51168591844747, 38.03302785156142),
      ),
      zoom: 15.0,
    );
    // Listen for theme changes and update the map style immediately when toggled
    ThemeController.instance.mode.addListener(_onThemeChanged);
    _prepareInitialCamera();
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _camDebounce?.cancel();
    _alerts.detach();
    try {
      ThemeController.instance.mode.removeListener(_onThemeChanged);
    } catch (_) {}
    super.dispose();
  }

  void _onThemeChanged() {
    try {
      final uri = _styleUrl;
      _map?.style.setStyleURI(uri);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final suggestions = _search.suggestions;
    final routeCoords = _search.routeCoords;
    final routeSteps = _search.routeSteps;

    return Scaffold(
      appBar: AppBar(
        title: SizedBox(
          height: 40,
          child: ValueListenableBuilder(
            valueListenable: ThemeController.instance.mode,
            builder: (context, mode, _) {
              final isDark = mode == ThemeMode.dark;
              return TextField(
                controller: _searchField,
                textInputAction: TextInputAction.search,
                style: TextStyle(color: isDark ? Colors.white : Colors.black),
                decoration: InputDecoration(
                  hintText: 'Search places',
                  hintStyle:
                      TextStyle(color: isDark ? Colors.white70 : Colors.black45),
                  filled: true,
                  fillColor: isDark ? Colors.grey[850] : Colors.white,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  border: const OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(8)),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: _search.searchPlaces,
                onSubmitted: (q) async {
                  await _search.searchPlaces(q);
                  if (_search.suggestions.isNotEmpty) {
                    await _handleSelect(_search.suggestions.first);
                  } else {
                    _snack('No results for "$q"');
                  }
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
              final q = _searchField.text;
              await _search.searchPlaces(q);
              if (_search.suggestions.isNotEmpty) {
                await _handleSelect(_search.suggestions.first);
              } else {
                _snack('No results for "$q"');
              }
            },
          ),
          ValueListenableBuilder(
            valueListenable: ThemeController.instance.mode,
            builder: (context, mode, _) {
              return IconButton(
                tooltip: 'Toggle theme',
                icon: Icon(
                    mode == ThemeMode.dark ? Icons.light_mode : Icons.dark_mode),
                onPressed: () => ThemeController.instance.toggle(),
              );
            },
          ),
          IconButton(
            tooltip: "Favorites",
            icon: const Icon(Icons.favorite_border),
            onPressed: () async {
              final selectedRoute = await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => FavoritesPage()),
              );

              if (selectedRoute != null) {
                final data = selectedRoute;

                // -------------------------------------
                // 1️⃣ Build coordinates from saved data
                // -------------------------------------
                final stored = (data["routeData"] as List<dynamic>).map((p) {
                  final lat = (p["lat"] as num).toDouble();
                  final lon = (p["lon"] as num).toDouble();
                  return [lon, lat];    // YOUR MAP USES [lon, lat]
                }).toList();

                // -------------------------------------
                // 2️⃣ Load into your search controller
                // -------------------------------------
                _search.routeCoords = stored;
                _search.routeSteps = []; // or null

                // -------------------------------------
                // 3️⃣ Draw route polyline on the map
                // -------------------------------------
                await _search.clearRoute();
                await _search.loadSavedRoute(stored);

                setState(() {});

                // -------------------------------------
                // 4️⃣ Move camera to starting point
                // -------------------------------------
                final first = stored.first;
                _map?.setCamera(
                  mapbox.CameraOptions(
                    center: mapbox.Point(
                      coordinates: mapbox.Position(first[0], first[1]),
                    ),
                    zoom: 16.0,
                  ),
                );
              }
            },
          ),
          // Removed logout button
        ],
      ),
      body: Stack(
        children: [
          mapbox.MapWidget(
            styleUri: _styleUrl,
            cameraOptions: _initialCam,
            onMapCreated: _onMapCreated,
          ),
          if (suggestions.isNotEmpty)
            Positioned(
              top: kToolbarHeight + 8,
              left: 8,
              right: 8,
              child: Card(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: suggestions.length,
                  itemBuilder: (ctx, i) {
                    final f = suggestions[i];
                    final name = f['place_name'] ?? f['text'] ?? '';
                    return ListTile(
                      title: Text(name),
                      onTap: () => _handleSelect(f),
                    );
                  },
                ),
              ),
            ),
          if (routeCoords != null && routeCoords.isNotEmpty)
            Positioned(
              left: 8,
              right: 8,
              bottom: 24,
              child: RouteNavigator(
                routeCoords: routeCoords,
                mapController: _map,
                steps: routeSteps,
                onEndRoute: () async {
                  await _search.clearRoute();  // clear red polyline + state
                  setState(() {});
                },
              ),
            ),
          // --- FAVORITE BUTTON (BOTTOM RIGHT, ABOVE NAV BAR) ---
          if (routeCoords != null && routeCoords.isNotEmpty)
            Positioned(
              right: 24,
              bottom: 90,
              child: FavoriteRouteButton(
                routeCoords: routeCoords,
                routeName: _searchField.text.trim().isNotEmpty
                    ? _searchField.text.trim()
                    : "Saved Route",
              ),
            ),
          // --- TRANSPARENT LOGO (TOP RIGHT) ---
          Positioned(
            top: 18,
            right: 18,
            child: Opacity(
              opacity: 0.65,
              child: SizedBox(
                height: 48,
                child: WahooLogo(height: 48),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Taskbar(currentIndex: 1, onTap: (idx) {
        if (idx == 1) return;
        if (idx == 0) {
          Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (_) => const ProfilePage()));
        } else if (idx == 2) {
          Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (_) => const AlertsPage()));
        }
      }),
    );
  }

  // ---------------- camera & map ----------------
  Future<void> _prepareInitialCamera() async {
    final ok = await geolocator.Geolocator.isLocationServiceEnabled();
    if (!ok) return;

    var perm = await geolocator.Geolocator.checkPermission();
    if (perm == geolocator.LocationPermission.denied) {
      perm = await geolocator.Geolocator.requestPermission();
    }
    if (perm == geolocator.LocationPermission.denied ||
        perm == geolocator.LocationPermission.deniedForever) {
      return;
    }

    try {
      final pos = await geolocator.Geolocator.getCurrentPosition(
        locationSettings:
            const geolocator.LocationSettings(accuracy: geolocator.LocationAccuracy.best),
      );
      _currLat = pos.latitude;
      _currLon = pos.longitude;

      _initialCam = mapbox.CameraOptions(
        center: mapbox.Point(
            coordinates: mapbox.Position(_currLon!, _currLat!)),
        zoom: 16.5,
      );
      setState(() {});
    } catch (_) {}
  }

  Future<void> _onMapCreated(mapbox.MapboxMap controller) async {
    _map = controller;

    // user puck
    await _map?.location.updateSettings(
      mapbox.LocationComponentSettings(enabled: true, pulsingEnabled: true),
    );

    // focus target
    if (widget.focusLat != null && widget.focusLon != null) {
      await _map?.setCamera(mapbox.CameraOptions(
        center: mapbox.Point(
            coordinates: mapbox.Position(widget.focusLon!, widget.focusLat!)),
        zoom: widget.focusZoom ?? 16.5,
      ));
      if (widget.focusToast != null) _snack(widget.focusToast!);
    } else if (_initialCam != null) {
      await _map?.setCamera(_initialCam!);
    }

    // follow user (debounced)
    final perm = await geolocator.Geolocator.checkPermission();
    if (perm == geolocator.LocationPermission.always ||
        perm == geolocator.LocationPermission.whileInUse) {
      final settings = geolocator.LocationSettings(
        accuracy: geolocator.LocationAccuracy.best,
        distanceFilter: 3,
      );
      _posSub = geolocator.Geolocator.getPositionStream(locationSettings: settings)
          .listen((pos) {
        _latestPos = pos;
        _camDebounce?.cancel();
        _camDebounce = Timer(const Duration(milliseconds: 450), () {
          final latest = _latestPos;
          if (latest == null) return;
          _performCameraTo(latest);
        });
      });
    }

    // search controller hooks
    _search.attach(
      map: _map!,
      alertsController: _alerts,
      onNeedCurrentLocation: () async {
        if (_currLat == null || _currLon == null) {
          try {
            final p = await geolocator.Geolocator.getCurrentPosition();
            _currLat = p.latitude;
            _currLon = p.longitude;
          } catch (_) {}
        }
        return (lat: _currLat, lon: _currLon);
      },
    );

    // alerts -> pins
    await _alerts.attach(map: _map!);
  }

  void _performCameraTo(geolocator.Position pos) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final elapsed = now - _lastUpdateMs;
    if (elapsed < _minIntervalMs) {
      _pending = pos;
      return;
    }
    _lastUpdateMs = now;
    if (_animating) {
      _pending = pos;
      return;
    }

    _animating = true;
    final cam = mapbox.CameraOptions(
      center: mapbox.Point(
          coordinates: mapbox.Position(pos.longitude, pos.latitude)),
      zoom: _initialCam?.zoom,
    );
    () async {
      try {
        await _map?.flyTo(cam, mapbox.MapAnimationOptions(duration: 300));
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 500));
      _animating = false;
      if (_pending != null) {
        final p = _pending!;
        _pending = null;
        Future.delayed(const Duration(milliseconds: 200), () => _performCameraTo(p));
      }
    }();
  }

  // ---------------- search selection ----------------
  Future<void> _handleSelect(Map<String, dynamic> feature) async {
    _searchField.text = feature['place_name'] ?? feature['text'] ?? '';
    FocusScope.of(context).unfocus();
    await _search.selectSuggestion(feature);
    setState(() {});
  }

  // ---------------- alert sheet ----------------
  void _showAlertSheet(String docId, Map<String, dynamic> meta) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final myVoted = (List<String>.from(meta['resolvedBy'] ?? const []))
        .contains(uid);

    final ts = meta['reportedDate'] as Timestamp?;
    final when = ts != null ? ts.toDate() : null;
    final whenStr = when != null
        ? '${when.year}-${when.month.toString().padLeft(2, '0')}-${when.day.toString().padLeft(2, '0')}'
        : 'N/A';

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(meta['title']?.toString().isNotEmpty == true
                ? meta['title']
                : 'Alert', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            if ((meta['specificLocation'] as String?)?.isNotEmpty == true)
              Text('Location: ${meta['specificLocation']}'),
            const SizedBox(height: 6),
            Text('Date: $whenStr'),
            const SizedBox(height: 10),
            if ((meta['description'] as String?)?.isNotEmpty == true)
              Text(meta['description']),
            const SizedBox(height: 12),
            Row(children: [
              const Icon(Icons.location_on, size: 18),
              const SizedBox(width: 6),
              Text('(${(meta['lat'] as double).toStringAsFixed(6)}, '
                  '${(meta['lon'] as double).toStringAsFixed(6)})'),
            ]),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    icon: Icon(myVoted ? Icons.undo : Icons.check_circle),
                    label: Text(myVoted
                        ? 'Undo my “resolved”'
                        : 'Resolved'),
                    onPressed: () async {
                      Navigator.pop(context);
                      try {
                        await _alerts.voteResolved(docId: docId, mark: !myVoted);
                        _snack(myVoted
                            ? 'Your vote was removed'
                            : 'Alert marked as resolved.');
                      } catch (e) {
                        _snack('Could not vote: $e');
                      }
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.report_problem),
                    label: const Text('Still occurring'),
                    onPressed: () async {
                      Navigator.pop(context);
                      try {
                        // Ensure I am not counted as resolved
                        await _alerts.voteResolved(docId: docId, mark: false);
                        _snack('Thanks for updating the alert.');
                      } catch (e) {
                        _snack('Could not update: $e');
                      }
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ---------------- misc ----------------
  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log out'),
        content: const Text('Are you sure you want to log out?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Log out')),
        ],
      ),
    );
    if (ok != true) return;

    await FirebaseAuthService.signOut();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('loggedIn', false);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const LoginPage()));
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}
