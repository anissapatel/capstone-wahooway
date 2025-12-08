import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/firebase_auth_service.dart';

class FavoriteRouteButton extends StatefulWidget {
  final List<dynamic> routeCoords;
  final String routeName;

  const FavoriteRouteButton({
    super.key,
    required this.routeCoords,
    required this.routeName,
  });

  @override
  State<FavoriteRouteButton> createState() => _FavoriteRouteButtonState();
}

class _FavoriteRouteButtonState extends State<FavoriteRouteButton> {
  bool isSaved = false;
  String? savedDocId;

  @override
  void initState() {
    super.initState();
    _checkIfSaved();
  }

  /// Checks Firestore to see if this route is already saved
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
