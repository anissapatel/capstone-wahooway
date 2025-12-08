import 'package:cloud_firestore/cloud_firestore.dart';
import 'firebase_auth_service.dart';

/// Service for managing user's favorite routes in Firestore.
/// Handles saving, loading, and deleting favorite routes from the user's collection.
class FavoritesService {
  static final _db = FirebaseFirestore.instance;

  /// Returns a reference to the current user's favoriteRoutes sub-collection.
  /// Throws an exception if no user is currently logged in.
  static CollectionReference<Map<String, dynamic>> _favoritesCollection() {
    final uid = FirebaseAuthService.currentUser?.uid;
    if (uid == null) throw Exception("User not logged in");
    return _db.collection('users').doc(uid).collection('favoriteRoutes');
  }

  /// Saves a new route to the user's favorites with the end destination coordinates.
  /// The starting location is obtained from the user's current location when the route is recalled.
  /// [routeData] is optional and can include additional metadata like steps or duration.
  static Future<void> saveRoute({
    required String name,
    required double startLat,
    required double startLon,
    required double endLat,
    required double endLon,
    Map<String, dynamic>? routeData,
  }) async {
    await _favoritesCollection().add({
      'name': name,
      'start': {
        'lat': startLat,
        'lon': startLon,
      },
      'end': {
        'lat': endLat,
        'lon': endLon,
      },
      'createdAt': FieldValue.serverTimestamp(),
      'routeData': routeData,
    });
  }

  /// Returns a stream of all favorite routes for the current user, ordered by most recent first.
  static Stream<QuerySnapshot<Map<String, dynamic>>> getFavoriteRoutes() {
    return _favoritesCollection().orderBy('createdAt', descending: true).snapshots();
  }

  /// Deletes a favorite route by its document ID.
  static Future<void> deleteFavorite(String id) async {
    await _favoritesCollection().doc(id).delete();
  }
}
