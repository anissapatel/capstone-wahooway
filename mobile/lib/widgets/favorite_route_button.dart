import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/firebase_auth_service.dart';

/// Button widget that allows users to save/unsave routes to their favorites.
/// Displays a toggleable icon that synchronizes with Firestore to persist
/// saved routes across app sessions.
class FavoriteRouteButton extends StatefulWidget {
  /// Route coordinates as a list of [lon, lat] pairs representing the polyline.
  final List<dynamic> routeCoords;
  /// Display name for the route to be saved in favorites.
  final String routeName;

  const FavoriteRouteButton({
    super.key,
    required this.routeCoords,
    required this.routeName,
  });

  @override
  State<FavoriteRouteButton> createState() => _FavoriteRouteButtonState();
}

/// Maintains the favorite status and Firestore synchronization for a route.
class _FavoriteRouteButtonState extends State<FavoriteRouteButton> {
  /// Whether the route is currently saved to the user's favorites.
  bool isSaved = false;
  /// Firestore document ID of the saved route, used for deletion.
  String? savedDocId;

  @override
  void initState() {
    super.initState();
    _checkIfSaved();
  }

  /// Queries Firestore to check if the current route matches any saved favorite.
  /// Compares the end coordinates (destination) of the route with stored routes.
  /// Updates the UI state to reflect whether this route is already saved.
  Future<void> _checkIfSaved() async {
    final uid = FirebaseAuthService.currentUser?.uid;
    if (uid == null) return;

    final end = widget.routeCoords.last;
    final endLat = end[1];
    final endLon = end[0];

    final snap = await FirebaseFirestore.instance
        .collection("users")
        .doc(uid)
        .collection("favoriteRoutes")
        .get();

    for (var doc in snap.docs) {
      final data = doc.data();
      if (data["end"]["lat"] == endLat &&
          data["end"]["lon"] == endLon) {
        setState(() {
          isSaved = true;
          savedDocId = doc.id;
        });
        break;
      }
    }
  }

  /// Toggles the favorite status of the current route.
  /// When saving: stores the route's end coordinates, route data, and timestamp to Firestore.
  /// When removing: deletes the route document from Firestore and clears the saved reference.
  /// Displays a confirmation snackbar for both actions.
  Future<void> _toggle() async {
    final uid = FirebaseAuthService.currentUser?.uid;
    if (uid == null) return;

    final end = widget.routeCoords.last;

    final endLat = end[1];
    final endLon = end[0];

    final messenger = ScaffoldMessenger.of(context);

    if (!isSaved) {
      /// --- SAVE ROUTE ---
      final doc = await FirebaseFirestore.instance
          .collection("users")
          .doc(uid)
          .collection("favoriteRoutes")
          .add({
        "name": widget.routeName,
        // Only persist the destination; the start will be the user's
        // current location when they load this favorite again.
        "end": {"lat": endLat, "lon": endLon},
        "createdAt": FieldValue.serverTimestamp(),
        // Keep the polyline for offline/fallback display but don't rely on it
        // for the start point.
        "routeData": widget.routeCoords
            .map((p) => {"lat": p[1], "lon": p[0]})
            .toList(),
      });

      setState(() {
        isSaved = true;
        savedDocId = doc.id;
      });

      messenger.showSnackBar(
        const SnackBar(content: Text("Route saved to favorites!")),
      );
    } else {
      /// --- REMOVE ROUTE ---
      if (savedDocId != null) {
        await FirebaseFirestore.instance
          .collection("users")
          .doc(uid)
          .collection("favoriteRoutes")
          .doc(savedDocId)
          .delete();

        setState(() {
          isSaved = false;
          savedDocId = null;
        });

        messenger.showSnackBar(
          const SnackBar(content: Text("Route removed from favorites")),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FloatingActionButton(
      heroTag: "favorite_route_btn",
      mini: true,
      backgroundColor: Colors.white,
      onPressed: _toggle,
      child: Icon(
        isSaved ? Icons.favorite : Icons.favorite_border,
        color: isSaved ? Colors.red : Colors.black87,
      ),
    );
  }
}
