import 'package:firebase_auth/firebase_auth.dart';

class FirebaseAuthService {
  static final _auth = FirebaseAuth.instance;

  static Future<UserCredential> signUp(String email, String password) async {
    return await _auth.createUserWithEmailAndPassword(
      email: email,
      password: password,
    );
  }

  static Future<UserCredential> signIn(String email, String password) async {
    return await _auth.signInWithEmailAndPassword(
      email: email,
      password: password,
    );
  }

  static Future<void> signOut() async {
    await _auth.signOut();
  }

  static User? get currentUser => _auth.currentUser;

  /// Convenience: update displayName and/or photoURL on the Auth user.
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
