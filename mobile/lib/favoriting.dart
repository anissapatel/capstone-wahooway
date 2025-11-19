import 'package:cloud_firestore/cloud_firestore.dart';
import 'firebase_auth_service.dart';

class FavoritesService {
  static final _db = FirebaseFirestore.instance;

  static CollectionReference<Map<String, dynamic>> _favoritesCollection() {
    final uid = FirebaseAuthService.currentUser?.uid;
    if (uid == null) throw Exception("User not logged in");
    return _db.collection('users').doc(uid).collection('favoriteRoutes');
  }

  /// Save a route to favorites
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
      'routeData': routeData, // optional (steps, duration, etc)
    });
  }

  /// Get all favorite routes
  static Stream<QuerySnapshot<Map<String, dynamic>>> getFavoriteRoutes() {
    return _favoritesCollection().orderBy('createdAt', descending: true).snapshots();
  }

  /// Delete a favorite
  static Future<void> deleteFavorite(String id) async {
    await _favoritesCollection().doc(id).delete();
  }
}
