import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User preferences from the Tools sheet: colour theme, accent colour and
/// button vibration. Stored on the phone with shared_preferences.
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final instance = AppSettings._();

  static const _key = 'app_settings';

  /// Theme names, in the order shown in Tools.
  static const themes = ['midnight', 'black', 'slate'];

  /// Accent colours, in the order shown in Tools.
  static const accents = [
    0xFF5B7FFF, // blue
    0xFF9B6BFF, // purple
    0xFF26B8A6, // teal
    0xFFFF8A3D, // orange
    0xFFFF5C8A, // pink
  ];

  String theme = 'midnight';
  int accent = accents.first;
  bool haptics = true;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (themes.contains(j['theme'])) theme = j['theme'] as String;
      if (j['accent'] is int) accent = j['accent'] as int;
      if (j['haptics'] is bool) haptics = j['haptics'] as bool;
    } catch (_) {
      // Keep the defaults if the stored value is unreadable.
    }
  }

  Future<void> _save() async {
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _key, jsonEncode({'theme': theme, 'accent': accent, 'haptics': haptics}));
  }

  void setTheme(String value) {
    theme = value;
    _save();
  }

  void setAccent(int value) {
    accent = value;
    _save();
  }

  void setHaptics(bool value) {
    haptics = value;
    _save();
  }
}

/// Button vibration that respects the "Vibrate on tap" setting.
class Haptics {
  static bool get _on => AppSettings.instance.haptics;

  static void lightImpact() {
    if (_on) HapticFeedback.lightImpact();
  }

  static void mediumImpact() {
    if (_on) HapticFeedback.mediumImpact();
  }

  static void selectionClick() {
    if (_on) HapticFeedback.selectionClick();
  }
}
