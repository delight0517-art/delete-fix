/// User-pinned **one-tap build & install** shortcut (springboard tile).
enum BuildShortcutPlatform {
  iphone('iPhone', 'phone_iphone_rounded'),
  android('Android', 'android_rounded'),
  mac('Mac', 'desktop_mac_rounded');

  const BuildShortcutPlatform(this.label, this.iconName);
  final String label;
  final String iconName;

  static BuildShortcutPlatform? tryParse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    for (final BuildShortcutPlatform p in BuildShortcutPlatform.values) {
      if (p.name == raw) return p;
    }
    return null;
  }
}

class BuildShortcut {
  const BuildShortcut({
    required this.id,
    required this.projectRoot,
    required this.label,
    required this.platform,
    required this.createdAtMs,
  });

  final String id;
  final String projectRoot;
  final String label;
  final BuildShortcutPlatform platform;
  final int createdAtMs;

  String get folderName {
    final List<String> parts =
        projectRoot.split('/').where((String s) => s.isNotEmpty).toList();
    return parts.isEmpty ? projectRoot : parts.last;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'projectRoot': projectRoot,
        'label': label,
        'platform': platform.name,
        'createdAtMs': createdAtMs,
      };

  static BuildShortcut? fromJson(Map<String, dynamic> json) {
    final String? id = json['id'] as String?;
    final String? root = json['projectRoot'] as String?;
    if (id == null || id.isEmpty || root == null || root.isEmpty) return null;
    final BuildShortcutPlatform? platform =
        BuildShortcutPlatform.tryParse(json['platform'] as String?);
    if (platform == null) return null;
    return BuildShortcut(
      id: id,
      projectRoot: root,
      label: (json['label'] as String?)?.trim().isNotEmpty == true
          ? (json['label'] as String).trim()
          : root.split('/').last,
      platform: platform,
      createdAtMs: (json['createdAtMs'] as int?) ??
          DateTime.now().millisecondsSinceEpoch,
    );
  }

  BuildShortcut copyWith({
    String? label,
    BuildShortcutPlatform? platform,
  }) {
    return BuildShortcut(
      id: id,
      projectRoot: projectRoot,
      label: label ?? this.label,
      platform: platform ?? this.platform,
      createdAtMs: createdAtMs,
    );
  }
}
