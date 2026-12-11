import 'dart:convert';
import 'dart:io';

import 'devicectl_cli.dart';
import 'models.dart';
import 'project_display_name.dart';

/// Wrapper around `xcrun devicectl ...` for talking to a connected iPhone.
class DeviceCtl {
  const DeviceCtl();

  /// Lists files on the device for a given domain.
  /// `domainType` is one of: `systemCrashLogs`, `appDataContainer`,
  /// `appGroupDataContainer`, `temporary`.
  ///
  /// [subdirectory] limits listing to a path inside the domain (see
  /// `devicectl device info files --subdirectory`). [recurse] maps to
  /// `--recurse` / `--no-recurse` (CLI default is recurse).
  Future<List<DeviceFile>> listFiles({
    required String deviceId,
    required String domainType,
    String? domainIdentifier,
    String? subdirectory,
    bool recurse = true,
  }) async {
    final args = <String>[
      'device',
      'info',
      'files',
      '--device',
      deviceId,
      '--domain-type',
      domainType,
      '--json-output',
      '-',
    ];
    if (subdirectory != null && subdirectory.isNotEmpty) {
      args
        ..add('--subdirectory')
        ..add(subdirectory);
    }
    args.add(recurse ? '--recurse' : '--no-recurse');
    if (domainIdentifier != null) {
      args
        ..add('--domain-identifier')
        ..add(domainIdentifier);
    }
    final ProcessResult result = await DevicectlCli.run(
      args,
      timeout: const Duration(seconds: 55),
    );
    if (result.exitCode != 0) {
      throw Exception(_errorText(result));
    }
    final parsed = jsonDecode(result.stdout.toString()) as Map<String, dynamic>;
    final raw = (parsed['result']?['files'] as List<dynamic>?) ?? const [];
    return raw
        .map((dynamic f) => DeviceFile.fromJson(f as Map<String, dynamic>))
        .toList();
  }

  /// Downloads a single file from the device into [destinationPath].
  Future<void> copyFromDevice({
    required String deviceId,
    required String domainType,
    String? domainIdentifier,
    required String source,
    required String destinationPath,
  }) async {
    final args = <String>[
      'device',
      'copy',
      'from',
      '--device',
      deviceId,
      '--domain-type',
      domainType,
      if (domainIdentifier != null) ...<String>[
        '--domain-identifier',
        domainIdentifier,
      ],
      '--source',
      source,
      '--destination',
      destinationPath,
    ];
    final ProcessResult result = await DevicectlCli.run(
      args,
      timeout: const Duration(seconds: 600),
    );
    if (result.exitCode != 0) {
      throw Exception(_errorText(result));
    }
  }

  /// Local path for one sandbox file, preserving nested paths under [root].
  String destinationPathForAppDataFile(String root, DeviceFile f) {
    final rel = f.relativePath.isNotEmpty ? f.relativePath : f.name;
    final safe = _safeRelativePathForLocalFile(rel, fallbackName: f.name);
    return _joinPosixPaths(root, safe);
  }

  /// Copies every **file** under the app's sandbox (`appDataContainer`) to
  /// [destinationRoot], preserving relative paths. Skips directory entries
  /// from the listing (directories are created as needed for files).
  ///
  /// This is the closest Apple exposes to a per-app "backup" over USB /
  /// CoreDevice: it includes Documents, Library (databases, plist prefs,
  /// caches the app stored), tmp, etc. **App Store builds** usually block
  /// this domain entirely; only apps installed for development tend to work.
  ///
  /// First tries a single `devicectl` directory receive (`--source .`);
  /// if that fails, copies file-by-file (slower but more compatible).
  Future<AppSandboxBackupResult> backupAppSandboxToDirectory({
    required String deviceId,
    required String bundleId,
    required String destinationRoot,
    void Function(int completed, int total, String relativePath)? onProgress,
  }) async {
    final root = destinationRoot.replaceAll(RegExp(r'/+$'), '');
    await Directory(root).create(recursive: true);

    final ProcessResult dirCopy = await DevicectlCli.run(<String>[
      'device',
      'copy',
      'from',
      '--device',
      deviceId,
      '--domain-type',
      'appDataContainer',
      '--domain-identifier',
      bundleId,
      '--source',
      '.',
      '--destination',
      root,
    ], timeout: const Duration(seconds: 600));
    if (dirCopy.exitCode == 0) {
      return AppSandboxBackupResult(
        mode: AppSandboxBackupMode.singleDirectoryCopy,
        destinationPath: root,
        fileCount: null,
      );
    }

    final listed = await listFiles(
      deviceId: deviceId,
      domainType: 'appDataContainer',
      domainIdentifier: bundleId,
      recurse: true,
    );
    final files = listed
        .where((DeviceFile f) => !f.isDirectory)
        .where((DeviceFile f) => f.relativePath.isNotEmpty || f.name.isNotEmpty)
        .toList();
    if (files.isEmpty) {
      return AppSandboxBackupResult(
        mode: AppSandboxBackupMode.perFileCopy,
        destinationPath: root,
        fileCount: 0,
        directoryCopyError: _errorText(dirCopy),
      );
    }
    var ok = 0;
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      final rel = f.relativePath.isNotEmpty ? f.relativePath : f.name;
      final safeRel = _safeRelativePathForLocalFile(rel, fallbackName: f.name);
      onProgress?.call(i + 1, files.length, rel);
      final destPath = _joinPosixPaths(root, safeRel);
      await Directory(File(destPath).parent.path).create(recursive: true);
      await copyFromDevice(
        deviceId: deviceId,
        domainType: 'appDataContainer',
        domainIdentifier: bundleId,
        source: rel,
        destinationPath: destPath,
      );
      ok++;
    }
    return AppSandboxBackupResult(
      mode: AppSandboxBackupMode.perFileCopy,
      destinationPath: root,
      fileCount: ok,
      directoryCopyError: _errorText(dirCopy),
    );
  }

  /// Copies only the given [files] from `appDataContainer` (paths preserved).
  Future<int> copyAppDataFileSubset({
    required String deviceId,
    required String bundleId,
    required List<DeviceFile> files,
    required String destinationRoot,
    void Function(int completed, int total, String relativePath)? onProgress,
  }) async {
    final root = destinationRoot.replaceAll(RegExp(r'/+$'), '');
    await Directory(root).create(recursive: true);
    final work = files.where((DeviceFile f) => !f.isDirectory).toList();
    var n = 0;
    for (var i = 0; i < work.length; i++) {
      final f = work[i];
      final rel = f.relativePath.isNotEmpty ? f.relativePath : f.name;
      onProgress?.call(i + 1, work.length, rel);
      final destPath = destinationPathForAppDataFile(root, f);
      await Directory(File(destPath).parent.path).create(recursive: true);
      await copyFromDevice(
        deviceId: deviceId,
        domainType: 'appDataContainer',
        domainIdentifier: bundleId,
        source: rel,
        destinationPath: destPath,
      );
      n++;
    }
    return n;
  }

  String _joinPosixPaths(String root, String relative) {
    final a = root.replaceAll(RegExp(r'/+$'), '');
    final b = relative.replaceAll(RegExp(r'^/+'), '');
    if (b.isEmpty) return a;
    return '$a/$b';
  }

  /// Strips `..` / absolute markers so device paths cannot escape [root].
  String _safeRelativePathForLocalFile(
    String relativePath, {
    required String fallbackName,
  }) {
    var s = relativePath.trim().replaceAll(r'\', '/');
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    if (s.isEmpty) {
      final base = fallbackName.replaceAll(r'\', '/').split('/').last.trim();
      return base.isEmpty ? 'downloaded_file' : base;
    }
    final parts = s
        .split('/')
        .where((String e) => e.isNotEmpty && e != '..' && e != '.')
        .toList();
    if (parts.isEmpty) {
      return _safeRelativePathForLocalFile('', fallbackName: fallbackName);
    }
    return parts.join('/');
  }

  String _errorText(ProcessResult result) {
    final err = result.stderr.toString().trim();
    if (err.isNotEmpty) return err;
    final out = result.stdout.toString().trim();
    return out.isEmpty ? 'devicectl exited with code ${result.exitCode}' : out;
  }
}

/// Scans the user's Mac for source projects and matches them by bundle ID.
///
/// Search strategy: walk typical project locations (Desktop, Documents,
/// Projects, Developer, …) and any user-added source roots at a bounded
/// depth, then classify each folder we hit:
///
///   • `pubspec.yaml`      → Flutter project (parses pubspec + Runner.pbxproj)
///   • `Package.swift`     → SwiftPM package  (parses product name)
///   • `*.xcodeproj`       → Xcode project    (parses PRODUCT_BUNDLE_IDENTIFIER)
///   • `*.xcworkspace`     → Xcode workspace  (label only, descend further)
///
/// We **descend even after finding a non-Flutter marker** so the user can
/// keep things like `13AutoClicker/{Package.swift, FlowGuardian.xcodeproj}`
/// or a mixed Flutter+native repo and get both projects reported.
class ProjectScanner {
  ProjectScanner({this.maxDepth = 6});

  final int maxDepth;

  /// Returns search roots that exist under the user's home directory.
  static List<Directory> defaultSearchRoots() {
    final home = Platform.environment['HOME'];
    if (home == null) return <Directory>[];
    const candidates = <String>[
      'Desktop',
      'Desktop/appDev',
      'Documents',
      'Projects',
      'Developer',
      'dev',
      'workspace',
      'Code',
      'repos',
      'appDev',
    ];
    return candidates
        .map((String name) => Directory('$home/$name'))
        .where((Directory d) => d.existsSync())
        .toList();
  }

  /// Walks the filesystem and returns one [FlutterProject] per pubspec.yaml
  /// found. [onProgress] receives the current directory being walked + the
  /// running count of projects found so far, so callers can show live UI.
  Future<List<FlutterProject>> scan({
    List<Directory>? roots,
    void Function(String currentPath, int foundSoFar)? onProgress,
    bool Function()? shouldCancel,
  }) async {
    final searchRoots = roots ?? defaultSearchRoots();
    final projects = <FlutterProject>[];
    final seenRoots = <String>{};
    for (final root in searchRoots) {
      if (shouldCancel?.call() ?? false) break;
      await _walk(root, 0, projects, seenRoots, onProgress, shouldCancel);
    }
    projects.sort(
      (FlutterProject a, FlutterProject b) =>
          b.lastModified.compareTo(a.lastModified),
    );
    return projects;
  }

  Future<void> _walk(
    Directory dir,
    int depth,
    List<FlutterProject> out,
    Set<String> seenRoots,
    void Function(String, int)? onProgress,
    bool Function()? shouldCancel,
  ) async {
    if (depth > maxDepth || (shouldCancel?.call() ?? false)) return;
    if (_shouldSkip(dir.path)) return;

    onProgress?.call(dir.path, out.length);
    if (shouldCancel?.call() ?? false) return;

    // Pass 1 — Flutter trumps everything because pubspec.yaml unambiguously
    // identifies the project root. We still look **one level down** for extra
    // `pubspec.yaml` files (e.g. `6VPN_Image_Blocker/pubspec.yaml` + inner
    // `mobile/pubspec.yaml`) so nested apps are not skipped forever.
    final pubspec = File('${dir.path}/pubspec.yaml');
    if (await pubspec.exists()) {
      // Never register a Mac `.app` bundle as a Flutter **source** root: users
      // sometimes copy projects into `Something.app/` on Desktop; Delete Fix
      // would then run `flutter build` with cwd inside the bundle and hit
      // missing `.dart_tool/package_config.json`.
      final String lp = dir.path.toLowerCase();
      final bool insideAppBundle =
          lp.endsWith('.app') || lp.contains('.app${Platform.pathSeparator}');
      if (!insideAppBundle) {
        final project = await _parseProject(dir, pubspec);
        if (project != null && seenRoots.add(dir.path)) {
          out.add(project);
          onProgress?.call(dir.path, out.length);
        }
      }
      try {
        await for (final FileSystemEntity entity in dir.list(
          followLinks: false,
        )) {
          if (shouldCancel?.call() ?? false) break;
          if (entity is! Directory) continue;
          if (_shouldSkip(entity.path)) continue;
          final String base = entity.path.split('/').last;
          if (base.endsWith('.xcodeproj') || base.endsWith('.xcworkspace')) {
            continue;
          }
          if (base.toLowerCase().endsWith('.app')) {
            continue;
          }
          final File childPub = File('${entity.path}/pubspec.yaml');
          if (await childPub.exists()) {
            await _walk(
              entity,
              depth + 1,
              out,
              seenRoots,
              onProgress,
              shouldCancel,
            );
          }
        }
      } on FileSystemException {
        // Ignore unreadable directories.
      }
      return;
    }

    // Enumerate once: large project roots can contain thousands of folders,
    // and listing them again just to recurse doubled filesystem work.
    String? xcodeprojPath;
    String? xcworkspacePath;
    bool hasPackageSwift = false;
    final List<Directory> childDirectories = <Directory>[];
    try {
      await for (final FileSystemEntity entity in dir.list(
        followLinks: false,
      )) {
        if (shouldCancel?.call() ?? false) break;
        final String base = entity.path.split('/').last;
        if (entity is File && base == 'Package.swift') {
          hasPackageSwift = true;
        } else if (entity is Directory) {
          if (base.endsWith('.xcodeproj')) {
            xcodeprojPath ??= entity.path;
          } else if (base.endsWith('.xcworkspace')) {
            // Skip the "embedded" workspace Xcode always creates inside
            // *.xcodeproj — those are not standalone projects.
            if (!entity.path.contains('.xcodeproj/')) {
              xcworkspacePath ??= entity.path;
            }
          } else if (!base.toLowerCase().endsWith('.app')) {
            childDirectories.add(entity);
          }
        }
      }
    } on FileSystemException {
      return;
    }

    if (hasPackageSwift) {
      final p = await _parseSwiftPmProject(dir);
      if (p != null && seenRoots.add(dir.path)) {
        out.add(p);
        onProgress?.call(dir.path, out.length);
      }
    } else if (xcodeprojPath != null) {
      final p = await _parseXcodeProject(dir, xcodeprojPath);
      if (p != null && seenRoots.add(dir.path)) {
        out.add(p);
        onProgress?.call(dir.path, out.length);
      }
    } else if (xcworkspacePath != null) {
      final p = await _parseXcworkspaceProject(dir, xcworkspacePath);
      if (p != null && seenRoots.add(dir.path)) {
        out.add(p);
        onProgress?.call(dir.path, out.length);
      }
    }

    // Keep walking children even after classifying this directory: a nested
    // folder can still host its own Flutter or native project.
    for (final Directory child in childDirectories) {
      if (shouldCancel?.call() ?? false) break;
      await _walk(child, depth + 1, out, seenRoots, onProgress, shouldCancel);
    }
  }

  bool _shouldSkip(String path) => ProjectScanner.isSkippableFolderPath(path);

  /// Folder-name skip check shared by the deep tree-walk ([_shouldSkip]) and
  /// the "user-added root" safety-net fallback in `ProjectStore.rescan`.
  ///
  /// **2026-09-13 bug this fixes**: the safety-net fallback used to re-list
  /// direct children of every custom source root and classify anything the
  /// deep scan missed as an "알 수 없음" (unknown) project — but it never
  /// called this check, so a folder like `_backup_harugirok_lib_2026...`
  /// (excluded everywhere else) still showed up in the project picker as a
  /// bogus "unknown" project. Both call sites must share one skip list so a
  /// folder pattern is either excluded everywhere or nowhere.
  static bool isSkippableFolderPath(String path) {
    const skipNames = <String>{
      '.git',
      '.dart_tool',
      'node_modules',
      'Pods',
      'build',
      '.build',
      'DerivedData',
      'Library',
      '.Trash',
      '.cache',
      '.gradle',
      '.idea',
      '.vscode',
      '.cursor',
      '.worktrees',
    };
    final base = path.split('/').last;
    if (skipNames.contains(base)) return true;

    // Skip backup/archive folders that are never active source roots.
    // Patterns: _backup_*, _bak_*, _archive_*, *_backup, *_bak, *_old
    // (case-insensitive). Example: _backup_risesync_20260830_*
    // These show up as "알 수 없음" or stale duplicates that confuse the list.
    final baseLower = base.toLowerCase();
    if (baseLower == '.worktrees' ||
        baseLower == 'worktrees' ||
        baseLower.endsWith('-worktrees') ||
        path.contains('/.worktrees/') ||
        path.contains('/worktrees/') ||
        path.contains('/Codex/202') ||
        (baseLower.startsWith('202') && path.contains('/Codex/'))) {
      return true;
    }
    if (baseLower.startsWith('_backup') ||
        baseLower.startsWith('_bak') ||
        baseLower.startsWith('_archive') ||
        baseLower.endsWith('_backup') ||
        baseLower.endsWith('_bak') ||
        baseLower.endsWith('_old') ||
        // Legacy Flutter sub-project folders nested inside a native Xcode
        // project (e.g. risesync_flutter inside 45Auto_Alarm). They target
        // Android/Windows and must NOT appear as the iOS build source.
        // The parent .xcodeproj is the real native iOS app.
        baseLower.endsWith('_flutter')) {
      return true;
    }

    return false;
  }

  /// Parses a folder that already contains [pubspec.yaml] (nested discovery).
  Future<FlutterProject?> tryParseFlutterRoot(String rootPath) async {
    final Directory root = Directory(rootPath);
    final File pubspec = File('$rootPath/pubspec.yaml');
    if (!await pubspec.exists()) return null;
    return _parseProject(root, pubspec);
  }

  Future<FlutterProject?> _parseProject(Directory root, File pubspec) async {
    String? packageName;
    try {
      final lines = await pubspec.readAsLines();
      for (final line in lines) {
        final trimmed = line.trimLeft();
        if (trimmed.startsWith('name:')) {
          packageName = trimmed
              .substring(5)
              .trim()
              .replaceAll('"', '')
              .replaceAll("'", '');
          break;
        }
      }
    } on FileSystemException {
      return null;
    }
    if (packageName == null) return null;

    final iosBundleIds = await _readBundleIds(
      File('${root.path}/ios/Runner.xcodeproj/project.pbxproj'),
      excludeSuffix: '.RunnerTests',
    );
    final macosBundleIds = await _readBundleIds(
      File('${root.path}/macos/Runner.xcodeproj/project.pbxproj'),
      excludeSuffix: '.RunnerTests',
    );
    final recentMacAppPath = await _findRecentMacAppPath(root);
    final lastModified = await _safeLastModified(pubspec);
    // iOS-first (this is primarily an iPhone reinstall tool): a project's
    // *searchable* name must match what's actually on the phone's home
    // screen (`INFOPLIST_KEY_CFBundleDisplayName` / iOS `Info.plist`), not
    // the macOS target's `PRODUCT_NAME` — those two are set independently
    // and commonly diverge (macOS target left as the raw pubspec name while
    // the iOS app was rebranded). Searching by the on-phone name is exactly
    // what users type, so it must be what we scan/search against.
    final String displayName = await ProjectDisplayName.resolveForProject(
      projectRoot: root.path,
      recentMacAppPath: recentMacAppPath,
    );

    return FlutterProject(
      packageName: packageName,
      productName: displayName,
      rootPath: root.path,
      iosBundleIds: iosBundleIds,
      macosBundleIds: macosBundleIds,
      recentMacAppPath: recentMacAppPath,
      lastModified: lastModified,
      kind: ProjectKind.flutter,
    );
  }

  /// SwiftPM: read the `name: "..."` argument from `Package.swift`. The file
  /// is plain Swift but the package name is always a top-level string
  /// literal — a regex is good enough and avoids dragging a parser in.
  Future<FlutterProject?> _parseSwiftPmProject(Directory root) async {
    final File pkg = File('${root.path}/Package.swift');
    String? name;
    try {
      final String text = await pkg.readAsString();
      final RegExp re = RegExp(r'''name\s*:\s*"([^"]+)"''');
      final Match? m = re.firstMatch(text);
      if (m != null) name = m.group(1);
    } on FileSystemException {
      return null;
    }
    name ??= root.path.split('/').last;

    // Even SwiftPM projects sometimes have an inner Xcode target that
    // declares its own bundle id — surface those when present so app-id
    // based matching still works.
    final List<String> macosBundleIds = <String>[];
    final List<String> iosBundleIds = <String>[];
    final List<String> xcodes = await _findXcodeProjects(root, maxHits: 4);
    for (final String xcodeProj in xcodes) {
      final ids = await _readBundleIds(
        File('$xcodeProj/project.pbxproj'),
        excludeSuffix: '.RunnerTests',
      );
      // We can't tell iOS vs macOS just from .xcodeproj path; add to both
      // pools so the matcher can find them either way.
      macosBundleIds.addAll(ids);
      iosBundleIds.addAll(ids);
    }

    final DateTime lastModified = await _safeLastModified(pkg);
    final String? recentApp = await _findRecentNativeAppPath(root, name);
    return FlutterProject(
      packageName: name,
      productName: name,
      rootPath: root.path,
      iosBundleIds: iosBundleIds.toSet().toList(),
      macosBundleIds: macosBundleIds.toSet().toList(),
      recentMacAppPath: recentApp,
      lastModified: lastModified,
      kind: ProjectKind.swiftPm,
    );
  }

  /// Bare Xcode project (no `Package.swift`, no `pubspec.yaml`).
  Future<FlutterProject?> _parseXcodeProject(
    Directory root,
    String xcodeprojPath,
  ) async {
    final String productName = xcodeprojPath
        .split('/')
        .last
        .replaceAll('.xcodeproj', '');
    final List<String> bundleIds = await _readBundleIds(
      File('$xcodeprojPath/project.pbxproj'),
      excludeSuffix: '.RunnerTests',
    );
    final DateTime lastModified = await _safeLastModified(File(xcodeprojPath));
    final String? recentApp = await _findRecentNativeAppPath(root, productName);
    return FlutterProject(
      packageName: productName,
      productName: productName,
      rootPath: root.path,
      // We can't distinguish iOS vs macOS here cheaply; populate both so
      // the matcher has a shot either way.
      iosBundleIds: bundleIds,
      macosBundleIds: bundleIds,
      recentMacAppPath: recentApp,
      lastModified: lastModified,
      kind: ProjectKind.xcode,
    );
  }

  /// Xcode workspace (`.xcworkspace`) that's not produced by Flutter and
  /// has no peer `.xcodeproj` at the same level — usually a CocoaPods or
  /// multi-target umbrella project.
  Future<FlutterProject?> _parseXcworkspaceProject(
    Directory root,
    String wsPath,
  ) async {
    final String productName = wsPath
        .split('/')
        .last
        .replaceAll('.xcworkspace', '');
    // Walk one level looking for any *.xcodeproj inside the same root so we
    // can still grab a bundle id.
    final List<String> xcodes = await _findXcodeProjects(root, maxHits: 4);
    final List<String> bundleIds = <String>[];
    for (final String x in xcodes) {
      bundleIds.addAll(
        await _readBundleIds(
          File('$x/project.pbxproj'),
          excludeSuffix: '.RunnerTests',
        ),
      );
    }
    final DateTime lastModified = await _safeLastModified(File(wsPath));
    final String? recentApp = await _findRecentNativeAppPath(root, productName);
    return FlutterProject(
      packageName: productName,
      productName: productName,
      rootPath: root.path,
      iosBundleIds: bundleIds.toSet().toList(),
      macosBundleIds: bundleIds.toSet().toList(),
      recentMacAppPath: recentApp,
      lastModified: lastModified,
      kind: ProjectKind.xcworkspace,
    );
  }

  /// Returns `.xcodeproj` paths under [root], scanning up to [maxDepth] levels
  /// deep. Most projects keep `.xcodeproj` at the top, but workspaces (e.g.
  /// `Blocker_Xcode.xcworkspace` umbrella → `Veli/Veli.xcodeproj`) put it one
  /// or two folders down, so we recurse with a small budget.
  /// Skips: `.git`, `build`, `DerivedData`, `Pods`, `node_modules`, anything
  /// already inside an `.xcodeproj`, anything inside a hidden dotfolder.
  Future<List<String>> _findXcodeProjects(
    Directory root, {
    int maxHits = 8,
    int maxDepth = 4,
  }) async {
    final List<String> out = <String>[];
    Future<void> walk(Directory dir, int depth) async {
      if (out.length >= maxHits || depth > maxDepth) return;
      try {
        await for (final FileSystemEntity entity in dir.list(
          followLinks: false,
        )) {
          if (out.length >= maxHits) break;
          if (entity is! Directory) continue;
          final String name = entity.path.split('/').last;
          if (name.endsWith('.xcodeproj')) {
            out.add(entity.path);
            continue; // don't descend into the project bundle
          }
          if (name.startsWith('.')) continue;
          if (const <String>{
            'build',
            'DerivedData',
            'Pods',
            'node_modules',
            'Carthage',
            '.dart_tool',
            '.swiftpm',
          }.contains(name)) {
            continue;
          }
          await walk(entity, depth + 1);
        }
      } on FileSystemException {
        /* ignore unreadable subtrees */
      }
    }

    await walk(root, 0);
    return out;
  }

  Future<List<String>> _readBundleIds(File pbx, {String? excludeSuffix}) async {
    if (!await pbx.exists()) return const <String>[];
    try {
      final text = await pbx.readAsString();
      final regex = RegExp(r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*([^;]+);');
      final ids = <String>{};
      for (final m in regex.allMatches(text)) {
        var id = m.group(1)!.trim();
        id = id.replaceAll('"', '');
        if (id.isEmpty) continue;
        if (excludeSuffix != null && id.endsWith(excludeSuffix)) continue;
        ids.add(id);
      }
      return ids.toList();
    } on FileSystemException {
      return const <String>[];
    }
  }

  /// Looks for the newest `.app` bundle under `build/macos/Build/Products/Release/`
  /// (where Flutter places release builds). Used so the user can answer:
  /// "this app on disk — which of my source folders built it?"
  Future<String?> _findRecentMacAppPath(Directory root) async {
    const List<String> configs = <String>['Release', 'Debug', 'Profile'];
    DateTime newest = DateTime.fromMillisecondsSinceEpoch(0);
    String? newestPath;
    for (final String cfg in configs) {
      final Directory releaseDir = Directory(
        '${root.path}/build/macos/Build/Products/$cfg',
      );
      if (!await releaseDir.exists()) continue;
      try {
        await for (final FileSystemEntity entity in releaseDir.list()) {
          if (entity is Directory && entity.path.endsWith('.app')) {
            final stat = await entity.stat();
            if (stat.modified.isAfter(newest)) {
              newest = stat.modified;
              newestPath = entity.path;
            }
          }
        }
      } catch (_) {
        /* ignore */
      }
    }
    final String? fromDd = await _newestMacAppUnderDerivedData(root.path);
    if (fromDd != null) {
      try {
        final DateTime m = await File(
          fromDd,
        ).stat().then((FileStat s) => s.modified);
        if (m.isAfter(newest)) return fromDd;
      } catch (_) {
        return fromDd;
      }
    }
    return newestPath;
  }

  /// Newest macOS `.app` under Delete Fix native DerivedData (skips iphoneos).
  Future<String?> _newestMacAppUnderDerivedData(String rootPath) async {
    final Directory products = Directory(
      '$rootPath/build/DeleteFixNativeDerivedData/Build/Products',
    );
    if (!await products.exists()) return null;
    DateTime newest = DateTime.fromMillisecondsSinceEpoch(0);
    String? newestPath;
    try {
      await for (final FileSystemEntity entity in products.list(
        recursive: true,
      )) {
        if (entity is! Directory || !entity.path.endsWith('.app')) continue;
        if (entity.path.contains('iphoneos') ||
            entity.path.contains('.appex/') ||
            entity.path.endsWith('.appex')) {
          continue;
        }
        try {
          final DateTime m = (await entity.stat()).modified;
          if (m.isAfter(newest)) {
            newest = m;
            newestPath = entity.path;
          }
        } catch (_) {
          /* ignore */
        }
      }
    } catch (_) {
      /* ignore */
    }
    return newestPath;
  }

  /// Looks for the newest `.app` under the typical native-Apple build
  /// outputs (`build/Release/`, `build/Debug/`, `.build/release/`). When
  /// nothing is built yet we synthesise `<productName>.app` only if it
  /// exists somewhere obvious; otherwise return null so the UI shows the
  /// "빌드 한 번 돌리면 카드로 떠요" hint.
  Future<String?> _findRecentNativeAppPath(
    Directory root,
    String productName,
  ) async {
    const candidates = <String>[
      'build/Release',
      'build/Debug',
      '.build/release',
      '.build/debug',
      'DerivedData',
    ];
    DateTime newest = DateTime.fromMillisecondsSinceEpoch(0);
    String? newestPath;
    for (final String c in candidates) {
      final Directory d = Directory('${root.path}/$c');
      if (!await d.exists()) continue;
      try {
        await for (final FileSystemEntity entity in d.list(recursive: true)) {
          if (entity is Directory && entity.path.endsWith('.app')) {
            try {
              final stat = await entity.stat();
              if (stat.modified.isAfter(newest)) {
                newest = stat.modified;
                newestPath = entity.path;
              }
            } catch (_) {
              /* ignore */
            }
          }
        }
      } catch (_) {
        /* ignore */
      }
    }
    return newestPath;
  }

  Future<DateTime> _safeLastModified(File f) async {
    try {
      return await f.lastModified();
    } on FileSystemException {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
  }
}

/// Open a path in the user's preferred IDE, falling back to Finder.
Future<bool> openInPreferredEditor(String path) async {
  const candidates = <String>['Cursor', 'Visual Studio Code', 'Xcode'];
  for (final app in candidates) {
    final result = await Process.run('open', <String>['-a', app, path]);
    if (result.exitCode == 0) return true;
  }
  final fallback = await Process.run('open', <String>[path]);
  return fallback.exitCode == 0;
}

/// Reveal a file or folder in Finder.
Future<void> revealInFinder(String path) async {
  await Process.run('open', <String>['-R', path]);
}

/// Parses the first JSON line of a `.ips` crash report and returns its
/// metadata header. Returns null on failure.
Future<CrashHeader?> readCrashHeader(String localPath) async {
  try {
    final file = File(localPath);
    final lines = await file
        .openRead()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .take(1)
        .toList();
    if (lines.isEmpty) return null;
    final j = jsonDecode(lines.first) as Map<String, dynamic>;
    return CrashHeader.fromJson(j);
  } catch (_) {
    return null;
  }
}
