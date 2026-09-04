import 'dart:io';

import 'ios_project_path_risk.dart';
import 'native_apple_build.dart';
import 'recovery_prefs.dart';
import 'self_heal_catalog.dart';

/// In-app + Terminal self-heal for **native Xcode** install speed.
///
/// Applies the “fast build” playbook without asking the user to read chat:
///   · Regenerate stale `run_*` DerivedData scripts on every app launch
///   · Promote newest `run_*` → `active` in bash (runtime)
///   · Optional Debug configuration for day-to-day installs
abstract final class NativeIosBuildSpeedSelfHeal {
  NativeIosBuildSpeedSelfHeal._();

  /// True when a cached `.sh` still uses per-run DerivedData folders.
  static bool cachedTerminalScriptBodyLooksStale(String body) {
    if (body.contains('DerivedData active:')) return false;
    if (!body.contains('DerivedData run :')) return false;
    return RegExp(r'run_\d{8}_').hasMatch(body);
  }

  static Future<bool> projectLooksNativeOnly(String projectRoot) async {
    final String root = projectRoot.trim();
    if (root.isEmpty) return false;
    return !await File('$root/pubspec.yaml').exists();
  }

  static Future<NativeIosBuildSpeedPreflight> analyze({
    required String projectRoot,
    String? cachedScriptPath,
  }) async {
    final String root = projectRoot.trim();
    final bool nativeOnly = await projectLooksNativeOnly(root);
    var scriptStale = false;
    if (cachedScriptPath != null) {
      final File f = File(cachedScriptPath);
      if (await f.exists()) {
        try {
          scriptStale = cachedTerminalScriptBodyLooksStale(await f.readAsString());
        } catch (_) {}
      }
    }

    final String ddRoot = derivedDataPathForDeleteFix(root);
    final Directory active = Directory('$ddRoot/active');
    var hasActive = false;
    if (await active.exists()) {
      hasActive = await Directory('${active.path}/Build').exists() ||
          await Directory('${active.path}/ModuleCache.noindex').exists();
    }

    var legacyRunCount = 0;
    final Directory ddParent = Directory(ddRoot);
    if (await ddParent.exists()) {
      try {
        await for (final FileSystemEntity e in ddParent.list()) {
          if (e is! Directory) continue;
          final String name = e.path.split('/').last;
          if (name.startsWith('run_')) legacyRunCount++;
        }
      } catch (_) {}
    }

    final bool preferFastDebug = nativeOnly
        ? await RecoveryPrefs.resolveNativeIosFastDebugInstall(root)
        : false;

    return NativeIosBuildSpeedPreflight(
      nativeOnly: nativeOnly,
      cachedScriptStale: scriptStale,
      hasActiveDerivedData: hasActive,
      legacyRunDerivedDataCount: legacyRunCount,
      pathNeedsMirror: IosProjectPathRisk.needsSpaceSafeMirror(root),
      preferFastDebug: preferFastDebug,
      derivedDataRoot: ddRoot,
    );
  }

  /// Lines for job log / snack before Terminal opens (Korean).
  static List<String> statusLinesKo(NativeIosBuildSpeedPreflight p) {
    if (!p.nativeOnly) return const <String>[];
    final List<String> out = <String>[
      '▌ Delete Fix · 네이티브 빌드 속도 자동 점검',
    ];
    if (p.cachedScriptStale) {
      out.add(
        '▌ 구 Terminal 스크립트(run_* 캐시) 감지 → 지금 **새 스크립트로 덮어씁니다**',
      );
    }
    if (p.hasActiveDerivedData) {
      out.add('▌ DerivedData `active` 있음 → **증분 빌드** 예상 (두 번째+ 빠름)');
    } else if (p.legacyRunDerivedDataCount > 0) {
      out.add(
        '▌ 이전 `run_*` 폴더 ${p.legacyRunDerivedDataCount}개 → Terminal에서 '
        '**active로 승격** 시도',
      );
    } else {
      out.add(
        '▌ 첫 빌드: Release·WMO → **5~15분** 조용할 수 있음 (watchdog 하트비트 참고)',
      );
    }
    if (p.pathNeedsMirror) {
      out.add(
        '▌ 경로에 쉼표/공백 → 스크립트가 **미러 symlink** 로 자동 전환합니다',
      );
    }
    if (p.preferFastDebug) {
      out.add(
        '▌ **빠른 Debug 설치** 켜짐 — xcodebuild `-configuration Debug` '
        '(설정에서 끌 수 있음)',
      );
    }
    return out;
  }

  /// Embedded at top of native Xcode bash (stdout in Terminal).
  static String bashPreflightEchoBlock(NativeIosBuildSpeedPreflight p) {
    if (!p.nativeOnly) return '';
    final StringBuffer b = StringBuffer();
    b.writeln('echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"');
    b.writeln('echo "▌ Delete Fix · 네이티브 빌드 속도 자동 적용 (self-heal)"');
    for (final String line in statusLinesKo(p)) {
      if (line.startsWith('▌ Delete Fix · 네이티브')) continue;
      b.writeln('echo ${_shellQuote(line)}');
    }
    if (p.preferFastDebug) {
      b.writeln('export DELETEFIX_NATIVE_CONFIGURATION=Debug');
    } else {
      b.writeln('export DELETEFIX_NATIVE_CONFIGURATION=Release');
    }
    b.writeln('echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"');
    return b.toString();
  }

  static String _shellQuote(String s) =>
      "'${s.replaceAll("'", "'\\''")}'";

  /// Generator capability gate (see [SelfHealCatalog.genNativeDerivedDataIncremental]).
  static bool runningAppHasIncrementalDerivedDataFix(int? appBuild) {
    if (appBuild == null) return false;
    return appBuild >= SelfHealCatalog.genNativeDerivedDataIncremental;
  }
}

class NativeIosBuildSpeedPreflight {
  const NativeIosBuildSpeedPreflight({
    required this.nativeOnly,
    required this.cachedScriptStale,
    required this.hasActiveDerivedData,
    required this.legacyRunDerivedDataCount,
    required this.pathNeedsMirror,
    required this.preferFastDebug,
    required this.derivedDataRoot,
  });

  final bool nativeOnly;
  final bool cachedScriptStale;
  final bool hasActiveDerivedData;
  final int legacyRunDerivedDataCount;
  final bool pathNeedsMirror;
  final bool preferFastDebug;
  final String derivedDataRoot;
}
