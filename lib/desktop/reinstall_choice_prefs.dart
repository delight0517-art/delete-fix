import 'package:shared_preferences/shared_preferences.dart';

/// Remembers the user's "덮어쓰기 vs 별도 앱" choice for the iPhone reinstall
/// dialog ([desktop_home.dart]'s `_reinstall`) so they can skip re-answering
/// it on every reinstall for 30 days.
class ReinstallChoicePrefs {
  ReinstallChoicePrefs._();

  static const String _kSibling = 'df_reinstall_default_sibling_v1';
  static const String _kExpiresAt = 'df_reinstall_default_expires_at_v1';
  static const Duration ttl = Duration(days: 30);

  /// Returns the remembered "install as sibling app?" default, or `null` if
  /// none is set or it has expired (30 days since it was saved).
  static Future<bool?> getDefault() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    final int? expiresAtMs = p.getInt(_kExpiresAt);
    if (expiresAtMs == null) return null;
    if (DateTime.now().millisecondsSinceEpoch >= expiresAtMs) {
      await clear();
      return null;
    }
    return p.getBool(_kSibling);
  }

  /// Saves [asSibling] as the default for the next 30 days.
  static Future<void> setDefault(bool asSibling) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setBool(_kSibling, asSibling);
    await p.setInt(
      _kExpiresAt,
      DateTime.now().add(ttl).millisecondsSinceEpoch,
    );
  }

  static Future<void> clear() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.remove(_kSibling);
    await p.remove(_kExpiresAt);
  }
}
