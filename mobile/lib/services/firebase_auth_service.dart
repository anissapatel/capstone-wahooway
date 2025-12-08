import 'package:firebase_auth/firebase_auth.dart';

/// Service class for handling Firebase authentication operations.
/// Provides methods for user signup, login, and logout.
class FirebaseAuthService {
  static final _auth = FirebaseAuth.instance;

  /// Creates a new user account with the provided email and password.
  /// Throws [FirebaseAuthException] if account creation fails.
  static Future<UserCredential> signUp(String email, String password) async {
    return await _auth.createUserWithEmailAndPassword(
      email: email,
      password: password,
    );
  }

  /// Logs in an existing user with the provided email and password.
  /// Throws [FirebaseAuthException] if login fails.
  static Future<UserCredential> signIn(String email, String password) async {
    return await _auth.signInWithEmailAndPassword(
      email: email,
      password: password,
    );
  }

  /// Signs out the currently authenticated user.
  static Future<void> signOut() async {
    await _auth.signOut();
  }

  /// Returns the currently authenticated user, or null if no user is logged in.
  static User? get currentUser => _auth.currentUser;

  /// Updates the display name for the currently authenticated user.
  /// The photoURL parameter is available but not currently used by the app.
  /// If a parameter is null, it will not be updated.
  static Future<void> updateAuthProfile({
    String? displayName,
    String? photoURL,
  }) async {
    final u = _auth.currentUser;
    if (u == null) return;
    await u.updateDisplayName(displayName);
    await u.updatePhotoURL(photoURL);
    await u.reload();
  }
}
