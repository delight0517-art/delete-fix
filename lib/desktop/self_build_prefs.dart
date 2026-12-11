import 'package:shared_preferences/shared_preferences.dart';

/// Remembers the **Delete Fix** source checkout so the user can run
/// `scripts/build_release.sh` from the app without typing the path each time.
class SelfBuildPrefs {
  SelfBuildPrefs._();

  static const String _kRepoRoot = 'delete_fix_self_repo_root_v1';

  static Future<String?> getRepoRoot() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    return p.getString(_kRepoRoot);
  }

  static Future<void> setRepoRoot(String path) async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setString(_kRepoRoot, path);
  }

  static Future<void> clearRepoRoot() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.remove(_kRepoRoot);
  }
}
