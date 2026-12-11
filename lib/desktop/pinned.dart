import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Tiny in-memory + persisted set of pinned bundle IDs. Notifies listeners
/// when changed so the home screen can re-render.
class PinnedApps extends ChangeNotifier {
  PinnedApps._();
  static final PinnedApps instance = PinnedApps._();

  static const String _prefsKey = 'pinned_bundle_ids_v1';

  final Set<String> _ids = <String>{};
  bool _loaded = false;

  bool get loaded => _loaded;
  Set<String> get ids => Set<String>.unmodifiable(_ids);

  bool isPinned(String bundleId) => _ids.contains(bundleId);

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_prefsKey) ?? const <String>[];
    _ids
      ..clear()
      ..addAll(raw);
    _loaded = true;
    notifyListeners();
  }

  Future<void> toggle(String bundleId) async {
    if (_ids.contains(bundleId)) {
      _ids.remove(bundleId);
    } else {
      _ids.add(bundleId);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_prefsKey, _ids.toList());
  }
}
