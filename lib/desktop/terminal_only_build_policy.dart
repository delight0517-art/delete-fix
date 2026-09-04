import 'dart:io';

import 'package:flutter/material.dart';

import 'build_routing_prefs.dart';
import 'mac_build_terminal.dart';
import 'models.dart';
import 'native_apple_build.dart';
import 'project_build_health.dart';
import 'project_store.dart';
import 'ui_nag_prefs.dart';

/// UI + routing: heavy builds run in **Terminal.app** (in-app installer off).
abstract final class TerminalOnlyBuildPolicy {
  TerminalOnlyBuildPolicy._();

  /// Returned instead of a `.app` path when [routeMacBuild] opened Terminal.
  static const String launchedInTerminalSentinel =
      '__delete_fix_terminal_launched__';

  static Future<bool> isActive() => BuildRoutingPrefs.getTerminalOnlyBuilds();

  static bool isTerminalLaunchSentinel(String? path) =>
      path == launchedInTerminalSentinel;

  /// True when a Mac rebuild helper finished (in-app `.app` or Terminal handoff).
  static bool macRebuildSucceeded(String? result) => result != null;

  /// True when callers should open/copy a built `.app` on disk.
  static bool macRebuildProducedLocalApp(String? result) =>
      result != null && !isTerminalLaunchSentinel(result);

  static const String bannerKo =
      '▌ **Terminal 전용 정책** — Delete Fix 안에서 `flutter build` / '
      '`xcodebuild` 를 실행하지 않고 **외부 Terminal**만 엽니다. '
      '(Mac 재빌드 · Update all apps · iPhone 포함)';

  static const String settingsHintKo =
      '더보기 → 빌드 설정 → 「Terminal 전용 (모든 빌드)」';

  /// Persist terminal-only + default iOS route (crash recovery one-tap).
  static Future<void> enableAfterCrashRecovery() async {
    await BuildRoutingPrefs.setTerminalOnlyBuilds(true);
  }

  static Future<FlutterProject> resolveProjectForMacBuild(
    String projectRoot,
  ) async {
    final String root = projectRoot.trim();
    for (final FlutterProject p in ProjectStore.instance.projects) {
      if (p.rootPath == root) return p;
    }
    if (await File('$root/pubspec.yaml').exists()) {
      return FlutterProject(
        packageName: root.split('/').last,
        rootPath: root,
        iosBundleIds: const <String>[],
        macosBundleIds: const <String>[],
        recentMacAppPath: null,
        lastModified: DateTime.now(),
        kind: ProjectKind.flutter,
      );
    }
    final NativeXcodeLayout? layout = discoverNativeXcodeLayout(root);
    ProjectKind kind = ProjectKind.unknown;
    if (layout != null) {
      kind = layout.hasWorkspace
          ? ProjectKind.xcworkspace
          : ProjectKind.xcode;
    } else if (await File('$root/Package.swift').exists()) {
      kind = ProjectKind.swiftPm;
    }
    return FlutterProject(
      packageName: root.split('/').last,
      rootPath: root,
      iosBundleIds: const <String>[],
      macosBundleIds: const <String>[],
      recentMacAppPath: null,
      lastModified: DateTime.now(),
      kind: kind,
    );
  }
}

/// Result of attempting to route a Mac build away from the in-app pipeline.
enum TerminalOnlyMacBuildRoute {
  proceedInApp,
  routedToTerminal,
  failed,
}

/// Mac-specific handoff when [TerminalOnlyBuildPolicy.isActive].
abstract final class TerminalOnlyMacBuildRouter {
  TerminalOnlyMacBuildRouter._();

  static Future<TerminalOnlyMacBuildRoute> routeMacBuild({
    required String projectRoot,
    FlutterProject? project,
    void Function(String line)? log,
  }) async {
    if (!await TerminalOnlyBuildPolicy.isActive()) {
      return TerminalOnlyMacBuildRoute.proceedInApp;
    }
    log?.call(TerminalOnlyBuildPolicy.bannerKo);
    final FlutterProject resolved = project ??
        await TerminalOnlyBuildPolicy.resolveProjectForMacBuild(projectRoot);
    final int healthFixed =
        await ProjectBuildPreflight.applyBeforeTerminal(project: resolved);
    if (healthFixed > 0) {
      log?.call(
        '▌ Delete Fix 자동 수리: Gradle/JVM 등 $healthFixed건 적용 후 Terminal 실행',
      );
    }
    final bool ok = await MacBuildTerminal.launch(project: resolved);
    if (ok) {
      log?.call(
        '▌ Mac 빌드는 **외부 Terminal**에서 실행 중입니다. '
        '출력은 Terminal 창만 보세요.',
      );
      return TerminalOnlyMacBuildRoute.routedToTerminal;
    }
    log?.call(
      '✗ Terminal.app 을 열지 못했어요. '
      '${TerminalOnlyBuildPolicy.settingsHintKo} 를 확인하거나 '
      'Mac 탭 → 「Terminal에서 빌드」를 눌러주세요.',
    );
    return TerminalOnlyMacBuildRoute.failed;
  }
}

/// Shown at top of iPhone / Android tabs when terminal-only is on.
class TerminalOnlyBuildBanner extends StatefulWidget {
  const TerminalOnlyBuildBanner({super.key});

  @override
  State<TerminalOnlyBuildBanner> createState() =>
      _TerminalOnlyBuildBannerState();
}

class _TerminalOnlyBuildBannerState extends State<TerminalOnlyBuildBanner> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    if (UiNagPrefs.terminalBannerDismissedCache) {
      return const SizedBox.shrink();
    }

    return Material(
      color: Colors.grey.shade50,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.terminal_rounded,
                    size: 16, color: Colors.grey.shade700),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '빌드는 외부 Terminal에서만 실행됩니다',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey.shade800,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: _expanded ? '접기' : '자세히',
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  onPressed: () => setState(() => _expanded = !_expanded),
                  icon: Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.info_outline_rounded,
                    color: Colors.grey.shade600,
                  ),
                ),
                IconButton(
                  tooltip: '닫기',
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  onPressed: () async {
                    await UiNagPrefs.setTerminalBannerDismissed(true);
                    if (mounted) setState(() {});
                  },
                  icon: Icon(Icons.close_rounded, color: Colors.grey.shade500),
                ),
              ],
            ),
            if (_expanded)
              Padding(
                padding: const EdgeInsets.only(left: 24, bottom: 4),
                child: Text(
                  '${TerminalOnlyBuildPolicy.bannerKo}\n'
                  '${TerminalOnlyBuildPolicy.settingsHintKo}',
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.35,
                    color: Colors.grey.shade700,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
