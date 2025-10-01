// lib/user_store.dart
class UserStore {
  static final Map<String, String> _users = {};

  static bool register(String email, String password) {
    if (_users.containsKey(email)) return false; // already exists
    _users[email] = password;
    return true;
  }

  static bool login(String email, String password) {
    return _users[email] == password;
  }
}
