import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class IosInstallPreference {
  const IosInstallPreference({
    required this.name,
    required this.bundleId,
    required this.projectRoot,
  });

  final String name;
  final String bundleId;
  final String projectRoot;

  Map<String, String> toJson() => <String, String>{
    'name': name,
    'bundleId': bundleId,
    'projectRoot': projectRoot,
  };

  factory IosInstallPreference.fromJson(Map<String, dynamic> json) =>
      IosInstallPreference(
        name: json['name'] as String? ?? '',
        bundleId: json['bundleId'] as String? ?? '',
        projectRoot: json['projectRoot'] as String? ?? '',
      );
}

class IosInstallPreferences {
  IosInstallPreferences._();

  static const String _key = 'df_ai_ios_install_preferences_v1';

  static Future<List<IosInstallPreference>> load() async {
    final String? raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null || raw.isEmpty) return <IosInstallPreference>[];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (Map<dynamic, dynamic> row) =>
                IosInstallPreference.fromJson(Map<String, dynamic>.from(row)),
          )
          .where(
            (IosInstallPreference app) =>
                app.name.isNotEmpty &&
                app.bundleId.isNotEmpty &&
                app.projectRoot.isNotEmpty,
          )
          .toList(growable: false);
    } on Object {
      return <IosInstallPreference>[];
    }
  }

  /// Returns a remembered source root only when this bundle ID maps to one
  /// distinct project. An ambiguous bundle ID must never pick a project by
  /// recency because a repair rebuild replaces the installed app.
  static Future<String?> uniqueProjectRootForBundleId(String bundleId) async {
    final String wanted = bundleId.trim();
    if (wanted.isEmpty) return null;
    final Set<String> roots = (await load())
        .where((IosInstallPreference app) => app.bundleId == wanted)
        .map((IosInstallPreference app) => app.projectRoot.trim())
        .where((String root) => root.isNotEmpty)
        .toSet();
    return roots.length == 1 ? roots.single : null;
  }

  static Future<void> add(Iterable<IosInstallPreference> apps) async {
    final List<IosInstallPreference> existing = await load();
    final Map<String, IosInstallPreference> merged =
        <String, IosInstallPreference>{
          for (final IosInstallPreference app in existing)
            '${app.bundleId}\n${app.projectRoot}': app,
        };
    for (final IosInstallPreference app in apps) {
      if (app.name.isEmpty || app.bundleId.isEmpty || app.projectRoot.isEmpty) {
        continue;
      }
      merged['${app.bundleId}\n${app.projectRoot}'] = app;
    }
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode(
        merged.values.map((IosInstallPreference app) => app.toJson()).toList(),
      ),
    );
  }
}
