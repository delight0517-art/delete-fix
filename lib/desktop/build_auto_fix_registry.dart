import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'android_compile_sdk_align_patch.dart';
import 'android_jvm_align_patch.dart';
import 'failure_patterns.dart';
import 'ios_deploy_bootstrap.dart';
import 'ios_entitlement_provisioning_fix.dart';
import 'ios_appex_duplicate_bundle_fix.dart';
import 'receive_sharing_intent_extension_fix.dart';
import 'ios_device_connectivity_probe.dart';
import 'ios_runner_bundle_patch.dart';
import 'jobs.dart';
import 'silent_log.dart';
import 'xcode_info_plist_collision_fix.dart';
import 'ios_xcode_signing_autofix.dart';
import 'swift_compiler_ai_fix.dart';
import 'swift_ios_sdk_api_patches.dart';
import 'swift_target_membership_fix.dart';
import 'xcode_module_cache_repair.dart';
import 'xcode_runner_cycle_fix.dart';
import 'xcode_stale_provisioning_profile_fix.dart';
import 'flutter_ios_native_assets_fix.dart';
import 'self_heal_catalog.dart';
import 'self_heal_orchestrator.dart';
import 'self_heal_remedy_ledger.dart';

/// Severity / safety level of an auto-fix. Determines whether the registry
/// runs the remediation **silently** (with a log message) or surfaces a
/// confirm-this-action button to the user.
enum AutoFixSafety {
  /// Pure cache scrub — no source, no settings, no user data touched. Run
  /// without asking, then auto-retry the build.
  cacheOnly,

  /// Touches user-visible state (e.g. project files, prefs). Run on user tap.
  needsConfirm,

  /// Run external command (e.g. open Xcode). Always surface as a button.
  externalAction,
}

/// One slot in the auto-fix registry. Adding a new `Future<void> remediation`
/// for a new error pattern is the only thing future maintainers need to do —
/// detection + retry-budget + post-fix logging are all handled by the
/// registry.
class BuildAutoFixPattern {
  const BuildAutoFixPattern({
    required this.id,
    required this.koTitle,
    required this.koOneLineCause,
    required this.detector,
    required this.remediation,
    required this.safety,
    this.autoRetryAfterFix = true,
  });

  /// Stable identifier — used as the retry-budget key on disk.
  final String id;

  /// Human-readable Korean label for the failure type (1 line).
  final String koTitle;

  /// One-line "원인 …" string for the in-job log.
  final String koOneLineCause;

  /// Cheap string-match function on the job log. Must be fast.
  final bool Function(String logText) detector;

  /// Run the fix. Receives a `log` sink — append progress lines to it. May
  /// also receive optional [projectRoot] (the failing project's resolved
  /// root path) and [logText] (the full build log) when [tryAutoFix] knows
  /// them; older remediations that only consume `log` keep working unchanged.
  /// Must not throw; return null on success or a short message on failure.
  final Future<String?> Function({
    void Function(String)? log,
    String? projectRoot,
    String? logText,
  })
  remediation;

  final AutoFixSafety safety;

  /// After a successful remediation, automatically re-fire the underlying
  /// build (only meaningful when [safety] is [AutoFixSafety.cacheOnly]).
  final bool autoRetryAfterFix;
}

/// On-disk retry-budget for each pattern × project, so we don't infinite-loop
/// when a fix doesn't actually solve the problem.
class _AutoFixBudget {
  static const int _maxAttemptsPerWindow = 2;
  static const Duration _windowSize = Duration(hours: 1);

  static String get _statePath {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/Delete Fix/build_auto_fix_state.json';
  }

  static Future<List<DateTime>> _read(String patternId, String project) async {
    final File f = File(_statePath);
    if (!await f.exists()) return <DateTime>[];
    try {
      final Object? raw = jsonDecode(await f.readAsString());
      if (raw is! Map<String, dynamic>) return <DateTime>[];
      final List<dynamic> entries =
          (raw['attempts'] as List<dynamic>?) ?? const <dynamic>[];
      final DateTime cutoff = DateTime.now().subtract(_windowSize);
      return entries
          .whereType<Map<String, dynamic>>()
          .where(
            (Map<String, dynamic> m) =>
                m['pattern'] == patternId && m['project'] == project,
          )
          .map(
            (Map<String, dynamic> m) =>
                DateTime.tryParse(m['at'] as String? ?? ''),
          )
          .whereType<DateTime>()
          .where((DateTime d) => d.isAfter(cutoff))
          .toList();
    } catch (_) {
      return <DateTime>[];
    }
  }

  static Future<bool> hasRoom(String patternId, String project) async {
    final List<DateTime> attempts = await _read(patternId, project);
    return attempts.length < _maxAttemptsPerWindow;
  }

  static Future<void> recordAttempt(String patternId, String project) async {
    final File f = File(_statePath);
    Map<String, dynamic> raw = <String, dynamic>{};
    if (await f.exists()) {
      try {
        final Object? d = jsonDecode(await f.readAsString());
        if (d is Map<String, dynamic>) raw = Map<String, dynamic>.from(d);
      } catch (_) {
        raw = <String, dynamic>{};
      }
    }
    final List<dynamic> entries =
        (raw['attempts'] as List<dynamic>?) ?? <dynamic>[];
    entries.add(<String, dynamic>{
      'pattern': patternId,
      'project': project,
      'at': DateTime.now().toIso8601String(),
    });
    // Trim entries older than 1d to keep file small.
    final DateTime cutoff = DateTime.now().subtract(const Duration(days: 1));
    final List<dynamic> kept = entries.whereType<Map<String, dynamic>>().where((
      Map<String, dynamic> m,
    ) {
      final DateTime? d = DateTime.tryParse(m['at'] as String? ?? '');
      return d != null && d.isAfter(cutoff);
    }).toList();
    try {
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(<String, dynamic>{'attempts': kept}));
    } catch (_) {
      // Non-fatal.
    }
  }
}

/// Registry of known build-failure patterns + their auto-fixes.
///
/// **To teach Delete Fix a new auto-fix**, add a new [BuildAutoFixPattern] to
/// [_registry]:
///
/// ```dart
/// BuildAutoFixPattern(
///   id: 'foo_corruption',
///   koTitle: 'Foo 캐시 손상',
///   koOneLineCause: '원인: Foo 캐시 파일이 깨졌습니다.',
///   detector: failureLogLooksLikeFooCorruption,
///   remediation: ({ required log }) async { ... return null; },
///   safety: AutoFixSafety.cacheOnly,
/// )
/// ```
class BuildAutoFixRegistry {
  BuildAutoFixRegistry._();

  static final List<BuildAutoFixPattern> _registry = <BuildAutoFixPattern>[
    BuildAutoFixPattern(
      id: 'android_gradle_source_compatibility_finalized',
      koTitle: 'Gradle sourceCompatibility finalized',
      koOneLineCause:
          '원인: android/build.gradle.kts 에서 이미 고정된 compileOptions 를 '
          '다시 바꿔 Gradle이 멈춥니다. Delete Fix JVM 블록을 task-only 로 바꿉니다.',
      detector: failureLogLooksLikeGradleSourceCompatibilityFinalized,
      safety: AutoFixSafety.cacheOnly,
      remediation:
          ({
            void Function(String)? log,
            String? projectRoot,
            String? logText,
          }) async {
        final void Function(String) put = log ?? ((_) {});
        if (projectRoot == null || projectRoot.isEmpty) {
              put('▌ ⚠ 프로젝트 루트를 알 수 없어 Gradle 패치를 건너뜁니다.');
              return 'missing_project_root';
        }
        final bool fixed =
            await AndroidJvmAlignPatch.repairCompileOptionsFinalizedIfNeeded(
          projectRoot: projectRoot,
          log: put,
        );
        if (!fixed) {
              put('▌ compileOptions finalized 자동 수정이 적용되지 않았어요.');
        }
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'android_gradle_after_evaluate_conflict',
      koTitle: 'Gradle afterEvaluate (이미 evaluated)',
      koOneLineCause:
          '원인: `evaluationDependsOn(:app)` 와 `subprojects { afterEvaluate }` 가 '
          '겹치면 Gradle이 멈춥니다. Delete Fix JVM 블록을 `plugins.withId` 로 바꿉니다.',
      detector: failureLogLooksLikeGradleAfterEvaluateAlreadyEvaluated,
      safety: AutoFixSafety.cacheOnly,
      remediation:
          ({
            void Function(String)? log,
            String? projectRoot,
            String? logText,
          }) async {
        final void Function(String) put = log ?? ((_) {});
        if (projectRoot == null || projectRoot.isEmpty) {
              put('▌ ⚠ 프로젝트 루트를 알 수 없어 Gradle 패치를 건너뜁니다.');
              return 'missing_project_root';
        }
            var fixed =
                await AndroidJvmAlignPatch.repairAfterEvaluateConflictIfNeeded(
          projectRoot: projectRoot,
          log: put,
        );
        if (!fixed) {
              fixed =
                  await AndroidCompileSdkAlignPatch.repairAfterEvaluateConflictIfNeeded(
            projectRoot: projectRoot,
            log: put,
          );
        }
        if (!fixed) {
              put(
                '▌ afterEvaluate 충돌 자동 수정이 적용되지 않았어요 — '
                'android/build.gradle.kts 를 확인하세요.',
              );
        }
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'android_jvm_target_mismatch',
      koTitle: 'Android JVM 1.8 vs Kotlin 21',
      koOneLineCause:
          '원인: Flutter 플러그인 모듈의 Java(1.8)와 Kotlin(21) '
          'JVM 타깃이 달라 Gradle이 멈춥니다.',
      detector: failureLogLooksLikeAndroidJvmTargetMismatch,
      safety: AutoFixSafety.cacheOnly,
      remediation:
          ({
            void Function(String)? log,
            String? projectRoot,
            String? logText,
          }) async {
        final void Function(String) put = log ?? ((_) {});
        if (projectRoot == null || projectRoot.isEmpty) {
              put('▌ ⚠ 프로젝트 루트를 알 수 없어 JVM 패치를 건너뜁니다.');
              return 'missing_project_root';
        }
            final bool upgraded =
                await AndroidJvmAlignPatch.upgradeWeakKtsBlockIfNeeded(
          projectRoot: projectRoot,
          log: put,
        );
            final bool patched =
                upgraded ||
            await AndroidJvmAlignPatch.applyIfNeeded(
              projectRoot: projectRoot,
              log: put,
            );
        if (!patched) {
              put('▌ JVM 패치가 이미 적용됐거나 android/ 가 없어요.');
        }
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'xcode_development_team_missing',
      koTitle: 'Xcode Development Team · 플레이스홀더 번들 ID',
      koOneLineCause:
          '원인: `project.pbxproj` 에 **Development Team** 이 없거나 '
          '번들 ID가 `com.yourname…` 템플릿 그대로예요. '
          'Delete Fix가 Mac에 등록된 Team ID 를 찾아 pbxproj 에 넣고 '
          '고유 번들 ID 로 바꿉니다.',
      detector: (String logText) =>
          failureLogLooksLikeXcodeDevelopmentTeamMissing(logText) ||
          failureLogLooksLikeTerminalNativeYourAppPlaceholder(logText) ||
          failureLogLooksLikeCoreDeviceMissingBuiltApp(logText),
      safety: AutoFixSafety.cacheOnly,
      remediation:
          ({
            void Function(String)? log,
            String? projectRoot,
            String? logText,
          }) async {
        final void Function(String) put = log ?? ((_) {});
        if (projectRoot == null || projectRoot.isEmpty) {
              put('▌ ⚠ 프로젝트 루트를 알 수 없어 서명 자동 수정 건너뜀');
              return 'missing_project_root';
        }
            final IosXcodeSigningEnsureResult r =
                await IosXcodeSigningAutofix.ensure(
          projectRoot: projectRoot,
          log: put,
        );
            return r.ready
                ? null
                : (r.fix?.errorMessage ?? 'signing_not_ready');
      },
    ),
    BuildAutoFixPattern(
      id: 'xcode_module_cache_corruption',
      koTitle: 'Xcode 모듈 캐시 손상 (ModuleCache.noindex)',
      koOneLineCause:
          '원인: Xcode의 모듈 캐시 (.pcm) 파일이 깨지거나 '
          'SDK 업데이트 후 해시 불일치가 생겨 CoreFoundation·Foundation·'
          'ExtensionFoundation 등 시스템 프레임워크가 빌드되지 못합니다. '
          '대개 직전 빌드가 강제 종료되거나 Xcode/iOS SDK 버전이 바뀌었을 때 일어나요.',
      detector: failureLogLooksLikeXcodeModuleCacheCorruption,
      safety: AutoFixSafety.cacheOnly,
      remediation:
          ({
            void Function(String)? log,
            String? projectRoot,
            String? logText,
          }) async {
            // For PCM hash-mismatch (SDK update), also scrub per-project
            // Intermediates.noindex so stale cross-references are gone.
            final bool needsDeepScrub =
                logText != null &&
                (logText.contains('module file not found') ||
                    logText.contains('failed to emit precompiled module') ||
                    logText.contains('SwiftExplicitDependencyGeneratePcm'));
            final ModuleCacheRepairResult r =
                await XcodeModuleCacheRepair.repair(
          log: log,
          perProjectScrub: needsDeepScrub,
        );
        return r.cleared ? null : r.summary;
      },
    ),
    BuildAutoFixPattern(
      id: 'xcode_runner_dependency_cycle',
      koTitle: 'Xcode Runner dependency cycle (Thin Binary/Pods)',
      koOneLineCause:
          '원인: Runner 타깃 Build Phases 순서가 꼬여 '
          '`Cycle inside Runner` 로 중단됩니다. '
          'Delete Fix가 `Thin Binary`를 맨 아래로 내리고, '
          '확장 임베드 단계를 Pods 단계 뒤로 자동 정렬합니다.',
      detector: failureLogLooksLikeXcodeRunnerDependencyCycle,
      safety: AutoFixSafety.cacheOnly,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? ((_) {});
        if (projectRoot == null || projectRoot.isEmpty) {
              put('▌ ⚠ 프로젝트 루트를 알 수 없어 cycle 자동 수리를 건너뜁니다.');
              return 'missing_project_root';
        }
        if (logText == null || logText.isEmpty) {
              put('▌ ⚠ 빌드 로그가 비어 cycle 자동 수리를 건너뜁니다.');
              return 'missing_log_text';
        }
        final XcodeRunnerCycleFixResult r =
            await XcodeRunnerCycleFix.remediate(
          projectRoot: projectRoot,
          logText: logText,
          log: put,
        );
        switch (r.outcome) {
          case XcodeRunnerCycleFixOutcome.patched:
                put('▌ ✓ Runner Build Phases 정렬 완료 — 자동 재시도');
            return null;
          case XcodeRunnerCycleFixOutcome.alreadyApplied:
                put('▌ ✓ Build Phases가 이미 정렬됨 — 자동 재시도');
            return null;
          case XcodeRunnerCycleFixOutcome.noMatch:
                return 'cycle_not_applicable';
          case XcodeRunnerCycleFixOutcome.error:
                return r.errorMessage ?? 'cycle_patch_error';
        }
      },
    ),
    BuildAutoFixPattern(
      id: 'xcode_embedded_binary_bundle_prefix',
      koTitle: 'Embedded binary 번들 ID 접두사 불일치',
      koOneLineCause:
          '원인: 앱 확장(.appex) 번들 ID가 부모 앱 번들 ID를 '
          '접두사로 쓰지 않아 Xcode가 거절합니다. '
          'Delete Fix가 project.pbxproj의 확장 번들 ID를 부모 번들 기준으로 '
          '자동 정렬합니다.',
      detector: failureLogLooksLikeEmbeddedBinaryBundlePrefix,
      safety: AutoFixSafety.cacheOnly,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? ((_) {});
        if (projectRoot == null || projectRoot.isEmpty) {
              put('▌ ⚠ 프로젝트 루트를 알 수 없어 bundle prefix 자동 수리를 건너뜁니다.');
              return 'missing_project_root';
        }
        final File pbx = File(
              '$projectRoot/ios/Runner.xcodeproj/project.pbxproj',
        );
        final String? parent = (() {
          if (logText == null || logText.isEmpty) return null;
              final RegExp m = RegExp(
                r'Building\s+([A-Za-z0-9_.-]+)\s+for device',
              );
          return m.firstMatch(logText)?.group(1)?.trim();
        })();
        final String? fallbackParent = await readFlutterIosRunnerBundleId(
          projectRoot,
        );
        final String effectiveParent = (parent != null && parent.isNotEmpty)
            ? parent
                : (fallbackParent ?? '');
        if (effectiveParent.isEmpty) {
              put('▌ ⚠ 부모 앱 번들 ID를 찾지 못해 자동 수리를 건너뜁니다.');
              return 'missing_parent_bundle';
        }
        final EmbeddedBundlePrefixPatchResult r =
            await applyEmbeddedBundlePrefixFix(
          pbxprojFile: pbx,
          parentBundleId: effectiveParent,
        );
        final List<String> plistPatched =
            await patchMissingExtensionCfBundleIdentifier(
          projectRoot: projectRoot,
        );
        if (!r.changed) {
              put('▌ ✓ 확장 번들 ID가 이미 부모(`$effectiveParent`) 기준으로 정렬되어 있어요.');
          if (plistPatched.isNotEmpty) {
                put('▌ ✓ 확장 Info.plist 누락 키 자동 복구 (${plistPatched.length}개)');
            for (final String path in plistPatched.take(4)) {
                  put('▌   · $path');
            }
          }
          return null;
        }
            put('▌ ✓ 확장 번들 ID 정렬 완료 (parent: `$effectiveParent`)');
        for (final String line in r.patchedIds.take(6)) {
              put('▌   · $line');
        }
        if (r.patchedIds.length > 6) {
              put('▌   · … 외 ${r.patchedIds.length - 6}개');
        }
        if (plistPatched.isNotEmpty) {
              put('▌ ✓ 확장 Info.plist 누락 키 자동 복구 (${plistPatched.length}개)');
          for (final String path in plistPatched.take(4)) {
                put('▌   · $path');
          }
        }
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'ios_appex_duplicate_bundle_id',
      koTitle: '앱 확장(.appex) 번들 ID 중복 (DuplicateIdentifier)',
      koOneLineCause:
          '원인: Share·Content Blocker 등 확장 타깃의 '
          'PRODUCT_BUNDLE_IDENTIFIER가 메인 앱과 같아 installd가 '
          'DuplicateIdentifier(MIInstaller 57)로 설치를 거절합니다. '
          'Delete Fix가 각 확장을 `메인앱ID.확장폴더명` 으로 자동 분리합니다.',
      detector: failureLogLooksLikeIosAppexDuplicateBundleId,
      safety: AutoFixSafety.needsConfirm,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? ((_) {});
        if (projectRoot == null || projectRoot.isEmpty) {
              put('▌ ⚠ 프로젝트 루트를 알 수 없어 appex 번들 ID 자동 수리를 건너뜁니다.');
              return 'missing_project_root';
        }
        final File pbx = File(
              '$projectRoot/ios/Runner.xcodeproj/project.pbxproj',
        );
        final String? parent = (() {
          if (logText == null || logText.isEmpty) return null;
              final RegExp m = RegExp(
                r'Building\s+([A-Za-z0-9_.-]+)\s+for device',
              );
          return m.firstMatch(logText)?.group(1)?.trim();
        })();
        final String? fallbackParent = await readFlutterIosRunnerBundleId(
          projectRoot,
        );
        final String effectiveParent = (parent != null && parent.isNotEmpty)
            ? parent
                : (fallbackParent ?? '');
        if (effectiveParent.isEmpty) {
              put('▌ ⚠ 메인 앱 번들 ID를 찾지 못해 자동 수리를 건너뜁니다.');
              return 'missing_parent_bundle';
        }
        final AppexDuplicateBundleIdPatchResult r =
            await applyAppexDuplicateBundleIdFix(
          pbxprojFile: pbx,
          mainBundleId: effectiveParent,
        );
        if (!r.changed) {
              put('▌ ✓ 확장 번들 ID가 이미 메인(`$effectiveParent`)과 구분되어 있어요.');
          return null;
        }
            put('▌ ✓ appex 번들 ID 중복 제거 (메인: `$effectiveParent`)');
        for (final String line in r.patchedIds.take(8)) {
              put('▌   · $line');
        }
        if (r.patchedIds.length > 8) {
              put('▌   · … 외 ${r.patchedIds.length - 8}개');
        }
            put('▌ 자동 재빌드·재설치를 한 번 시도합니다.');
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'xcode_info_plist_sync_group_collision',
      koTitle: 'Xcode Info.plist 충돌 (file-system-synchronized group)',
      koOneLineCause:
          '원인: Xcode 16 file-system-synchronized 그룹이 '
          'Info.plist 를 Copy Bundle Resources 로 포함하는데, 타깃 설정의 '
          'GENERATE_INFOPLIST_FILE=YES 가 같은 Info.plist 를 또 만들어 '
          '"Multiple commands produce …/Info.plist" 로 실패합니다. '
          'pbxproj 에 PBXFileSystemSynchronizedBuildFileExceptionSet 을 추가해 '
          '동기화 그룹에서 Info.plist 만 제외하면 해결돼요.',
      detector: failureLogLooksLikeDuplicateInfoPlistOutputs,
      safety: AutoFixSafety.cacheOnly,
      remediation:
          ({
            void Function(String)? log,
            String? projectRoot,
            String? logText,
          }) async {
        final void Function(String) put = log ?? ((_) {});
        if (projectRoot == null || projectRoot.isEmpty) {
              put('▌ ⚠ 프로젝트 루트를 알 수 없어 자동 수리 건너뜀');
              return 'missing_project_root';
        }
        if (logText == null || logText.isEmpty) {
              put('▌ ⚠ 빌드 로그가 비어 자동 수리 건너뜀');
              return 'missing_log_text';
        }
        final XcodeInfoPlistFixResult r =
            await XcodeInfoPlistCollisionFix.remediate(
          projectRoot: projectRoot,
          logText: logText,
          log: put,
        );
        switch (r.outcome) {
          case XcodeInfoPlistFixOutcome.patched:
                put('▌ ✓ pbxproj ${r.patchedFiles.length}개 패치 — 자동 재시도');
            return null;
          case XcodeInfoPlistFixOutcome.alreadyApplied:
                put('▌ ✓ 이미 패치된 상태 — 자동 재시도');
            return null;
          case XcodeInfoPlistFixOutcome.noMatch:
                return 'no_collision_in_log';
          case XcodeInfoPlistFixOutcome.error:
                return r.errorMessage ?? 'patch_error';
        }
      },
    ),
    BuildAutoFixPattern(
      id: 'ios_install_framework_signature_invalid',
      koTitle: 'iPhone 설치 실패 — Frameworks 안 .framework 서명 불일치 (0xe8008014)',
      koOneLineCause:
          '원인: Runner.app 안의 임베디드 framework (예: '
          'objective_c.framework, Flutter.framework, Pod 라이브러리 등) 가 '
          'Runner 본체와 다른 서명을 가지고 있어 installd 가 거부합니다. '
          '대개 옛 build/ios 산출물에 새 Pod 가 섞였을 때 발생해요. '
          '가벼운 복구: build/ios 만 지우고 재빌드. 무거운 복구: Pods + '
          'Podfile.lock + build 전체 정리 후 pod install + 재빌드.',
      detector: failureLogLooksLikeIosDeviceInstallCodeSignature,
      safety: AutoFixSafety.cacheOnly,
      remediation:
          ({
            void Function(String)? log,
            String? projectRoot,
            String? logText,
          }) async {
        final void Function(String) put = log ?? ((_) {});
            put('▌ → 자동 복구: 이번 빌드의 build/ios 만 정리합니다 (Pod 산출물은 유지)');
            // Walk active jobs / pending crash to find the project root. The
            // registry doesn't have direct project context, so we look for the
            // most recently launched project via the LastKnownIphone store.
        try {
              // Best-effort: look at all "build/ios" subdirs under common project
              // locations. Conservative — we only delete one well-known path
              // pattern and only when it exists.
          final Directory home = Directory(
                Platform.environment['HOME'] ?? '/tmp',
          );
              final Directory appDev = Directory('${home.path}/Desktop/appDev');
          int cleaned = 0;
          if (await appDev.exists()) {
            await for (final FileSystemEntity ent in appDev.list(
              recursive: true,
              followLinks: false,
            )) {
              if (ent is! Directory) continue;
                  if (!ent.path.endsWith('/build/ios')) continue;
                  // Only clean if it has a recent .app (within last 30 min).
                  final Directory iphoneos = Directory('${ent.path}/iphoneos');
              if (!await iphoneos.exists()) continue;
              final FileStat st = await iphoneos.stat();
              if (DateTime.now().difference(st.modified) >
                  const Duration(minutes: 30)) {
                continue;
              }
              try {
                await iphoneos.delete(recursive: true);
                    put('▌ ✓ 청소: ${ent.path}/iphoneos');
                cleaned++;
              } catch (e) {
                    put('▌ ⚠ 청소 실패: ${ent.path}/iphoneos — $e');
              }
            }
          }
              put(
                cleaned == 0
                    ? '▌ ⚠ 정리 대상 못 찾음. 수동: '
                          '`rm -rf <project>/build/ios && flutter build ios --release`'
                    : '▌ ✓ $cleaned개 폴더 정리 완료. 「재설치」를 다시 누르세요.',
              );
        } catch (e) {
              put('▌ ⚠ 자동 정리 중 예외: $e');
              return 'scan_failed:$e';
        }
            put('');
            put('▌ 그래도 안 되면 (무거운 복구):');
            put('   cd <project>');
            put('   rm -rf ios/Pods ios/Podfile.lock build');
            put('   ( cd ios && pod install )');
            put('   flutter build ios --release');
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'device_not_registered_in_developer_account',
      koTitle: 'Mac/iPhone 이 개발자 계정에 등록 안 됨',
      koOneLineCause:
          '원인: xcodebuild 의 자동 서명 단계까지 갔지만 이 Mac '
          '(또는 iPhone) 이 Apple Developer 계정에 development 기기로 등록돼 '
          '있지 않아 프로파일에 포함될 수 없어요. 빌드 명령에 '
          '`-allowProvisioningDeviceRegistration` 가 빠지면 막힙니다. '
          'Delete Fix 최신 빌드의 Terminal 레시피는 이 플래그를 자동 포함합니다.',
      detector: failureLogLooksLikeDeviceNotRegisteredInDeveloperAccount,
      safety: AutoFixSafety.externalAction,
      autoRetryAfterFix: false,
      remediation:
          ({
            void Function(String)? log,
            String? projectRoot,
            String? logText,
          }) async {
        final void Function(String) put = log ?? ((_) {});
            put('▌ ─── 자동 진단: 기기 등록 + allowProvisioningDeviceRegistration ───');
            put(
              '▌ 1) 앱으로 돌아가 같은 프로젝트의 「Mac 빌드 (Terminal)」 또는 '
              '「재설치」를 한 번 더 누르세요.',
            );
            put(
              '▌ 2) 새 Terminal 스크립트는 xcodebuild 에 '
              '`-allowProvisioningUpdates -allowProvisioningDeviceRegistration` '
              '두 플래그를 함께 넘깁니다.',
            );
            put(
              '▌ 3) 그래도 막히면: Xcode 실행 → Settings → Accounts → Apple 계정 '
              '로그인 확인 → 프로젝트 열고 Signing & Capabilities → Team 선택 → '
              '한 번 「Try Again」 을 눌러주면 첫 등록이 처리됩니다.',
            );
            put(
              '▌ 4) Apple Developer 무료 계정도 등록 가능합니다 (배포는 안 되지만 '
              '로컬 빌드/설치는 됩니다).',
            );
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'network_extension_ad_hoc_signing',
      koTitle: 'Network Extension · CODE_SIGN_IDENTITY=- 충돌',
      koOneLineCause:
          '원인: VPN/DNS Proxy 확장 타깃은 임시 서명(CODE_SIGN_IDENTITY=-)으로 '
          '빌드할 수 없습니다. 예전 Mac Terminal 스크립트가 이 옵션을 넣어 '
          'VeilDNSProxy 같은 확장에서 실패합니다.',
      detector: failureLogLooksLikeAdHocSigningConflictsWithEntitlements,
      safety: AutoFixSafety.externalAction,
      autoRetryAfterFix: false,
      remediation:
          ({
            void Function(String)? log,
            String? projectRoot,
            String? logText,
          }) async {
        final void Function(String) put = log ?? ((_) {});
            put('▌ ─── Network Extension 서명 (자동 교정) ───');
            put('▌ 1) Delete Fix → Mac 탭 → 같은 프로젝트 「Mac 빌드 (Terminal)」');
            put(
              '▌    → 새 스크립트는 **CODE_SIGN_IDENTITY=- 를 빼고** '
              '`-allowProvisioningUpdates` 만 씁니다.',
            );
            put('▌ 2) Xcode: 메인 앱 + 확장(VeilDNSProxy 등) 각각');
            put(
              '▌    Signing & Capabilities → Automatically manage signing → Team',
            );
            put(
              '▌ 3) VPN/DNS Entitlement 는 **유료 Apple Developer Program** 이 '
              '필요할 수 있습니다 (Personal Team 불가).',
            );
            put('▌ 4) Xcode에서 Cmd+B 가 성공한 뒤 Terminal 을 다시 실행하세요.');
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'mac_app_bundle_path_mismatch',
      koTitle: 'Mac .app 이름/경로 불일치 (빌드 성공 · 실행 실패)',
      koOneLineCause:
          '원인: Xcode는 `PRODUCT_NAME` 으로 `.app` 을 만들었는데 '
          'Terminal 스크립트가 `pubspec.yaml` 이름만 찾거나, '
          '`-derivedDataPath` 없이 DerivedData 에만 산출물이 있었어요.',
      detector: failureLogLooksLikeMacAppBundlePathMismatch,
      safety: AutoFixSafety.externalAction,
      autoRetryAfterFix: false,
      remediation:
          ({
            void Function(String)? log,
            String? projectRoot,
            String? logText,
          }) async {
        final void Function(String) put = log ?? ((_) {});
            put('▌ ─── Mac .app 이름 불일치 ───');
            put(
              '▌ Mac 탭 → **Mac 빌드 (Terminal)** 을 다시 눌러 '
              'mac_build_*.sh 를 갱신하세요.',
            );
            put(
              '▌ 최신 스크립트: `-derivedDataPath build/macos` + '
              'Release 폴더에서 실제 `.app` 검색 후 `open -W`.',
            );
            put(
              '▌ Xcode → Runner → Build Settings → **Product Name** 과 '
              'pubspec `name:` 이 다르면 정상입니다 — 경로는 PRODUCT_NAME 기준.',
            );
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'mac_destination_ios_sdk_mismatch',
      koTitle: 'macOS destination · iOS SDK 불일치',
      koOneLineCause:
          '원인: iOS 전용 프로젝트인데 xcodebuild 에 '
          '`-destination platform=macOS` 를 넘겨 iPhoneOS SDK 로 빌드되다 실패합니다.',
      detector: failureLogLooksLikeMacDestinationButIosSdk,
      safety: AutoFixSafety.externalAction,
      autoRetryAfterFix: false,
      remediation:
          ({
            void Function(String)? log,
            String? projectRoot,
            String? logText,
          }) async {
        final void Function(String) put = log ?? ((_) {});
            put('▌ ─── 빌드 플랫폼 자동 교정 ───');
            put(
              '▌ Delete Fix 최신 빌드는 project.pbxproj 를 읽어 '
              'iOS 전용이면 Mac 탭에서도 `generic/platform=iOS` + USB iPhone 설치로 '
              'Terminal 스크립트를 만듭니다.',
            );
            put(
              '▌ Mac 탭에서 「Mac 빌드 (Terminal)」을 다시 눌러 '
              '~/Library/Caches/dev.rogan.deletefix/mac_build_*.sh 를 갱신하세요.',
            );
            put('▌ iOS 앱이면 Xcode 상단에서 iPhone/Any iOS Device 로 Cmd+B 테스트.');
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'ios_native_assets_objective_c',
      koTitle: 'iOS native assets (objective_c) 누락',
      koOneLineCause:
          '원인: 꼬인 build/ 캐시 — NativeAssetsManifest 는 objective_c 를 '
          '가리키는데 build/native_assets/ios 가 비어 있어요. '
          'Delete Fix 가 flutter clean + build/ 전체 삭제(Deep Clean) 후 재시도합니다.',
      detector: failureLogLooksLikeIosNativeAssetsObjectiveCMissing,
      safety: AutoFixSafety.cacheOnly,
      autoRetryAfterFix: true,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? ((_) {});
        if (projectRoot == null || projectRoot.isEmpty) {
              return 'missing_project_root';
        }
        final bool ok = await FlutterIosNativeAssetsFix.remediateDeepClean(
          projectRoot: projectRoot,
          log: put,
              logText: logText ?? '',
        );
            if (!ok) return 'deep_clean_failed';
            put('▌ ✓ Deep Clean 완료 — 자동 재시도');
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'flutter_tool_crash_deletion_race',
      koTitle: 'flutter_tools 크래시 — 빌드 산출물 삭제 경쟁 (TOCTOU)',
      koOneLineCause:
          '원인: `flutter build ios` 가 재빌드 직전 stale '
          '`build/ios/iphoneos/Runner.app` 등을 지우려는데 이미 없어서 '
          '`FileSystemException: Deletion failed … errno = 2` 로 죽어요. '
          '앱 코드/설정 문제가 아니라 flutter_tools 자체의 일회성 경쟁 상태 — '
          'Delete Fix가 즉시 한 번 재시도합니다.',
      detector: failureLogLooksLikeFlutterToolCrashDeletionRace,
      safety: AutoFixSafety.cacheOnly,
      autoRetryAfterFix: true,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? ((_) {});
            put('▌ ✓ flutter_tools 일회성 삭제 경쟁 — 수리할 것 없음, 자동 재시도');
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'stale_provisioning_profile_file',
      koTitle: '삭제된 .mobileprovision 경로 (stale signing)',
      koOneLineCause:
          '원인: Xcode가 더 이상 없는 수동 provisioning profile '
          '파일을 `project.pbxproj`에서 참조하고 있어요. '
          'Delete Fix가 경로를 제거하고 Automatic signing으로 되돌립니다.',
      detector: failureLogLooksLikeStaleProvisioningProfileFile,
      safety: AutoFixSafety.cacheOnly,
      autoRetryAfterFix: true,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? ((_) {});
        if (projectRoot == null || projectRoot.isEmpty) {
              put('▌ ⚠ 프로젝트 루트를 알 수 없어 provisioning 자동 수리를 건너뜁니다.');
              return 'missing_project_root';
        }
        if (logText == null || logText.isEmpty) {
              return 'missing_log_text';
        }
        final XcodeStaleProvisioningProfileFixResult r =
            await XcodeStaleProvisioningProfileFix.remediate(
          projectRoot: projectRoot,
          logText: logText,
          log: put,
        );
        if (r.outcome == XcodeStaleProvisioningProfileFixOutcome.patched) {
              put('▌ ✓ stale PROVISIONING_PROFILE 제거 — 자동 재시도');
          return null;
        }
            return r.errorMessage ?? 'no_patch';
      },
    ),
    BuildAutoFixPattern(
      id: 'ios_entitlement_provisioning_mismatch',
      koTitle: 'Entitlement · App Group · Default Web Browser 서명 실패',
      koOneLineCause:
          '원인: Apple 미승인 entitlement(Default Web Browser), '
          'wildcard provisioning profile(*), App Groups 미등록, 또는 '
          'Xcode Accounts 미로그인. Delete Fix가 dev용 web-browser 제거, '
          '확장 타깃 Team·Automatic signing, stale profile 정리 후 1회 재시도합니다.',
      detector: failureLogLooksLikeIosEntitlementProvisioningMismatch,
      safety: AutoFixSafety.cacheOnly,
      autoRetryAfterFix: true,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? ((_) {});
        if (projectRoot == null || projectRoot.isEmpty) {
              return 'missing_project_root';
        }
        if (logText == null || logText.isEmpty) {
              return 'missing_log_text';
        }
        final IosEntitlementProvisioningFixResult r =
            await IosEntitlementProvisioningFix.remediate(
          projectRoot: projectRoot,
          logText: logText,
          log: put,
        );
        if (r.outcome == IosEntitlementProvisioningFixOutcome.patched) {
              put('▌ ✓ entitlement/provisioning self-heal — 자동 재시도');
          if (failureLogLooksLikeIosNoXcodeAccount(logText)) {
            put(
                  '▌ ⚠ Xcode → Settings → Accounts 에 Apple ID 가 없으면 '
                  'Team·App Group 프로파일이 생성되지 않아요.',
            );
          }
              if (failureLogLooksLikeIosAppGroupsProvisioningMismatch(
                logText,
              )) {
            put(
                  '▌ App Groups: developer.apple.com → Identifiers → App ID 에 '
                  '`group.com.isle.app` 등 그룹을 등록했는지 확인하세요.',
            );
          }
          return null;
        }
            return r.errorMessage ?? 'no_patch';
      },
    ),
    BuildAutoFixPattern(
      id: 'receive_sharing_intent_extension_plugin',
      koTitle:
          'receive_sharing_intent · Share Extension (addApplicationDelegate)',
      koOneLineCause:
          '원인: Share Extension(IsleShareExtension)이 있는 프로젝트에서 '
          '`receive_sharing_intent` 플러그인이 `addApplicationDelegate` 를 '
          '호출해 Xcode가 거부합니다. Delete Fix가 `#if !APPLICATION_EXTENSION` '
          '가드를 넣고 한 번 더 빌드합니다.',
      detector: failureLogLooksLikeReceiveSharingIntentExtensionPlugin,
      safety: AutoFixSafety.cacheOnly,
      autoRetryAfterFix: true,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? ((_) {});
        if (projectRoot == null || projectRoot.isEmpty) {
              return 'missing_project_root';
        }
        if (logText == null || logText.isEmpty) {
              return 'missing_log_text';
        }
        final ReceiveSharingIntentExtensionFixResult r =
            await ReceiveSharingIntentExtensionFix.remediate(
          projectRoot: projectRoot,
          logText: logText,
          log: put,
        );
        if (r.outcome == ReceiveSharingIntentExtensionFixOutcome.patched) {
              put('▌ ✓ receive_sharing_intent 가드 적용 — 자동 재시도');
          return null;
        }
            if (r.outcome ==
                ReceiveSharingIntentExtensionFixOutcome.alreadyOk) {
              put('▌ receive_sharing_intent: 이미 패치됨 — 재빌드만 필요할 수 있어요');
          return null;
        }
            return r.errorMessage ?? 'no_patch';
      },
    ),
    BuildAutoFixPattern(
      id: 'provisioning_profile_missing',
      koTitle: 'Provisioning profile 없음 — `-allowProvisioningUpdates` 누락',
      koOneLineCause:
          '원인: xcodebuild 가 매칭되는 provisioning profile 을 못 '
          '찾았고, 빌드 명령에 `-allowProvisioningUpdates` 가 빠져 있어요. '
          '예전 Mac Terminal 빌드 스크립트가 이 플래그를 안 넘겨서 발생합니다. '
          'Delete Fix 최신 빌드의 Terminal 레시피는 이 플래그를 자동 포함합니다 — '
          '앱에서 「Terminal 빌드」를 다시 한 번 누르면 새 스크립트가 생성돼 해결됩니다.',
      detector: failureLogLooksLikeProvisioningProfileMissing,
      safety: AutoFixSafety.externalAction,
      autoRetryAfterFix: false,
      remediation:
          ({
            void Function(String)? log,
            String? projectRoot,
            String? logText,
          }) async {
        final void Function(String) put = log ?? ((_) {});
            put(
              '▌ ─── 자동 진단: provisioning profile + allowProvisioningUpdates ───',
            );
            put(
              '▌ 1) 앱으로 돌아가 같은 프로젝트의 「Mac 빌드 (Terminal)」 또는 '
              '「재설치」를 한 번 더 누르세요.',
            );
            put(
              '▌ 2) Delete Fix 가 새 Terminal 스크립트를 만들고, 이번에는 '
              '`xcodebuild ... -allowProvisioningUpdates build` 로 호출합니다.',
            );
            put(
              '▌ 3) 그래도 안 되면: Xcode 에서 프로젝트 열기 → Signing & '
              'Capabilities → **Automatically manage signing** 을 켜고 Team 을 '
              '선택한 뒤 다시 시도하세요.',
            );
            put(
              '▌ 참고: 옛날 스크립트가 ~/Library/Caches/dev.rogan.deletefix/ 에 '
              '캐시돼 있으면 그 파일은 옛 명령을 그대로 실행합니다. 새 빌드는 '
              '자동으로 그 위에 덮어쓰여요.',
            );
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'device_tunnel_lost',
      koTitle: 'iPhone 통신 끊김 (CoreDevice vs lockdownd 계층 불일치)',
      koOneLineCause:
          '원인: iPhone 은 Mac 에 USB 로 꽂혀 있고 Finder 도 보지만 '
          'CoreDevice(`devicectl`) 터널만 끊겨 있어요. lockdownd 경로 도구 '
          '(ios-deploy) 가 있으면 그 길로 우회할 수 있고, 없으면 brew 로 자동 설치합니다.',
      detector: failureLogLooksLikeDeviceTunnelLost,
      // Remediation does prep work (probe layer, install ios-deploy) but
      // can't actually run the install for the user — they need to re-tap
      // 재설치 so the build artifacts are fresh. So: cacheOnly = false, no
      // auto-retry. Whether the next attempt succeeds depends on whether
      // ios-deploy install worked + whether the iPhone is still reachable.
      safety: AutoFixSafety.externalAction,
      autoRetryAfterFix: false,
      remediation:
          ({
            void Function(String)? log,
            String? projectRoot,
            String? logText,
          }) async {
        final void Function(String) put = log ?? ((_) {});

            // Step 1 — diagnose which layer is actually broken.
        final IosDeviceConnectivityReport report =
            await IosDeviceConnectivityProbe.probe();
            put('▌ → ${report.oneLineKo()}');

        if (report.state ==
            IosConnectivityState.usbmuxdOnlyCoreDeviceBroken) {
              // The Finder-works-but-devicectl-broken case. Auto-install
              // ios-deploy so the next 「재설치」 picks the lockdownd path.
          final bool already = await IosDeployBootstrap.isInstalled();
          if (!already) {
                put('▌ → ios-deploy 가 PATH 에 없어요. brew 로 자동 설치 시도');
            final IosDeployBootstrapResult r =
                await IosDeployBootstrap.installViaBrew(log: put);
            if (!r.installed) {
                  put(
                    '▌ ⚠ 자동 설치 실패 — 터미널에서 `brew install ios-deploy` '
                    '를 직접 실행해 주세요. 설치가 끝나면 Delete Fix 가 다음 '
                    '재설치에서 자동으로 사용합니다.',
                  );
              return r.error;
            }
          } else {
                put(
                  '▌ ✓ ios-deploy 는 이미 설치돼 있어요 — 다음 재설치에서 '
                  '자동으로 우선 시도됩니다.',
                );
          }
              put('');
              put('▌ ─── 다음 한 번 더 「재설치」 누르세요 ───');
              put(
                '▌ Delete Fix 가 ios-deploy 경로로 우회 설치합니다. '
                'CoreDevice 가 살아나기를 기다릴 필요 없어요.',
              );
          return null;
        }

            // Generic fallback (neither / coreDeviceOnly / both): refresh the
            // device list and tell the user what to check.
            put('▌ → CoreDevice 기기 목록 새로고침 (`xcrun devicectl list devices`)');
        try {
              final ProcessResult r = await Process.run('xcrun', const <String>[
                'devicectl',
                'list',
                'devices',
              ]).timeout(const Duration(seconds: 8));
          final String out = r.stdout.toString().trim();
          if (out.isNotEmpty) {
                for (final String line in out.split('\n').take(8)) {
                  put('   $line');
            }
          }
        } catch (e) {
              put('▌ ⚠ devicectl list devices 실패: $e (건너뜀)');
        }
            put('');
            put('▌ ─── 점검할 곳 ───');
            put('▌ 1) iPhone 화면을 켜고 잠금을 해제하세요.');
            put(
              '▌ 2) Mac 신뢰 프롬프트가 뜨면 「신뢰」를 탭하세요. '
              '(USB 케이블을 한 번 뽑았다 다시 꽂으면 프롬프트가 다시 나옵니다.)',
            );
            put('▌ 3) iPhone → 설정 → 개인정보 보호 및 보안 → **개발자 모드 ON**');
            put(
              '▌ 4) Finder 사이드바에 iPhone 이 보이는지 확인 — 보이면 '
              'ios-deploy 를 설치해 우회할 수 있어요.',
            );
            put('▌ 5) 그 다음 Delete Fix 에서 「재설치」를 다시 누르세요.');
        return null;
      },
    ),

    // ──────────────────────────────────────────────────────────────────────
    // Rule-based: FamilyControlsError.passcodeRequired removed in iOS 18.
    // Deterministic; runs BEFORE the AI fallback so we never spend tokens
    // on a problem we already know exactly how to fix.
    // ──────────────────────────────────────────────────────────────────────
    BuildAutoFixPattern(
      id: 'swift_family_controls_passcode_required_removed',
      koTitle: 'FamilyControls.passcodeRequired (iOS 18에서 제거됨)',
      koOneLineCause:
          '원인: iOS 18 SDK에서 `FamilyControlsError.passcodeRequired` 케이스가 '
          '삭제됐어요. `@unknown default:` 가 같은 switch 에 있으므로 해당 case '
          '두 줄만 지우면 안전하게 컴파일됩니다.',
      detector: failureLogLooksLikeFamilyControlsPasscodeRequiredRemoved,
      safety: AutoFixSafety.cacheOnly,
      autoRetryAfterFix: true,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? (_) {};
        if (projectRoot == null || projectRoot.isEmpty) {
              return 'missing_project_root';
        }
            final int n =
                await SwiftIosSdkApiPatches.removeFamilyControlsPasscodeRequiredCase(
          projectRoot: projectRoot,
          log: put,
        );
        if (n == 0) {
              put('▌ ⚠ 패턴은 감지됐지만 매칭되는 코드 블록을 찾지 못했어요.');
              return 'no_match_in_source';
        }
            put('▌ ✓ $n 개 파일 패치 완료 (.bak 백업 보관).');
        return null;
      },
    ),

    // ──────────────────────────────────────────────────────────────────────
    // Rule-based: SecTaskCreateFromSelf / SecTaskCopyValueForEntitlement
    // (macOS-only Security APIs) used inside iOS Runner sources.
    // ──────────────────────────────────────────────────────────────────────
    BuildAutoFixPattern(
      id: 'swift_sectask_macos_only_on_ios',
      koTitle:
          'SecTaskCreateFromSelf / SecTaskCopyValueForEntitlement '
          '(iOS에 없는 macOS 전용 API)',
      koOneLineCause:
          '원인: `SecTaskCreateFromSelf`·`SecTaskCopyValueForEntitlement` 는 '
          'macOS 전용 Security API라 iOS Runner 에서 컴파일되지 않아요. '
          'iOS는 프로비저닝 프로파일이 엔타이틀먼트를 강제하므로 런타임 체크 '
          '함수 본문을 `return true` 로 안전하게 stub 처리합니다.',
      detector: failureLogLooksLikeMacOsOnlySecTaskOnIos,
      safety: AutoFixSafety.cacheOnly,
      autoRetryAfterFix: true,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? (_) {};
        if (projectRoot == null || projectRoot.isEmpty) {
              return 'missing_project_root';
        }
            final int n =
                await SwiftIosSdkApiPatches.stubMacOsOnlySecTaskApisOnIos(
          projectRoot: projectRoot,
          log: put,
        );
        if (n == 0) {
              put('▌ ⚠ 패턴은 감지됐지만 매칭되는 함수를 찾지 못했어요.');
              return 'no_match_in_source';
        }
            put('▌ ✓ $n 개 파일 patch 완료 (.bak 백업 보관).');
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'swift_ambiguous_device_activity_init',
      koTitle: 'Swift Ambiguous init (DeviceActivityName.init)',
      koOneLineCause:
          '원인: Swift/Xcode 오버로드 해석 차이로 `map(DeviceActivityName.init)` 같은 '
          '`Type.init` 참조가 모호해져 컴파일이 멈춥니다. '
          'Delete Fix는 이를 `map { Type(\$0) }` 형태로 자동 교정합니다.',
      detector: failureLogLooksLikeSwiftAmbiguousDeviceActivityInit,
      safety: AutoFixSafety.cacheOnly,
      autoRetryAfterFix: true,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? (_) {};
        if (projectRoot == null || projectRoot.isEmpty) {
              return 'missing_project_root';
        }
        final int n =
            await SwiftIosSdkApiPatches.patchAmbiguousDeviceActivityInitMap(
          projectRoot: projectRoot,
          log: put,
        );
        if (n == 0) {
              put('▌ ⚠ Ambiguous init 패턴은 감지됐지만 매칭 소스를 못 찾았어요.');
              return 'no_match_in_source';
        }
            put('▌ ✓ $n 개 파일 patch 완료 (.bak 백업 보관).');
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'swift_missing_apple_framework_import',
      koTitle: 'Swift Apple 프레임워크 import 누락',
      koOneLineCause:
          '원인: `DeviceActivityCenter` 등 Apple 시스템 프레임워크 심볼을 참조하는 `.swift` '
          '파일에 `#if canImport(...) import ... #endif` 가 빠져 컴파일이 멈춥니다. '
          'Delete Fix가 누락된 프레임워크 import를 자동 추가합니다.',
      detector: failureLogLooksLikeSwiftMissingAppleFrameworkImport,
      safety: AutoFixSafety.cacheOnly,
      autoRetryAfterFix: true,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? (_) {};
        if (projectRoot == null || projectRoot.isEmpty) {
          put('▌ ⚠ 프로젝트 루트를 알 수 없어 프레임워크 import 자동 수리를 건너뜁니다.');
          return 'missing_project_root';
        }
        if (logText == null || logText.isEmpty) {
          return 'missing_log_text';
        }
        final int n =
            await SwiftIosSdkApiPatches.addMissingAppleFrameworkImports(
          projectRoot: projectRoot,
          logText: logText,
          log: put,
        );
        if (n == 0) {
          return 'no_missing_framework_import_applied';
        }
        put('▌ ✓ $n 개 파일 import 추가 완료 (.bak 백업 보관).');
        return null;
      },
    ),
    BuildAutoFixPattern(
      id: 'swift_target_membership_missing',
      koTitle: 'Swift 심볼 누락 (Target Membership 자동 복구)',
      koOneLineCause:
          '원인: `Cannot find \'X\' in scope` 는 정의 파일(.swift)이 디스크에는 있지만 '
          'Runner 타깃 멤버십에서 빠졌을 때 자주 발생합니다. '
          'Delete Fix가 `project.pbxproj`에 누락된 file/build/group/sources 항목을 '
          '자동 추가합니다.',
      detector: failureLogLooksLikeSwiftCannotFindInScope,
      safety: AutoFixSafety.cacheOnly,
      autoRetryAfterFix: true,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? (_) {};
        if (projectRoot == null || projectRoot.isEmpty) {
              put('▌ ⚠ 프로젝트 루트를 알 수 없어 Target Membership 자동 수리를 건너뜁니다.');
              return 'missing_project_root';
        }
        if (logText == null || logText.isEmpty) {
              put('▌ ⚠ 빌드 로그가 비어 Target Membership 자동 수리를 건너뜁니다.');
              return 'missing_log_text';
        }
        final int n = await SwiftTargetMembershipFix.remediate(
          projectRoot: projectRoot,
          logText: logText,
          log: put,
        );
        if (n == 0) {
              put('▌ Target Membership 자동 복구할 수 있는 누락 파일을 찾지 못했어요.');
              return 'no_repairable_target_membership';
        }
            put('▌ ✓ Target Membership 자동 복구 $n건 완료 — 자동 재시도');
        return null;
      },
    ),

    // ──────────────────────────────────────────────────────────────────────
    // AI-powered Swift compiler error fix.
    // Triggered for any Swift `error:` in a user-owned source file that is
    // NOT already covered by a rule-based pattern.  Calls the configured
    // AI API to get a targeted patch, applies it, and auto-retries the build.
    // ──────────────────────────────────────────────────────────────────────
    BuildAutoFixPattern(
      id: 'swift_compiler_error_ai_fix',
      koTitle: 'Swift 컴파일 에러 (AI 자동 수정)',
      koOneLineCause:
          '원인: Apple SDK 업데이트로 Swift API가 변경되거나(타입·멤버 없음, 레이블 불일치 등) '
          '소스 코드가 최신 SDK와 호환되지 않습니다. '
          'AI가 에러 위치 코드를 읽어 최소 변경 패치를 만들고 원본에 덮어씁니다 '
          '(원본은 .bak 백업 보관).',
      detector: failureLogLooksLikeSwiftUnknownCompilerError,
      safety: AutoFixSafety.cacheOnly,
      autoRetryAfterFix: true,
      remediation:
          ({
        void Function(String)? log,
        String? projectRoot,
        String? logText,
      }) async {
        final void Function(String) put = log ?? (_) {};
        if (projectRoot == null || projectRoot.isEmpty) {
              put('▌ ⚠ 프로젝트 루트를 알 수 없어 AI Swift 수정을 건너뜁니다.');
              return 'missing_project_root';
        }
        if (logText == null || logText.isEmpty) {
              put('▌ ⚠ 빌드 로그가 비어 AI Swift 수정을 건너뜁니다.');
              return 'missing_log_text';
        }
        return fixSwiftCompilerErrorsWithAi(
          logText: logText,
          projectRoot: projectRoot,
          log: put,
        );
      },
    ),
  ];

  /// What it says — feed `job.log.join('\n')` here when a job fails. Returns
  /// the list of patterns we matched (each entry already had its remediation
  /// run if safe, with messages logged into the job).
  ///
  /// When a `cacheOnly` pattern matches **and** budget allows, this also
  /// schedules an automatic retry via [autoRetry] (the caller decides what
  /// "retry" means — for iOS rebuilds it's [InstallerPipeline.rebuildAndInstall]).
  static Future<List<BuildAutoFixOutcome>> tryAutoFix({
    required Job job,
    required Future<void> Function() autoRetry,
  }) async {
    final String joined = job.log.join('\n');
    final String project = job.subtitle;
    final String? projectRoot =
        job.canonicalProjectRoot ??
        job.retrySpec?.projectRoot ??
        inferProjectRootFromJobLogLines(job.log);
    final List<BuildAutoFixOutcome> matches = <BuildAutoFixOutcome>[];

    final SelfHealJobPlan plan = await SelfHealOrchestrator.planJobRemediations(
      logText: joined,
      registry: _registry,
      generatorBuild: SelfHealOrchestrator.parseGeneratorBuildFromLog(joined),
      projectRoot: projectRoot,
    );

    final String staleHint = SelfHealOrchestrator.generatorStaleScriptHint(
      plan.generatorBuild,
    );
    if (staleHint.isNotEmpty) {
      job.appendLine(staleHint);
    }
    if (plan.skippedPatternIds.isNotEmpty) {
      job.appendLine(
        '▌ Delete Fix orchestrator: 중복·과잉 자동 수리 ${plan.skippedPatternIds.length}건 '
        '건너뜀 (그룹당 1개 · generator에 이미 포함된 수정 제외)',
      );
      for (final String s in plan.skippedPatternIds.take(4)) {
        job.appendLine('▌   · $s');
      }
      if (plan.skippedPatternIds.length > 4) {
        job.appendLine('▌   · … 외 ${plan.skippedPatternIds.length - 4}건');
      }
    }

    for (final BuildAutoFixPattern p in plan.patternsToRun) {
      if (p.id == 'swift_compiler_error_ai_fix' &&
          matches.any(
            (BuildAutoFixOutcome m) =>
                m.ranRemediation &&
                m.reason == null &&
                m.patternId.startsWith('swift_'),
          )) {
        continue;
      }
      final bool budget = await _AutoFixBudget.hasRoom(p.id, project);
      if (!budget) {
        job.appendLine('');
        job.appendLine('▌ ─── Delete Fix 자동 수리: 한도 초과 ───');
        job.appendLine('▌ 패턴: ${p.koTitle}');
        job.appendLine(
          '▌ 1시간 안에 같은 패턴을 2번 이상 고쳤어요. 무한 루프 방지를 위해 '
          '이번엔 자동 수리를 건너뜁니다. 위의 로그를 「전체 진단 복사」로 AI에 붙여 주세요.',
        );
        matches.add(
          BuildAutoFixOutcome(
          patternId: p.id,
          ranRemediation: false,
          retried: false,
            reason: 'budget_exhausted',
          ),
        );
        continue;
      }

      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix 자동 수리 시도 ───');
      job.appendLine('▌ 감지: ${p.koTitle}');
      job.appendLine('▌ ${p.koOneLineCause}');

      String? failure;
      try {
        failure = await p.remediation(
          log: job.appendLine,
          projectRoot: projectRoot,
          logText: joined,
        );
      } catch (e) {
        failure = 'exception: $e';
      }

      if (failure != null) {
        job.appendLine('▌ ✗ 자동 수리 실패 — $failure');
        await SilentLog.error(
          'build_auto_fix',
          'remediation_failed pattern=${p.id} reason=$failure',
        );
        matches.add(
          BuildAutoFixOutcome(
          patternId: p.id,
          ranRemediation: true,
          retried: false,
          reason: failure,
          ),
        );
        continue;
      }

      await _AutoFixBudget.recordAttempt(p.id, project);
      final String? ledgerId = SelfHealCatalog.ledgerRemedyIdForRegistryPattern(
        p.id,
      );
      if (ledgerId != null && projectRoot != null && projectRoot.isNotEmpty) {
        await SelfHealRemedyLedger.recordApplied(
          remedyId: ledgerId,
          projectRoot: projectRoot,
          generatorBuild: plan.generatorBuild,
        );
      }
      await SilentLog.info(
        'build_auto_fix',
        'remediation_ok pattern=${p.id} project=$project',
      );

      bool retried = false;
      if (p.safety == AutoFixSafety.cacheOnly && p.autoRetryAfterFix) {
        job.appendLine(
          '▌ ↻ 자동 재시도: 같은 「재설치」를 다시 실행합니다. '
          '(같은 패턴이 1시간 안에 또 뜨면 자동 수리를 건너뛰어요.)',
        );
        try {
          unawaited(autoRetry());
          retried = true;
        } catch (e) {
          job.appendLine(
            '▌ ⚠ 자동 재시도 디스패치 실패: $e — '
            '「재설치」를 한 번 더 눌러주세요.',
          );
        }
      } else {
        job.appendLine('▌ 다음 단계: 위 안내대로 직접 「재설치」를 다시 눌러주세요.');
      }

      matches.add(
        BuildAutoFixOutcome(
        patternId: p.id,
        ranRemediation: true,
        retried: retried,
        reason: null,
        ),
      );
    }

    return matches;
  }

  /// For introspection / future "what does Delete Fix know how to fix?" UI.
  static List<BuildAutoFixPattern> get knownPatterns =>
      List<BuildAutoFixPattern>.unmodifiable(_registry);
}

class BuildAutoFixOutcome {
  const BuildAutoFixOutcome({
    required this.patternId,
    required this.ranRemediation,
    required this.retried,
    this.reason,
  });

  final String patternId;
  final bool ranRemediation;
  final bool retried;
  final String? reason;
}
