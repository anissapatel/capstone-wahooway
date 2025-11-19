import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../firebase_auth_service.dart';
import '../theme_controller.dart';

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

    final start = widget.routeCoords.first;
    final end = widget.routeCoords.last;

    final startLat = start[1];
    final startLon = start[0];
    final endLat = end[1];
    final endLon = end[0];

    final snap = await FirebaseFirestore.instance
        .collection("users")
        .doc(uid)
        .collection("favoriteRoutes")
        .get();

    for (var doc in snap.docs) {
      final data = doc.data();
      if (data["start"]["lat"] == startLat &&
          data["start"]["lon"] == startLon &&
          data["end"]["lat"] == endLat &&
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

    final start = widget.routeCoords.first;
    final end = widget.routeCoords.last;

    final startLat = start[1];
    final startLon = start[0];
    final endLat = end[1];
    final endLon = end[0];

    if (!isSaved) {
      /// --- SAVE ROUTE ---
      final doc = await FirebaseFirestore.instance
          .collection("users")
          .doc(uid)
          .collection("favoriteRoutes")
          .add({
        "name": widget.routeName,
        "start": {"lat": startLat, "lon": startLon},
        "end": {"lat": endLat, "lon": endLon},
        "createdAt": FieldValue.serverTimestamp(),
        "routeData": widget.routeCoords
            .map((p) => {"lat": p[1], "lon": p[0]})
            .toList(),
      });

      setState(() {
        isSaved = true;
        savedDocId = doc.id;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Route saved to favorites!")),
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

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Route removed from favorites")),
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
