import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart' as geolocator;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;
import 'package:shared_preferences/shared_preferences.dart';

import 'login_page.dart';
import '../map/route_navigator.dart';
import '../widgets/taskbar.dart';
import 'profile_page.dart';
import 'alerts_page.dart';
import '../services/firebase_auth_service.dart';
import '../theme_controller.dart';
import 'favorites_page.dart';
import '../widgets/favorite_route_button.dart';
import '../widgets/wahoo_logo.dart';


import '../map/alerts_controller.dart';
import '../map/search_controller.dart' as appsearch;

/// Main map screen of the WahooWay application.
/// Displays an interactive Mapbox map with accessible routing, alerts, favorites,
/// location search, and turn-by-turn navigation.
/// Integrates with Firebase for alerts and user preferences.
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
  final FocusNode _searchFocusNode = FocusNode();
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

  // When true, follow the user's location (auto-center). Default is false
  // to avoid fighting the user's manual camera movements. The user can
  // re-enable follow by pressing the center button.
  bool _followUser = false;
  // Indicates if we initiated a camera move programmatically (so watcher
  // can ignore those moves).
  bool _weAreMoving = false;
  // Periodic watcher to detect manual user camera movements so we can
  // disable follow when they interact with the map.
  Timer? _cameraWatcher;

  // Last camera center coordinates (used to detect manual camera moves)
  double? _lastCamCenterLat;
  double? _lastCamCenterLon;
  // When true, the center button was recently pressed and should remain
  // hidden until the user manually moves the map.
  bool _hideCenterUntilManual = false;
  // When set, ignore manual-move detections until this timestamp (cooldown).
  DateTime? _centerHiddenUntil;

  // Navigation camera state
  bool _navigationActive = false; // true after "Start route" pressed
  bool _navFollowing = false;     // true when camera should follow user during nav

  // Keep track of the last selected destination name so favorites save a
  // meaningful label even after the search field is cleared.
  String? _lastSelectedName;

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
    _cameraWatcher?.cancel();
    _searchFocusNode.dispose();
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

  /// Approximate meters between two lat/lon points (equirectangular approx).
  double _approxMetersBetween(double lat1, double lon1, double lat2, double lon2) {
    final dLat = (lat1 - lat2) * 111000.0;
    final avgLat = (lat1 + lat2) / 2.0 * (math.pi / 180.0);
    final dLon = (lon1 - lon2) * 111000.0 * math.cos(avgLat);
    return math.sqrt(dLat * dLat + dLon * dLon);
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
                focusNode: _searchFocusNode,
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
                  _searchFocusNode.unfocus();
                  FocusScope.of(context).unfocus();
                  SystemChannels.textInput.invokeMethod('TextInput.hide');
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
              _searchFocusNode.unfocus();
              FocusScope.of(context).unfocus();
              SystemChannels.textInput.invokeMethod('TextInput.hide');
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

                // Ensure the search field is not focused when coming back
                // from favorites and apply the saved name to the context.
                _searchFocusNode.unfocus();
                FocusScope.of(context).unfocus();
                SystemChannels.textInput.invokeMethod('TextInput.hide');
                _lastSelectedName = (data["name"] as String?)?.trim();

                // -------------------------------------
                // 1️⃣ Build coordinates from saved data
                // -------------------------------------
                final stored = (data["routeData"] as List<dynamic>).map((p) {
                  final lat = (p["lat"] as num).toDouble();
                  final lon = (p["lon"] as num).toDouble();
                  return [lon, lat];    // YOUR MAP USES [lon, lat]
                }).toList();

                // -------------------------------------
                // Use current device location as route start and compute a fresh
                // route to the saved route's destination. Fall back to showing
                // the saved polyline if routing fails.
                // -------------------------------------
                // Prefer the stored destination; fall back to data['end'] if
                // routeData is missing or truncated.
                List<double>? dest = stored.isNotEmpty ? stored.last : null;
                if (dest == null && data["end"] != null) {
                  final end = data["end"] as Map<String, dynamic>;
                  final lat = (end["lat"] as num).toDouble();
                  final lon = (end["lon"] as num).toDouble();
                  dest = [lon, lat];
                }
                if (dest == null) {
                  _snack('Favorite is missing destination');
                  return;
                }
                bool routed = false;
                try {
                  await _search.clearRoute();
                  await _search.loadRouteFromCurrentTo(dest);
                  routed = _search.routeCoords != null;
                } catch (_) {
                  routed = false;
                }

                if (!routed) {
                  // fallback: show saved route as-is
                  _search.routeCoords = stored;
                  _search.routeSteps = [];
                  await _search.clearRoute();
                  await _search.loadSavedRoute(stored);
                }

                setState(() {});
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
          // Center-on-user button (top-center) — shown only in normal map
          // mode (no active route), not while a programmatic move is running,
          // and while follow is off. We intentionally avoid enabling follow
          // so this only recenters once.
          if ((_search.routeCoords == null || _search.routeCoords!.isEmpty) &&
              !_followUser && !_weAreMoving && !_hideCenterUntilManual)
            Positioned(
              top: kToolbarHeight + 8,
              left: 0,
              right: 0,
              child: Center(
                child: Builder(
                  builder: (context) {
                    final theme = Theme.of(context);
                    final isDark = theme.brightness == Brightness.dark;
                    return FilledButton.tonalIcon(
                      icon: const Icon(Icons.my_location),
                      label: Text(
                        'Center',
                        style: TextStyle(
                          color: isDark ? Colors.white : null,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        foregroundColor: isDark ? Colors.white : null,
                      ),
                      onPressed: () async {
                    // Center once on user location without enabling follow
                    geolocator.Position? pos = _latestPos;
                    if (pos == null) {
                      try {
                        pos = await geolocator.Geolocator.getCurrentPosition();
                      } catch (_) {
                        pos = null;
                      }
                    }
                    if (pos == null) return;
                    final cam = mapbox.CameraOptions(
                      center: mapbox.Point(coordinates: mapbox.Position(pos.longitude, pos.latitude)),
                      zoom: 16.5,
                    );
                    try {
                      // Mark as moving and rebuild immediately so the button
                      // hides while the camera animates. Also remember that
                      // the center button was pressed so we keep it hidden
                      // until the user manually interacts with the map.
                      _weAreMoving = true;
                      _hideCenterUntilManual = true;
                      _centerHiddenUntil = DateTime.now().add(const Duration(milliseconds: 1000));
                      if (mounted) setState(() {});
                      await _map?.flyTo(cam, mapbox.MapAnimationOptions(duration: 400));
                    } catch (_) {}
                    await Future.delayed(const Duration(milliseconds: 300));
                    _weAreMoving = false;
                    // Do not enable follow; this is a one-time center.
                    if (mounted) setState(() {});
                  },
                );
                  },
                ),
              ),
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
                getCurrentPosition: () async => _latestPos,
                onNavigationStarted: _handleNavigationStarted,
                onNavigationStopped: _handleNavigationStopped,
                onEndRoute: () async {
                  await _search.clearRoute();  // clear red polyline + state
                  _handleNavigationStopped();
                },
              ),
            ),
          if (_navigationActive && routeCoords != null && routeCoords.isNotEmpty)
            Positioned(
              top: kToolbarHeight + 8,
              left: 0,
              right: 0,
              child: Center(
                child: Builder(
                  builder: (context) {
                    final theme = Theme.of(context);
                    final isDark = theme.brightness == Brightness.dark;
                    return FilledButton.tonalIcon(
                      onPressed: () async {
                        if (_navFollowing) {
                          await _showRouteOverview();
                        } else {
                          await _resumeNavFollow();
                        }
                      },
                      icon: Icon(_navFollowing ? Icons.map : Icons.my_location),
                      label: Text(
                        _navFollowing ? 'View Route' : 'Follow Me',
                        style: TextStyle(
                          color: isDark ? Colors.white : null,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        foregroundColor: isDark ? Colors.white : null,
                      ),
                    );
                  },
                ),
              ),
            ),
          // --- FAVORITE BUTTON (BOTTOM RIGHT, ABOVE NAV BAR) ---
          if (routeCoords != null && routeCoords.isNotEmpty)
            Positioned(
              right: 24,
              bottom: 90,
              child: FavoriteRouteButton(
                routeCoords: routeCoords,
                routeName: (_lastSelectedName ?? _searchField.text.trim()).isNotEmpty
                    ? (_lastSelectedName ?? _searchField.text.trim())
                    : "Saved Location",
              ),
            ),
          // --- TRANSPARENT LOGO (BOTTOM LEFT) ---
          Positioned(
            left: 18,
            bottom: 90,
            child: Opacity(
              opacity: 0.7,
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

    // Record the initial camera center to help detect manual moves later.
    try {
      final camState = await _map?.getCameraState();
      final cen = camState?.center;
      if (cen != null) {
        _lastCamCenterLat = cen.coordinates.lat.toDouble();
        _lastCamCenterLon = cen.coordinates.lng.toDouble();
      }
    } catch (_) {}

    // follow user (debounced)
    final perm = await geolocator.Geolocator.checkPermission();
    if (perm == geolocator.LocationPermission.always ||
        perm == geolocator.LocationPermission.whileInUse) {
      final settings = geolocator.LocationSettings(
        accuracy: geolocator.LocationAccuracy.best,
        distanceFilter: 3,
      );
      // Ensure we don't create duplicate subscriptions if the map is recreated
      await Future<void>.value();
      _posSub?.cancel();
      _posSub = geolocator.Geolocator.getPositionStream(locationSettings: settings)
          .listen((pos) {
        _latestPos = pos;
        // Only auto-center the camera if follow is enabled. During navigation
        // we allow follow when _navFollowing is true.
        if (_followUser && (_navFollowing || _search.routeCoords == null || _search.routeCoords!.isEmpty)) {
          _camDebounce?.cancel();
          _camDebounce = Timer(const Duration(milliseconds: 450), () {
            final latest = _latestPos;
            if (latest == null) return;
            _performCameraTo(latest);
          });
        }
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

    // Start a periodic watcher that checks the camera center and detects
    // user-initiated moves. We use this to unfocus the search field and
    // disable follow when the user touches/pans the map. This is a
    // lightweight approach that doesn't rely on platform-specific map
    // click events.
    _cameraWatcher?.cancel();
    _cameraWatcher = Timer.periodic(const Duration(milliseconds: 400), (_) async {
      if (_map == null) return;
      if (_weAreMoving) return;
      try {
        final cam = await _map!.getCameraState();
        final center = cam.center;
        final lat = center.coordinates.lat.toDouble();
        final lon = center.coordinates.lng.toDouble();

        // If we have a previously recorded camera center, detect any
        // manual camera movement (small threshold ~2m). If detected,
        // unfocus the search field and disable follow so we don't fight
        // the user's interaction.
        if (_lastCamCenterLat != null && _lastCamCenterLon != null) {
          // Compute approximate meters between last recorded camera center
          // and current center. Only treat as a manual move if it exceeds
          // 10 meters to avoid flapping when small adjustments or GPS
          // fluctuations occur.
          final centerDriftMeters = _approxMetersBetween(lat, lon, _lastCamCenterLat!, _lastCamCenterLon!);
          if (centerDriftMeters > 10.0) {
            // If we're still within the post-center cooldown, ignore this
            // movement as it may be caused by the centering animation.
            final now = DateTime.now();
            if (_centerHiddenUntil != null && now.isBefore(_centerHiddenUntil!)) {
              // do not treat this as a manual move yet
            } else {
              try {
                FocusScope.of(context).unfocus();
              } catch (_) {}
              _followUser = false;
              _navFollowing = false;
              // User moved the map manually — stop hiding the center button
              // that we set when they pressed it.
              _hideCenterUntilManual = false;
              if (mounted) setState(() {});
            }
          }
        }

        _lastCamCenterLat = lat;
        _lastCamCenterLon = lon;

        // Legacy behavior: if we are following and the camera center drifts
        // far from the user's last known position, disable follow.
        if (_followUser) {
          final latest = _latestPos;
          if (latest == null) return;
          final dist = _approxMetersBetween(lat, lon, latest.latitude, latest.longitude);
          if (dist > 20) {
            _followUser = false;
            _navFollowing = false;
            if (mounted) setState(() {});
          }
        }
      } catch (_) {}
    });
  }

  void _handleNavigationStarted() async {
    _navigationActive = true;
    _navFollowing = true;
    _followUser = true;
    // Keep center button hidden briefly to avoid flicker while animating.
    _hideCenterUntilManual = true;
    _centerHiddenUntil = DateTime.now().add(const Duration(milliseconds: 800));
    if (mounted) setState(() {});
    await _centerOnUserForNav();
  }

  void _handleNavigationStopped() {
    _navigationActive = false;
    _navFollowing = false;
    _followUser = false;
    _hideCenterUntilManual = false;
    if (mounted) setState(() {});
  }

  Future<void> _centerOnUserForNav() async {
    geolocator.Position? pos = _latestPos;
    if (pos == null) {
      try {
        pos = await geolocator.Geolocator.getCurrentPosition();
        _latestPos = pos;
      } catch (_) {
        pos = null;
      }
    }
    if (pos == null) return;

    final cam = mapbox.CameraOptions(
      center: mapbox.Point(coordinates: mapbox.Position(pos.longitude, pos.latitude)),
      zoom: 17.5,
    );
    try {
      _weAreMoving = true;
      if (mounted) setState(() {});
      await _map?.flyTo(cam, mapbox.MapAnimationOptions(duration: 500));
    } catch (_) {}
    await Future.delayed(const Duration(milliseconds: 200));
    _weAreMoving = false;
    if (mounted) setState(() {});
  }

  Future<void> _showRouteOverview() async {
    final coords = _search.routeCoords;
    if (coords == null || coords.isEmpty) return;
    try {
      final points = coords
          .map((p) => mapbox.Point(coordinates: mapbox.Position(p[0], p[1])))
          .toList();
      final cam = await _map?.cameraForCoordinatesPadding(
        points,
        mapbox.CameraOptions(),
        mapbox.MbxEdgeInsets(top: 40, left: 40, bottom: 40, right: 40),
        null,
        null,
      );
      if (cam != null) {
        _navFollowing = false;
        _followUser = false;
        _weAreMoving = true;
        if (mounted) setState(() {});
        await _map?.flyTo(cam, mapbox.MapAnimationOptions(duration: 500));
      }
    } catch (_) {}
    _weAreMoving = false;
    _hideCenterUntilManual = false;
    if (mounted) setState(() {});
  }

  Future<void> _resumeNavFollow() async {
    _navFollowing = true;
    _followUser = true;
    _hideCenterUntilManual = true;
    _centerHiddenUntil = DateTime.now().add(const Duration(milliseconds: 800));
    if (mounted) setState(() {});
    await _centerOnUserForNav();
  }

  void _performCameraTo(geolocator.Position pos) {
    // During navigation, only move camera if nav-follow is enabled. When not
    // navigating, skip camera updates while a route is active to avoid
    // interfering with the overview.
    final hasRoute = _search.routeCoords != null && _search.routeCoords!.isNotEmpty;
    if (hasRoute && !_navFollowing) return;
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
      // Do not set zoom here to avoid changing user's zoom level (and avoid
      // jarring zoom-outs during navigation).
    );
    () async {
      try {
        _weAreMoving = true;
        await _map?.flyTo(cam, mapbox.MapAnimationOptions(duration: 300));
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 500));
      _weAreMoving = false;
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
    final name = feature['place_name'] ?? feature['text'] ?? '';
    _lastSelectedName = name.isNotEmpty ? name : _lastSelectedName;
    _searchField.text = name;
    // Dismiss keyboard by unfocusing the search field
    _searchFocusNode.unfocus();
    FocusScope.of(context).unfocus();
    // Also use SystemChannels as a backup to ensure keyboard is hidden
    SystemChannels.textInput.invokeMethod('TextInput.hide');
    await _search.selectSuggestion(feature);
    // Clear the search field after the route has been selected
    _searchField.clear();
    setState(() {});
  }

  // ---------------- alert sheet ----------------
  void _showAlertSheet(String docId, Map<String, dynamic> meta) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final myVoted = (List<String>.from(meta['resolvedBy'] ?? const []))
        .contains(uid);

    final ts = meta['reportedDate'] as Timestamp?;
    final when = ts?.toDate();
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
  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}
