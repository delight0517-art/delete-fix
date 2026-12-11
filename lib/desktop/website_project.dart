import 'dart:convert';
import 'dart:io';

/// A Node/npm website root (`package.json` with `dev` or `start` script).
class WebsiteProject {
  const WebsiteProject({
    required this.rootPath,
    required this.folderName,
    required this.displayName,
    required this.devCommand,
    required this.versionLabel,
  });

  final String rootPath;
  final String folderName;
  final String displayName;
  final String devCommand;
  final String versionLabel;
}

Future<String?> readPackageJsonVersionLabel(String projectRoot) async {
  final File f = File('$projectRoot/package.json');
  if (!await f.exists()) return null;
  try {
    final Map<String, dynamic> json =
        jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    final Object? v = json['version'];
    if (v == null) return null;
    final String s = '$v'.trim();
    return s.isEmpty ? null : s;
  } catch (_) {
    return null;
  }
}

/// Parses [root] when it has a runnable npm script.
Future<WebsiteProject?> websiteProjectFromRoot(String root) async {
  final File pkg = File('$root/package.json');
  if (!await pkg.exists()) return null;

  Map<String, dynamic> json;
  try {
    json = jsonDecode(await pkg.readAsString()) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }

  String? devCommand;
  final Object? scripts = json['scripts'];
  if (scripts is Map) {
    if (scripts['dev'] != null) {
      devCommand = 'npm run dev';
    } else if (scripts['start'] != null) {
      devCommand = 'npm run start';
    }
  }
  if (devCommand == null) return null;

  final String folder = root.replaceAll('\\', '/').split('/').last;
  final Object? name = json['name'];
  final String display =
      name is String && name.trim().isNotEmpty ? name.trim() : folder;
  final String version =
      (json['version'] is String && '${json['version']}'.trim().isNotEmpty)
          ? '${json['version']}'.trim()
          : '?';

  return WebsiteProject(
    rootPath: root,
    folderName: folder,
    displayName: display,
    devCommand: devCommand,
    versionLabel: version,
  );
}
