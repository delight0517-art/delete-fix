import 'dart:convert';
import 'dart:io';

import 'apple_xcodebuild_policy.dart';
import 'models.dart';
import 'native_terminal_build_destination.dart';

/// Discovered Xcode workspace / project at the root of a scanned folder.
class NativeXcodeLayout {
  NativeXcodeLayout({this.workspacePath, this.projectPath});

  /// Mutually exclusive primary: workspace wins when both exist.
  final String? workspacePath;
  final String? projectPath;

  bool get hasWorkspace =>
      workspacePath != null && workspacePath!.isNotEmpty;
}

/// True when [pbxproj] is a macOS host app (not iPhone-only).
bool pbxprojLooksMacHostOnly(String pbxText) {
  final bool hasMac = RegExp(r'SDKROOT\s*=\s*macosx').hasMatch(pbxText) ||
      RegExp(r'SUPPORTED_PLATFORMS\s*=\s*macosx').hasMatch(pbxText);
  final bool hasIos = RegExp(r'SDKROOT\s*=\s*iphoneos').hasMatch(pbxText) ||
      RegExp(r'SUPPORTED_PLATFORMS\s*=\s*iphoneos').hasMatch(pbxText);
  return hasMac && !hasIos;
}

/// Finds a nested `.xcodeproj` whose `project.pbxproj` is macOS-only (e.g.
/// `VeliMac/VeliMac.xcodeproj` next to an iOS-only umbrella workspace).
Future<String?> findMacOnlyNativeXcodeProject(String rootPath) async {
  final List<String> projects = await _listXcodeProjectBundles(rootPath);
  String? best;
  var bestScore = -1;
  for (final String proj in projects) {
    final File pbx = File('$proj/project.pbxproj');
    if (!await pbx.exists()) continue;
    String text;
    try {
      text = await pbx.readAsString();
    } catch (_) {
      continue;
    }
    if (!pbxprojLooksMacHostOnly(text)) continue;
    var score = 0;
    final String lower = proj.toLowerCase();
    if (lower.contains('mac')) score += 4;
    if (lower.contains('macos')) score += 2;
    try {
      final DateTime m = await pbx.lastModified();
      score += (m.millisecondsSinceEpoch ~/ 1000000000).clamp(0, 3);
    } catch (_) {}
    if (score > bestScore) {
      bestScore = score;
      best = proj;
    }
  }
  return best;
}

Future<List<String>> _listXcodeProjectBundles(
  String rootPath, {
  int maxHits = 12,
  int maxDepth = 5,
}) async {
  final List<String> out = <String>[];
  Future<void> walk(Directory dir, int depth) async {
    if (out.length >= maxHits || depth > maxDepth) return;
    try {
      await for (final FileSystemEntity entity in dir.list(followLinks: false)) {
        if (out.length >= maxHits) break;
        if (entity is! Directory) continue;
        final String name = entity.path.split('/').last;
        if (name.endsWith('.xcodeproj')) {
          out.add(entity.path);
          continue;
        }
        if (name.startsWith('.')) continue;
        if (const <String>{
          'build',
          'DerivedData',
          'Pods',
          'node_modules',
          'Carthage',
          '.dart_tool',
        }.contains(name)) {
          continue;
        }
        await walk(entity, depth + 1);
      }
    } on FileSystemException {
      // ignore unreadable subtrees
    }
  }

  final Directory root = Directory(rootPath);
  if (await root.exists()) await walk(root, 0);
  return out;
}

/// Picks the Xcode layout for [destination]. On the **Mac** tab, prefers a
/// sibling macOS-only `.xcodeproj` over an umbrella workspace that only lists
/// the iOS app (e.g. `Blocker_Xcode.xcworkspace` → Veli, plus `VeliMac.xcodeproj`).
Future<NativeXcodeLayout?> resolveNativeXcodeLayout(
  String rootPath, {
  NativeTerminalBuildDestination destination =
      NativeTerminalBuildDestination.iosDevice,
}) async {
  if (destination == NativeTerminalBuildDestination.macHost) {
    final String? macProj = await findMacOnlyNativeXcodeProject(rootPath);
    if (macProj != null) {
      return NativeXcodeLayout(projectPath: macProj, workspacePath: null);
    }
  }
  return discoverNativeXcodeLayout(rootPath);
}

/// Finds `.xcworkspace` or `.xcodeproj` directly under [rootPath].
NativeXcodeLayout? discoverNativeXcodeLayout(String rootPath) {
  String? ws;
  String? proj;
  try {
    for (final FileSystemEntity e in Directory(rootPath).listSync()) {
      if (e is! Directory) continue;
      final String p = e.path;
      if (p.endsWith('.xcworkspace')) {
        ws ??= p;
      } else if (p.endsWith('.xcodeproj')) {
        proj ??= p;
      }
    }
  } on FileSystemException {
    return null;
  }
  if (ws == null && proj == null) return null;
  return NativeXcodeLayout(workspacePath: ws, projectPath: proj);
}

/// `project.pbxproj` used for [PRODUCT_BUNDLE_IDENTIFIER] patching: prefers
/// [NativeXcodeLayout.projectPath]; if only a workspace exists, reads
/// `contents.xcworkspacedata` for the first `group:…/*.xcodeproj` reference.
Future<File?> resolveNativeMainPbxproj({
  required NativeXcodeLayout layout,
  String? productNameHint,
}) async {
  if (layout.projectPath != null) {
    final File f = File('${layout.projectPath}/project.pbxproj');
    if (await f.exists()) return f;
  }
  final String? ws = layout.workspacePath;
  if (ws == null) return null;
  final File pdata = File('$ws/contents.xcworkspacedata');
  if (!await pdata.exists()) return null;
  final String xm = await pdata.readAsString();
  final RegExp re = RegExp(
    r'location\s*=\s*"group:([^"]+\.xcodeproj)"',
    caseSensitive: false,
  );
  final List<RegExpMatch> matches = re.allMatches(xm).toList();
  if (matches.isEmpty) return null;
  final String wsParent = Directory(ws).parent.path;

  Future<File?> pick(String rel) async {
    final String norm = rel.trim();
    final File f = File('$wsParent/$norm/project.pbxproj');
    return await f.exists() ? f : null;
  }

  if (productNameHint != null && productNameHint.isNotEmpty) {
    final String h = productNameHint.toLowerCase();
    for (final RegExpMatch m in matches) {
      final String rel = m.group(1)!.trim();
      if (rel.toLowerCase().contains(h)) {
        final File? f = await pick(rel);
        if (f != null) return f;
      }
    }
  }
  for (final RegExpMatch m in matches) {
    final File? f = await pick(m.group(1)!);
    if (f != null) return f;
  }
  return null;
}

/// Parses `xcodebuild -list -json` output for scheme names.
List<String> parseXcodebuildListSchemes(String jsonText) {
  try {
    final Object? decoded = jsonDecode(jsonText);
    if (decoded is! Map<String, dynamic>) return const <String>[];
    for (final String key in <String>['workspace', 'project']) {
      final Object? node = decoded[key];
      if (node is Map<String, dynamic>) {
        final Object? schemes = node['schemes'];
        if (schemes is List<dynamic>) {
          return schemes.map((dynamic e) => '$e').toList();
        }
      }
    }
  } catch (_) {
    return const <String>[];
  }
  return const <String>[];
}

/// Extension / proxy / widget schemes — not the host .app users run.
bool isLikelyExtensionSchemeName(String scheme) {
  final String t = scheme.toLowerCase();
  return t.contains('proxy') ||
      t.contains('extension') ||
      t.contains('widget') ||
      t.contains('notification') ||
      t.contains('watch') ||
      t.contains('intent') ||
      t.endsWith('appex');
}

/// Picks a non-test **host app** scheme; prefers [productHint] when it matches.
String? pickSchemeName(List<String> schemes, {String? productHint}) {
  if (schemes.isEmpty) return null;
  bool boring(String s) {
    final String t = s.toLowerCase();
    return t.contains('test') || t.endsWith('tests') || t.contains('uitest');
  }

  final List<String> good =
      schemes.where((String s) => !boring(s)).toList();
  final List<String> pool = good.isNotEmpty ? good : schemes;
  final List<String> hostApps =
      pool.where((String s) => !isLikelyExtensionSchemeName(s)).toList();
  final List<String> pickPool = hostApps.isNotEmpty ? hostApps : pool;

  if (productHint != null && productHint.isNotEmpty) {
    final String h = productHint.toLowerCase();
    for (final String s in pickPool) {
      if (s.toLowerCase() == h) return s;
    }
    for (final String s in pickPool) {
      if (s.toLowerCase().contains(h)) return s;
    }
  }
  for (final String s in pickPool) {
    if (s.toLowerCase().contains('mac')) return s;
  }
  return pickPool.first;
}

/// Base name for `Scheme.app` post-build (e.g. `Veli` from scheme `Veli`).
String? hostAppNameFromScheme(String? scheme) {
  if (scheme == null || scheme.isEmpty) return null;
  if (isLikelyExtensionSchemeName(scheme)) return null;
  return scheme;
}

/// Reads `CFBundleIdentifier` from a built iOS `.app` tree.
Future<String?> readIosAppBundleIdentifier(String appPath) async {
  final File plist = File('$appPath/Info.plist');
  if (!await plist.exists()) return null;
  final ProcessResult r = await Process.run(
    'plutil',
    <String>['-extract', 'CFBundleIdentifier', 'raw', plist.path],
    runInShell: false,
  );
  if (r.exitCode != 0) return null;
  final String s = r.stdout.toString().trim();
  return s.isEmpty ? null : s;
}

/// Runs `xcodebuild -list -json` and returns schemes (empty on failure).
Future<List<String>> listXcodeSchemes({
  required String workingDirectory,
  required NativeXcodeLayout layout,
  void Function(String message)? onFailure,
}) async {
  final List<String> args = <String>['-list', '-json'];
  if (layout.hasWorkspace) {
    args.insertAll(0, <String>['-workspace', layout.workspacePath!]);
  } else if (layout.projectPath != null) {
    args.insertAll(0, <String>['-project', layout.projectPath!]);
  } else {
    return const <String>[];
  }
  final ProcessResult r = await Process.run(
    'xcodebuild',
    args,
    workingDirectory: workingDirectory,
    runInShell: false,
  );
  if (r.exitCode != 0) {
    final String details = <String>[
      r.stderr.toString().trim(),
      r.stdout.toString().trim(),
    ].where((String value) => value.isNotEmpty).join('\n');
    final String excerpt = details.length <= 1200
        ? details
        : '${details.substring(0, 1200)}…';
    onFailure?.call(
      'xcodebuild -list 실패 (exit ${r.exitCode})'
      '${excerpt.isEmpty ? '' : ':\n$excerpt'}',
    );
    return const <String>[];
  }
  return parseXcodebuildListSchemes(r.stdout.toString());
}

/// Repairs missing Capacitor local packages and generated iOS resources before
/// Xcode enumerates schemes. Capacitor's local Swift packages live in
/// node_modules, so Xcode otherwise reports dependency failure as no schemes.
Future<void> prepareCapacitorIosProject({
  required String projectRoot,
  required void Function(String line) logLine,
}) async {
  final File packageSwift = File('$projectRoot/CapApp-SPM/Package.swift');
  if (!await packageSwift.exists()) return;

  final String packageText = await packageSwift.readAsString();
  final List<String> localNodePackages = RegExp(
    r'\.package\([^)]*path:\s*"([^"]*node_modules[^"]*)"[^)]*\)',
    dotAll: true,
  ).allMatches(packageText).map((RegExpMatch match) => match.group(1)!).toList();
  final List<String> missing = localNodePackages
      .map((String path) => '${packageSwift.parent.path}/$path')
      .where((String path) => !Directory(path).existsSync())
      .toList();
  Directory? packageRoot = _findCapacitorPackageRoot(projectRoot);

  if (missing.isNotEmpty) {
    if (packageRoot == null) {
      logLine('✗ Capacitor 의존성이 없고 package-lock.json도 찾지 못했어요.');
      throw StateError('native_ios_terminal: capacitor_dependencies_missing');
    }
    logLine('▌ Capacitor 의존성 누락 감지 · 잠금 파일 기준 npm ci 복구');
    final ProcessResult result = await _runCapacitorCommand(
      'npm',
      <String>['ci', '--no-audit', '--no-fund'],
      packageRoot.path,
    );
    if (result.exitCode != 0) {
      _logCapacitorCommandFailure(logLine, 'npm ci', result);
      throw StateError('native_ios_terminal: capacitor_npm_ci_failed');
    }
  }

  if (packageRoot == null) return;
  final bool hasWebAssets =
      await File('$projectRoot/App/public/index.html').exists();
  final bool hasNativeConfig =
      await File('$projectRoot/App/capacitor.config.json').exists();
  if (hasWebAssets && hasNativeConfig) return;

  logLine('▌ Capacitor iOS 리소스 누락 감지 · 현재 www로 cap sync ios');
  final ProcessResult sync = await _runCapacitorCommand(
    'npx',
    <String>['cap', 'sync', 'ios'],
    packageRoot.path,
  );
  if (sync.exitCode != 0) {
    _logCapacitorCommandFailure(logLine, 'npx cap sync ios', sync);
    throw StateError('native_ios_terminal: capacitor_sync_failed');
  }
}

Directory? _findCapacitorPackageRoot(String projectRoot) {
  Directory current = Directory(projectRoot).absolute;
  while (true) {
    final String path = current.path;
    if (File('$path/package.json').existsSync() &&
        File('$path/package-lock.json').existsSync() &&
        File('$path/capacitor.config.json').existsSync()) {
      return current;
    }
    final Directory parent = current.parent;
    if (parent.path == path) return null;
    current = parent;
  }
}

Future<ProcessResult> _runCapacitorCommand(
  String executable,
  List<String> arguments,
  String workingDirectory,
) {
  final Map<String, String> environment =
      Map<String, String>.from(Platform.environment);
  environment['PATH'] =
      '/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:${environment['PATH'] ?? ''}';
  return Process.run(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    environment: environment,
    runInShell: false,
  );
}

void _logCapacitorCommandFailure(
  void Function(String line) logLine,
  String command,
  ProcessResult result,
) {
  final String details = <String>[
    result.stderr.toString().trim(),
    result.stdout.toString().trim(),
  ].where((String value) => value.isNotEmpty).join('\n');
  final String excerpt = details.length <= 1200
      ? details
      : '${details.substring(0, 1200)}…';
  logLine('✗ $command 실패 (exit ${result.exitCode})${excerpt.isEmpty ? '' : ':\n$excerpt'}');
}

/// Where we put Xcode derived data so Delete Fix can find `.app` outputs.
String derivedDataPathForDeleteFix(String projectRoot) =>
    '$projectRoot/build/DeleteFixNativeDerivedData';

/// Newest host `.app` under [dir], skipping iOS device bundles.
Future<String?> findNewestMacAppUnder(Directory dir) async {
  if (!await dir.exists()) return null;
  DateTime newest = DateTime.fromMillisecondsSinceEpoch(0);
  String? path;
  try {
    await for (final FileSystemEntity e in dir.list(recursive: true)) {
      if (e is! Directory || !e.path.endsWith('.app')) continue;
      if (e.path.contains('iphoneos') || e.path.contains('.appex')) continue;
      try {
        final DateTime m = (await e.stat()).modified;
        if (m.isAfter(newest)) {
          newest = m;
          path = e.path;
        }
      } catch (_) {}
    }
  } catch (_) {}
  return path;
}

/// Recursively finds the newest `*.app` under [dir].
Future<String?> findNewestAppUnder(Directory dir) async {
  if (!await dir.exists()) return null;
  DateTime newest = DateTime.fromMillisecondsSinceEpoch(0);
  String? path;
  try {
    await for (final FileSystemEntity e in dir.list(recursive: true)) {
      if (e is! Directory) continue;
      if (!e.path.endsWith('.app')) continue;
      try {
        final DateTime m = (await e.stat()).modified;
        if (m.isAfter(newest)) {
          newest = m;
          path = e.path;
        }
      } catch (_) {}
    }
  } catch (_) {}
  return path;
}

/// Builds a native Apple target with Release configuration.
/// Destination and signing follow [AppleXcodebuildPolicy] (iOS vs Mac, entitlements).
Future<int> runXcodebuildMacRelease({
  required String projectRoot,
  required NativeXcodeLayout layout,
  required String scheme,
  required void Function(String line) logLine,
}) async {
  final String dd = derivedDataPathForDeleteFix(projectRoot);
  final AppleXcodebuildPlan plan =
      await AppleXcodebuildPolicy.planForNativeProject(
    projectRoot: projectRoot,
    layout: layout,
    destination: NativeTerminalBuildDestination.macHost,
  );
  for (final String echo in plan.terminalEchoLines) {
    logLine('▌ $echo');
  }
  final List<String> args = AppleXcodebuildPolicy.fullNativeReleaseArgs(
    layout: layout,
    scheme: scheme,
    derivedDataPath: dd,
    plan: plan,
  );
  logLine('▌ xcodebuild ${args.join(' ')}');
  final Process proc = await Process.start(
    'xcodebuild',
    args,
    workingDirectory: projectRoot,
    runInShell: false,
  );
  final String out = await proc.stdout.transform(utf8.decoder).join();
  final String err = await proc.stderr.transform(utf8.decoder).join();
  for (final String line in const LineSplitter().convert(out)) {
    if (line.trim().isNotEmpty) logLine(line);
  }
  for (final String line in const LineSplitter().convert(err)) {
    if (line.trim().isNotEmpty) logLine(line);
  }
  return await proc.exitCode;
}

/// Builds for **generic iOS device** (same class of output Flutter uses for
/// physical install). Signing must already work in Xcode for this to succeed.
Future<int> runXcodebuildIosDeviceRelease({
  required String projectRoot,
  required NativeXcodeLayout layout,
  required String scheme,
  required void Function(String line) logLine,
}) async {
  final String dd = derivedDataPathForDeleteFix(projectRoot);
  final List<String> args = <String>[
    if (layout.hasWorkspace) ...<String>['-workspace', layout.workspacePath!],
    if (!layout.hasWorkspace && layout.projectPath != null)
      ...<String>['-project', layout.projectPath!],
    '-scheme',
    scheme,
    '-configuration',
    'Release',
    '-destination',
    'generic/platform=iOS',
    '-derivedDataPath',
    dd,
    '-allowProvisioningUpdates',
    // Pair flag: allows xcodebuild to register *this Mac* (or iPhone) as a
    // development device in the Apple Developer account when not yet
    // listed. Without this, automatic signing fails on the first build
    // from a new account with: 'Device "<name>" isn't registered in your
    // developer account.'
    '-allowProvisioningDeviceRegistration',
    'build',
  ];
  logLine('▌ xcodebuild ${args.join(' ')}');
  final Process proc = await Process.start(
    'xcodebuild',
    args,
    workingDirectory: projectRoot,
    runInShell: false,
  );
  final String out = await proc.stdout.transform(utf8.decoder).join();
  final String err = await proc.stderr.transform(utf8.decoder).join();
  for (final String line in const LineSplitter().convert(out)) {
    if (line.trim().isNotEmpty) logLine(line);
  }
  for (final String line in const LineSplitter().convert(err)) {
    if (line.trim().isNotEmpty) logLine(line);
  }
  return await proc.exitCode;
}

/// True when [kind] is something we can drive with `xcodebuild` from the
/// project root (workspace / project / SwiftPM folder with Xcode metadata).
bool isNativeAppleBuildableKind(ProjectKind kind) {
  switch (kind) {
    case ProjectKind.xcode:
    case ProjectKind.xcworkspace:
    case ProjectKind.swiftPm:
      return true;
    case ProjectKind.flutter:
    case ProjectKind.unknown:
      return false;
  }
}
