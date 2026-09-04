import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User-added "main" folders that the project scanner should always walk.
///
/// The user drops a folder onto the Mac tab (e.g. `~/Desktop/Cursor projects`),
/// and from then on every Mac app card will show whether one of the projects
/// inside that root produced it.
class SourceRoots extends ChangeNotifier {
  SourceRoots._();
  static final SourceRoots instance = SourceRoots._();

  static const String _prefsKey = 'source_roots_v1';

  final Set<String> _roots = <String>{};
  bool _loaded = false;

  bool get loaded => _loaded;
  List<String> get roots => _roots.toList()..sort();

  /// Finder / drag-and-drop may yield `file:///...`, `%20`, or trailing `/`.
  /// Resolving symlinks keeps the same physical tree registered once.
  static String normalizeDroppedPath(String raw) {
    String s = raw.trim();
    if (s.isEmpty) return s;
    if (s.startsWith('file:')) {
      try {
        s = Uri.parse(s).toFilePath();
      } catch (_) {
        // keep s
      }
    }
    while (s.length > 1 && (s.endsWith('/') || s.endsWith(r'\'))) {
      s = s.substring(0, s.length - 1);
    }
    try {
      final Directory d = Directory(s);
      if (d.existsSync()) {
        return d.resolveSymbolicLinksSync();
      }
    } catch (_) {
      // Broken symlink or permission — return trimmed path for exists check.
    }
    return s;
  }

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final String? raw = prefs.getString(_prefsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final List<dynamic> decoded = jsonDecode(raw) as List<dynamic>;
        for (final dynamic v in decoded) {
          if (v is! String) continue;
          final String n = normalizeDroppedPath(v);
          if (Directory(n).existsSync()) {
            _roots.add(n);
          }
        }
      } catch (_) {/* ignore */}
    }
    _loaded = true;
    notifyListeners();
  }

  /// Returns true if this added a new root (false when already present).
  Future<bool> add(String path) async {
    await load();
    final String clean = normalizeDroppedPath(path);
    if (!Directory(clean).existsSync()) return false;
    for (final String r in _roots) {
      if (normalizeDroppedPath(r) == clean) {
        return false;
      }
    }
    _roots.add(clean);
    await _persist();
    notifyListeners();
    return true;
  }

  Future<void> remove(String path) async {
    final String clean = normalizeDroppedPath(path);
    final int before = _roots.length;
    _roots.removeWhere((String r) => normalizeDroppedPath(r) == clean);
    if (_roots.length != before) {
      await _persist();
      notifyListeners();
    }
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(_roots.toList()));
  }
}
