import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';

/// Persists the last paired TV (IP, token, port) on the device.
/// Stored with shared_preferences: plain app storage, not encrypted.
class Storage {
  static const _key = 'saved_tv';

  static Future<SavedTv?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return null;
      return SavedTv.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(SavedTv tv) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(tv.toJson()));
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }

  static const _vidaaCertKey = 'vidaa_client_cert';

  /// The client certificate and key (PEM) the user imported for VIDAA TVs,
  /// or null. Stored as {"cert": "...", "key": "..."}.
  static Future<({String cert, String key})?> loadVidaaCertificate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_vidaaCertKey);
      if (raw == null) return null;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final cert = (j['cert'] ?? '').toString(), key = (j['key'] ?? '').toString();
      return cert.isEmpty || key.isEmpty ? null : (cert: cert, key: key);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveVidaaCertificate(String cert, String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_vidaaCertKey, jsonEncode({'cert': cert, 'key': key}));
  }

  static Future<void> clearVidaaCertificate() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_vidaaCertKey);
  }
}
