import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'build_shortcut.dart';
import 'build_shortcuts_discovery.dart';
import 'models.dart';

/// Persisted springboard of **frequently built** projects.
class BuildShortcutsStore extends ChangeNotifier {
  BuildShortcutsStore._();
  static final BuildShortcutsStore instance = BuildShortcutsStore._();

  static const String _prefsKey = 'build_shortcuts_v1';

  final List<BuildShortcut> _items = <BuildShortcut>[];
  bool _loaded = false;

  bool get loaded => _loaded;
  List<BuildShortcut> get items => List<BuildShortcut>.unmodifiable(_items);

  bool containsRoot(String projectRoot, BuildShortcutPlatform platform) {
    final String norm = _norm(projectRoot);
    return _items.any(
      (BuildShortcut s) =>
          _norm(s.projectRoot) == norm && s.platform == platform,
    );
  }

  Future<void> load() async {
    if (_loaded) return;
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? raw = prefs.getString(_prefsKey);
    _items.clear();
    if (raw != null && raw.isNotEmpty) {
      try {
        final Object? decoded = jsonDecode(raw);
        if (decoded is List<dynamic>) {
          for (final dynamic e in decoded) {
            if (e is! Map<String, dynamic>) continue;
            final BuildShortcut? s = BuildShortcut.fromJson(e);
            if (s == null) continue;
            if (!Directory(s.projectRoot).existsSync()) continue;
            _items.add(s);
          }
        }
      } catch (_) {/* ignore corrupt prefs */}
    }
    _loaded = true;
    notifyListeners();
  }

  Future<BuildShortcut?> addProject({
    required FlutterProject project,
    required BuildShortcutPlatform platform,
    String? label,
  }) async {
    return addRoot(
      projectRoot: project.rootPath,
      platform: platform,
      label: label ?? project.productName,
    );
  }

  Future<BuildShortcut?> addRoot({
    required String projectRoot,
    required BuildShortcutPlatform platform,
    String? label,
  }) async {
    await load();
    final String norm = _norm(projectRoot);
    if (!Directory(norm).existsSync()) return null;
    if (containsRoot(norm, platform)) {
      return _items.firstWhere(
        (BuildShortcut s) =>
            _norm(s.projectRoot) == norm && s.platform == platform,
      );
    }
    final BuildShortcut shortcut = BuildShortcut(
      id: '${platform.name}_${norm.hashCode}_${DateTime.now().millisecondsSinceEpoch}',
      projectRoot: norm,
      label: (label?.trim().isNotEmpty == true)
          ? label!.trim()
          : norm.split('/').last,
      platform: platform,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _items.insert(0, shortcut);
    await _persist();
    notifyListeners();
    return shortcut;
  }

  /// Accepts a dropped folder path (Flutter root or parent with nested app).
  Future<BuildShortcut?> addFromDroppedPath({
    required String droppedPath,
    required BuildShortcutPlatform platform,
  }) async {
    final FlutterProject? project =
        await BuildShortcutsDiscovery.resolveProjectFromPath(droppedPath);
    if (project == null) return null;
    return addProject(project: project, platform: platform);
  }

  Future<void> remove(String id) async {
    await load();
    _items.removeWhere((BuildShortcut s) => s.id == id);
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode(_items.map((BuildShortcut s) => s.toJson()).toList()),
    );
  }

  static String _norm(String path) {
    try {
      return Directory(path.trim()).resolveSymbolicLinksSync();
    } catch (_) {
      return path.trim();
    }
  }
}
