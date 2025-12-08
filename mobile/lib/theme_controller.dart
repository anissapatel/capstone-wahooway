import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Singleton controller for managing app-wide theme state (light/dark mode).
/// Persists theme preference to local storage and notifies listeners of changes.
class ThemeController {
  ThemeController._internal() {
    _load();
  }

  static final ThemeController instance = ThemeController._internal();

  /// Notifies listeners when theme mode changes
  final ValueNotifier<ThemeMode> mode = ValueNotifier(ThemeMode.light);

  static const _prefKey = 'isDarkMode';

  /// Loads the saved theme preference from local storage
  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final isDark = prefs.getBool(_prefKey) ?? false;
      mode.value = isDark ? ThemeMode.dark : ThemeMode.light;
    } catch (_) {
      // Silently fall back to light mode if prefs fail
    }
  }

  /// Toggles between light and dark mode and persists the choice
  Future<void> toggle() async {
    final next = mode.value == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    mode.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKey, next == ThemeMode.dark);
    } catch (_) {
      // Continue with the change even if persistence fails
    }
  }
}
