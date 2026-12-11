import 'dart:io';

import 'failure_patterns.dart';
import 'flutter_ios_device_id_resolver.dart';
import 'ios_appex_duplicate_bundle_fix.dart';
import 'ios_build_duration_budget.dart';
import 'ios_build_speed_optimizer.dart';
import 'ios_device_rebuild_history.dart';
import 'ios_entitlement_provisioning_fix.dart';
import 'ios_install_framework_codesign_fix.dart';
import 'ios_install_stall_guard.dart';
import 'ios_manual_terminal_recipe.dart';
import 'ios_native_dep_tier.dart';
import 'terminal_build_watchdog.dart';
import 'terminal_phase_progress.dart';
import 'ios_pipeline_skip_optimizer.dart';
import 'project_build_fast_path.dart';
import 'ios_terminal_recipe_guard.dart';
import 'recovery_prefs.dart';
import 'flutter_ios_space_safe_build_link.dart';
import 'ios_cocoapods_prepare.dart';
import 'ios_derived_data_corruption_autofix.dart';
import 'ios_flutter_cocoapods_env.dart';
import 'ios_rebuild_crash_immunity.dart';
import 'terminal_build_log_diagnosis.dart';

/// Prepares Terminal iOS builds with the **same automation** as in-app reinstall:
/// PATH/CocoaPods, comma/space **rsync mirror**, `pod install`, bash-wrapped
/// `flutter build`, then install/launch commands.
class IosTerminalBuildOrchestrator {
  IosTerminalBuildOrchestrator._();

  /// Runs Dart-side prep (mirror, pods) and returns bash body for
  /// [ExternalTerminalRunner] (without shebang / sentinel / tee).
  static Future<IosTerminalBuildBundle> prepare({
    required String projectRoot,
    required String coreDeviceUuid,
    required String bundleIdentifier,
    String? deviceNameHint,
    bool lightweightDartPrep = false,
    void Function(String line)? log,
  }) async {
    final String root = projectRoot.trim();
    final void Function(String line) out = log ?? (_) {};
    await IosEntitlementProvisioningFix.proactiveStripDevBlockers(
      projectRoot: root,
      log: out,
    );
    final String bundle = bundleIdentifier.trim();
    final String devId = coreDeviceUuid.trim();
    final IosBuildDurationBudgetSnapshot durationBudget =
        await IosBuildDurationBudget.resolve(projectRoot: root);
    out(durationBudget.terminalBudgetLogLineKo());
    final int? lastInstallSec =
        await IosDeviceRebuildHistory.lastInstallOnlySecondsFromProjectLog(
            root);
    final int? lastTotalSec =
        await IosDeviceRebuildHistory.lastSuccessDurationSeconds(root);
    final int installTimeout =
        IosInstallStallGuard.recommendedInstallTimeoutSeconds(
      lastInstallOnlySeconds: lastInstallSec,
      lastSuccessTotalSeconds: lastTotalSec,
      tier: IosNativeDepTier.medium,
    );

    final bool pathNeedsMirror =
        FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(root);
    if (lightweightDartPrep && !pathNeedsMirror) {
      out(
        '▌ RAM 절약: 미러·pod install 은 **Terminal 스크립트**에서만 실행합니다 '
        '(Delete Fix 프로세스 안에서는 안 함).',
      );
      final String flutter = await _resolveFlutterBin();
      final bool preserveAppData =
          await RecoveryPrefs.getPreserveAppDataAcrossReinstall();
      final String fastPathEmbed = await IosPipelineSkipOptimizer.bashEmbedBlock(
        projectRoot: root,
        bundleId: bundle,
        deviceId: devId,
      );
      for (final String line in await IosPipelineSkipOptimizer.formatPlanLinesKo(
        projectRoot: root,
        bundleId: bundle,
        deviceId: devId,
      )) {
        out(line);
      }
      final PipelineSkipPlan skipPlan = await IosPipelineSkipOptimizer.analyze(
        projectRoot: root,
        bundleId: bundle,
        deviceId: devId,
      );

      final String bashBody = _composeBashBody(
        buildRoot: root,
        canonicalRoot: root,
        usedMirror: false,
        flutter: flutter,
        useBashWrapper: false,
        flutterBuildScriptPath: '',
        coreDeviceUuid: devId,
        bundleIdentifier: bundle,
        includePodInstall: true,
        deviceNameHint: deviceNameHint,
        preserveAppData: preserveAppData,
        fastPathEmbed: fastPathEmbed,
        durationBudget: durationBudget,
        installTimeoutSeconds: installTimeout,
        flutterBuildMode:
            skipPlan.useFlutterProfileBuild ? 'profile' : 'release',
      );
      return IosTerminalBuildBundle(
        bashBody: bashBody,
        buildRoot: root,
        canonicalRoot: root,
        usedMirror: false,
        durationBudget: durationBudget,
      );
    }
    if (lightweightDartPrep && pathNeedsMirror) {
      out(
        '▌ RAM 절약이지만 경로에 **공백·쉼표** — Delete Fix가 **미러 경로**를 '
        '준비한 뒤 Terminal 스크립트를 엽니다 (define flag 방지).',
      );
    }

    final IosRebuildImmunityPlan immunity =
        await IosRebuildCrashImmunity.planPreflight(root);
    immunity.logTo(out);

    FlutterIosSpaceSafeBuildSession? session;
    if (immunity.commaPath ||
        immunity.forceMirror ||
        FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(root)) {
      out(
        '▌ Terminal 빌드: 경로에 **공백·쉼표** — Delete Fix가 **미러 복사**를 '
        '먼저 끝낸 뒤 Terminal 스크립트를 엽니다.',
      );
      session = await FlutterIosSpaceSafeBuildLink.prepareSession(
        projectRoot: root,
        log: out,
        force: immunity.commaPath || immunity.forceMirror,
        skipRsyncIfFresh: await FlutterIosSpaceSafeBuildLink.mirrorLooksFresh(
          root,
        ),
      );
    }

    final String buildRoot = session?.safeBuildRoot ?? root;
    final String flutter = await _resolveFlutterBin();

    Map<String, String> env = Map<String, String>.from(Platform.environment);
    if (session != null) {
      env.addAll(FlutterIosSpaceSafeBuildLink.environmentOverlay(session));
    }
    env = await FlutterIosCocoaPodsEnv.augment(env, log: out);

    final FlutterIosCocoaPodsPrepareResult podsProbe =
        await FlutterIosCocoaPodsEnv.ensureFlutterWillSeeCocoaPods(
      baseEnv: env,
      log: out,
      iosProjectRootForRepair: buildRoot,
    );
    env = podsProbe.environment;
    final bool useBashWrapper =
        podsProbe.needsBashWrapperForFlutter || session != null;

    if (session != null) {
      out('▌ `flutter pub get` + ios/Flutter 경로 패치 (define flag 방지)');
      await Process.run(
        flutter,
        <String>['pub', 'get'],
        workingDirectory: buildRoot,
        environment: env,
      );
      await FlutterIosSpaceSafeBuildLink.patchFlutterIosGeneratedPaths(
        session,
        log: out,
      );
    }

    final bool podsOk = await IosCocoaPodsPrepare.ensurePodsInstalled(
      log: out,
      run: _processRunAdapter,
      projectRoot: buildRoot,
      env: env,
    );
    if (!podsOk) {
      out('▌ ⚠ `pod install` 실패 — Terminal에서도 같은 오류가 날 수 있어요.');
    } else {
      out('▌ Delete Fix fast-path · Dart에서 pod install 완료 — bash 중복 생략');
    }

    final IosBuildSpeedPlan speedPlan = await IosBuildSpeedOptimizer.plan(
      canonicalProjectRoot: session?.canonicalRoot ?? root,
      flutterBuildRoot: buildRoot,
      nativeDepTier: IosNativeDepTier.medium,
      log: out,
    );

    final String fastPathEmbed = await IosPipelineSkipOptimizer.bashEmbedBlock(
      projectRoot: root,
      bundleId: bundle,
      deviceId: devId,
      dartPodsAlreadyDone: podsOk,
    );
    for (final String line in await IosPipelineSkipOptimizer.formatPlanLinesKo(
      projectRoot: root,
      bundleId: bundle,
      deviceId: devId,
    )) {
      out(line);
    }

    final PipelineSkipPlan skipPlan = await IosPipelineSkipOptimizer.analyze(
      projectRoot: root,
      bundleId: bundle,
      deviceId: devId,
      dartPodsAlreadyDone: podsOk,
    );
    final List<String> flutterBuildArgs = skipPlan.useFlutterProfileBuild
        ? <String>['build', 'ios', '--profile']
        : <String>['build', 'ios', '--release'];

    final String flutterBuildScript = useBashWrapper
        ? await FlutterIosCocoaPodsEnv.writeTerminalFlutterBuildScript(
            flutterBin: flutter,
            arguments: flutterBuildArgs,
            workingDirectory: buildRoot,
            environment: env,
          )
        : '';

    String? flutterDeviceId;
    try {
      flutterDeviceId =
          await FlutterIosDeviceIdResolver.resolveFlutterInstallDeviceId(
        flutterExecutable: flutter,
        coreDeviceId: coreDeviceUuid.trim(),
        deviceNameHint: deviceNameHint,
        log: null,
      );
    } catch (_) {}

    final bool preserveAppData =
        await RecoveryPrefs.getPreserveAppDataAcrossReinstall();

    final String bashBody = _composeBashBody(
      buildRoot: buildRoot,
      canonicalRoot: session?.canonicalRoot ?? root,
      usedMirror: session != null,
      flutter: flutter,
      useBashWrapper: useBashWrapper,
      flutterBuildScriptPath: flutterBuildScript,
      coreDeviceUuid: devId,
      bundleIdentifier: bundle,
      flutterDeviceId: flutterDeviceId,
      deviceNameHint: deviceNameHint,
      preserveAppData: preserveAppData,
      fastPathEmbed: fastPathEmbed,
      durationBudget: durationBudget,
      installTimeoutSeconds: installTimeout,
      flutterBuildMode:
          skipPlan.useFlutterProfileBuild ? 'profile' : 'release',
      skipArtifactPurge: speedPlan.skipArtifactPurge,
    );

    return IosTerminalBuildBundle(
      bashBody: bashBody,
      buildRoot: buildRoot,
      canonicalRoot: session?.canonicalRoot ?? root,
      usedMirror: session != null,
      flutterBuildScriptPath:
          useBashWrapper ? flutterBuildScript : null,
      durationBudget: durationBudget,
    );
  }

  /// After Terminal fails, classify log and whether in-app reinstall can help.
  static TerminalBuildRecoveryAdvice recoveryAdviceForLog(String logText) {
    if (failureLogLooksLikeIosInstallBundleIdMismatch(logText)) {
      return TerminalBuildRecoveryAdvice(
        diagnosis: diagnoseTerminalBuildLog(logText),
        suggestInAppRebuild: true,
        headlineKo: '캐시 앱 번들 ID 불일치 · 전체 재빌드 복구',
        detailKo:
            '최근 .app의 CFBundleIdentifier가 설치 대상과 다릅니다. '
            '해당 캐시 설치를 중단하고 앱 안의 네이티브 Xcode 전체 빌드·설치로 '
            '한 번 복구합니다.',
      );
    }
    final TerminalBuildLogDiagnosis? dx = diagnoseTerminalBuildLog(logText);
    final bool commaPath =
        failureLogLooksLikeImproperlyFormattedDefineFlag(logText);
    final bool signing = failureLogLooksLikeIosDeviceInstallCodeSignature(
          logText,
        ) ||
        logText.contains('Development Team') ||
        logText.contains('Provisioning Profile');
    final bool swiftCompile = logText.contains('Swift Compiler Error');
    final bool cocoapods = failureLogLooksLikeCocoaPodsMissingOnHost(logText);

    final bool installOkLaunchLocked =
        failureLogLooksLikeIosInstallSucceededLaunchLocked(logText);

    final bool moduleCache =
        failureLogLooksLikeXcodeModuleCacheCorruption(logText);

    final bool suggestInApp = commaPath ||
        cocoapods ||
        moduleCache ||
        failureLogLooksLikeShellEnvBashMissing(logText) ||
        failureLogLooksLikeXcodeBuildDatabaseLocked(logText);

    if (moduleCache) {
      return TerminalBuildRecoveryAdvice(
        diagnosis: dx,
        suggestInAppRebuild: true,
        headlineKo: 'Xcode 모듈 캐시 손상 (Swift PCM)',
        detailKo:
            'Xcode ModuleCache.noindex 안의 .pcm 파일이 깨졌어요 (SDK 업데이트 후 흔함). '
            '새 Terminal 스크립트는 자동 감지 후 캐시를 지우고 재시도합니다. '
            '「Terminal에서 빌드」를 다시 누르면 새 스크립트가 생성됩니다.',
      );
    }

    final bool appexCollision =
        failureLogLooksLikeAppexProductNameCollision(logText);
    if (appexCollision) {
      return TerminalBuildRecoveryAdvice(
        diagnosis: dx,
        suggestInAppRebuild: true,
        headlineKo: '.appex PRODUCT_NAME 누락 (자동 복구 가능)',
        detailKo:
            '앱 확장(app extension) 타깃에 PRODUCT_NAME 설정이 빠져 있어 '
            '두 확장 모두 빈 이름(.appex)으로 빌드 → Xcode 충돌. '
            '「Terminal에서 빌드」를 다시 누르면 새 스크립트가 자동으로 '
            'PRODUCT_NAME = "\$(TARGET_NAME)"을 삽입한 뒤 빌드합니다.',
      );
    }

    if (installOkLaunchLocked) {
      return TerminalBuildRecoveryAdvice(
        diagnosis: dx,
        suggestInAppRebuild: false,
        headlineKo: '설치 완료 · 실행만 폰 잠금',
        detailKo:
            '앱은 이미 iPhone에 설치됐어요. 잠금을 해제한 뒤 홈에서 앱을 탭하거나 '
            'Delete Fix에서 「실행」을 누르세요. 재빌드는 필요 없습니다.',
      );
    }

    if (failureLogLooksLikeDartMissingImportFile(logText)) {
      return TerminalBuildRecoveryAdvice(
        diagnosis: dx,
        suggestInAppRebuild: true,
        headlineKo: '앱 소스 · import 파일 없음',
        detailKo:
            'Delete Fix 설치 도구 문제가 아니라 **Isle(대상 앱)** 의 '
            '`lib/…dart` 파일이 없어요. 실패 후 import 수정·임시 스텁을 시도하고, '
            'Cursor에서 실제 코드를 채워 넣으세요.',
      );
    }

    return TerminalBuildRecoveryAdvice(
      diagnosis: dx,
      suggestInAppRebuild: suggestInApp && !swiftCompile,
      headlineKo: dx?.headlineKo ??
          (swiftCompile
              ? 'Swift/Xcode 소스 오류'
              : signing
                  ? '코드 서명·팀'
                  : 'Terminal 빌드 실패'),
      detailKo: dx?.detailKo ??
          (swiftCompile
              ? '앱 소스의 Swift API 오류는 Delete Fix가 자동으로 고칠 수 없어요. '
                  'Xcode에서 해당 줄을 수정해야 합니다.'
              : signing
                  ? 'Xcode → Runner → Signing & Capabilities 에서 Team을 선택하세요.'
                  : '작업 로그·Terminal 로그를 확인하세요.'),
    );
  }

  static String _composeBashBody({
    required String buildRoot,
    required String canonicalRoot,
    required bool usedMirror,
    required String flutter,
    required bool useBashWrapper,
    required String flutterBuildScriptPath,
    required String coreDeviceUuid,
    required String bundleIdentifier,
    String? flutterDeviceId,
    bool includePodInstall = false,
    String? deviceNameHint,
    bool preserveAppData = true,
    String fastPathEmbed = '',
    required IosBuildDurationBudgetSnapshot durationBudget,
    int installTimeoutSeconds = 420,
    String flutterBuildMode = 'release',
    bool skipArtifactPurge = false,
  }) {
    final String qRoot = _shellQuote(buildRoot);
    final String qFlutter = _shellQuote(flutter);
    final String qDev = _shellQuote(coreDeviceUuid);
    final String qRunner =
        _shellQuote('$buildRoot/build/ios/iphoneos/Runner.app');

    final StringBuffer b = StringBuffer();
    b.writeln('echo "▌ Delete Fix 자동 Terminal 파이프라인 (PATH·Pods·미러·bash 래퍼)"');

    // ── Source tracking: log origin info so failures can be traced ──
    b.writeln('echo "▌ ─── 빌드 진단 정보 (source tracking) ───"');
    b.writeln('echo "▌ 시작 시각: \$(date +\'%Y-%m-%d %H:%M:%S %Z\')"');
    b.writeln('echo "▌ 호스트: \$(hostname) · \$(uname -m)"');
    b.writeln('echo "▌ macOS: \$(sw_vers -productVersion) (\$(sw_vers -buildVersion))"');
    b.writeln('echo "▌ Xcode: \$(xcodebuild -version 2>/dev/null | head -1 || echo unknown)"');
    b.writeln('echo "▌ Flutter: \$($qFlutter --version --machine 2>/dev/null | grep -o \'"frameworkVersion":"[^"]*"\' || $qFlutter --version 2>/dev/null | head -1 || echo unknown)"');
    b.writeln('echo "▌ 프로젝트: $canonicalRoot"');
    b.writeln('echo "▌ 빌드 루트: $buildRoot"');
    b.writeln('echo "▌ 번들 ID: $bundleIdentifier"');
    b.writeln('echo "▌ 디바이스 UUID: $coreDeviceUuid"');
    b.writeln('echo "▌ 스크립트 생성 주체: Delete Fix ExternalTerminalRunner → IosTerminalBuildOrchestrator"');
    b.writeln('echo "▌ ─────────────────────────────────────"');
    b.writeln('');

    if (usedMirror) {
      b.writeln('echo "▌ 원본: $canonicalRoot"');
      b.writeln('echo "▌ 빌드 루트(미러): $buildRoot"');
    } else if (FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(
        canonicalRoot,
      )) {
      b.writeln(
        'echo "▌ ⚠ 경로에 공백·쉼표 — 미러 없이 실행 중이면 define flag 가 납니다. '
        'Delete Fix 최신 + 「Terminal에서 빌드」로 스크립트를 다시 받으세요."',
      );
    }
    b.writeln('export DELETEFIX_CANONICAL_ROOT=${_shellQuote(canonicalRoot)}');
    if (usedMirror) {
      b.writeln('export DELETEFIX_MIRROR_ROOT=${_shellQuote(buildRoot)}');
    }
    b.writeln('cd $qRoot');
    b.writeln(IosTerminalRecipeGuard.bashPathGuardAfterCd());
    b.writeln('');
    if (fastPathEmbed.isNotEmpty) {
      b.writeln(fastPathEmbed.trim());
      b.writeln('');
    }
    b.writeln('if [ "\${DF_FP_SKIP_PBX_ALIGN:-0}" = "1" ]; then');
    b.writeln(
      '  _df_fp_log_skip "pbxproj 번들 정렬 생략 (이전 성공과 동일)" "5"',
    );
    b.writeln('  echo ">> target bundle id : $bundleIdentifier"');
    b.writeln('else');
    b.writeln(IosManualTerminalRecipe.alignAndVerifyBlock(
      targetBundle: bundleIdentifier,
    ));
    b.writeln('fi');
    b.writeln(IosAppexDuplicateBundleFix.bashDedupeBlock());
    b.writeln(IosInstallFrameworkCodesignFix.bashBlock());
    b.writeln(TerminalPhaseProgress.bashHelperBlock());
    b.writeln('if [ "\${DELETEFIX_OUTER_WATCHDOG:-0}" != "1" ]; then');
    b.writeln(
      TerminalBuildWatchdog.bashHelperBlock(
        idleNoCpuSeconds: durationBudget.watchdogIdleNoCpuSeconds,
        idleHardSeconds: durationBudget.watchdogIdleHardSeconds,
      ),
    );
    b.writeln('fi');
    b.writeln('_df_progress_emit 2 "빌드 준비" "번들·서명 점검"');

    // ── Self-healing: fix missing PRODUCT_NAME in app extension targets ──
    b.writeln('');
    b.writeln('# ── Self-healing: PRODUCT_NAME 누락 자동 수정 ──');
    b.writeln('_DF_PBXPROJ="ios/Runner.xcodeproj/project.pbxproj"');
    b.writeln('if [ -f "\$_DF_PBXPROJ" ]; then');
    b.writeln('  _DF_EXT_TARGETS=\$(grep -c "productType = \\"com.apple.product-type.app-extension\\"" "\$_DF_PBXPROJ" 2>/dev/null || true)');
    b.writeln('  _DF_EXT_TARGETS=\${_DF_EXT_TARGETS:-0}');
    b.writeln('  if [ "\$_DF_EXT_TARGETS" -gt 0 ]; then');
    b.writeln('    _DF_NEED_FIX=0');
    b.writeln('    # Check each extension build config for PRODUCT_NAME');
    b.writeln('    for _DF_EXT_NAME in \$(grep -B2 "productType = \\"com.apple.product-type.app-extension\\"" "\$_DF_PBXPROJ" | grep "productName" | sed "s/.*productName = //;s/;//"); do');
    b.writeln('      _DF_CFG_COUNT=\$(grep -A30 "CODE_SIGN_ENTITLEMENTS = \$_DF_EXT_NAME/" "\$_DF_PBXPROJ" | grep -c "PRODUCT_NAME" 2>/dev/null || true)');
    b.writeln('      _DF_CFG_COUNT=\${_DF_CFG_COUNT:-0}');
    b.writeln('      if [ "\$_DF_CFG_COUNT" -eq 0 ]; then');
    b.writeln('        _DF_NEED_FIX=1');
    b.writeln('        break');
    b.writeln('      fi');
    b.writeln('    done');
    b.writeln('    if [ "\$_DF_NEED_FIX" -eq 1 ]; then');
    b.writeln('      echo "▌ ⚠ Self-healing: 앱 확장(app extension) 타깃에 PRODUCT_NAME 누락 감지"');
    b.writeln('      echo "▌   → PRODUCT_NAME = \\"\\\$(TARGET_NAME)\\" 자동 삽입 중…"');
    b.writeln('      cp "\$_DF_PBXPROJ" "\$_DF_PBXPROJ.selfheal_bak"');
    b.writeln('      # Insert PRODUCT_NAME after PRODUCT_BUNDLE_IDENTIFIER in extension configs');
    b.writeln(r'''      /usr/bin/python3 -c "
import re, sys
with open(sys.argv[1]) as f: s = f.read()
# Find extension build configs: blocks with APPLICATION_EXTENSION_API_ONLY that lack PRODUCT_NAME
pat = re.compile(r'(APPLICATION_EXTENSION_API_ONLY = YES;.*?)(SKIP_INSTALL = YES;)', re.DOTALL)
def fix(m):
    if 'PRODUCT_NAME' in m.group(0): return m.group(0)
    return m.group(1) + 'PRODUCT_NAME = \"\$(TARGET_NAME)\";\n\t\t\t\t' + m.group(2)
s2 = pat.sub(fix, s)
if s2 != s:
    with open(sys.argv[1], 'w') as f: f.write(s2)
    print('  patched')
else:
    print('  already has PRODUCT_NAME')
" "$_DF_PBXPROJ"''');
    b.writeln('      echo "▌   ✓ Self-healing 완료 — PRODUCT_NAME 삽입됨"');
    b.writeln('    fi');
    b.writeln('  fi');
    b.writeln('fi');
    b.writeln('');

    if (!usedMirror) {
      b.writeln('_df_progress_emit 5 "의존성" "pub get"');
      b.writeln(ProjectBuildFastPath.wrapPubGetLine('$qFlutter pub get'));
    }
    if (includePodInstall) {
      b.writeln('_df_progress_emit 10 "CocoaPods" "pod install"');
      b.writeln(ProjectBuildFastPath.wrapPodInstallBlock('''if [ -f ios/Podfile ]; then
  echo "▌ pod install (Terminal)"
  (cd ios && pod install) || true
fi'''));
    }
    b.writeln('');
    if (skipArtifactPurge) {
      b.writeln(
        'echo "▌ Delete Fix fast-path · iOS 빌드 산출물 purge 생략 (직전 성공 캐시 유지)"',
      );
    }
    b.writeln(IosDerivedDataCorruptionAutofix.bashPreFlutterBuildWaitSnippet);
    b.writeln('_df_progress_emit 18 "Flutter 빌드" "Xcode 컴파일"');
    final String flutterBuildFlag =
        flutterBuildMode == 'profile' ? '--profile' : '--release';
    final String flutterBuildRun = useBashWrapper && flutterBuildScriptPath.isNotEmpty
        ? '/bin/bash ${_shellQuote(flutterBuildScriptPath)}'
        : '$qFlutter build ios $flutterBuildFlag';
    if (useBashWrapper && flutterBuildScriptPath.isNotEmpty) {
      b.writeln('echo "▌ flutter build ios $flutterBuildFlag (bash PATH 래퍼)"');
    } else {
      b.writeln('echo "▌ flutter build ios $flutterBuildFlag"');
    }
    b.writeln('if [ "\${PO_SKIP_FLUTTER_BUILD:-0}" = "1" ] && [ -n "\${PO_FLUTTER_INSTALL_APP:-}" ]; then');
    b.writeln('  echo ""');
    b.writeln('  echo "▌ pipeline skip · flutter build 생략 — 최근 Runner.app install-only"');
    b.writeln('  echo "▌   \$PO_FLUTTER_INSTALL_APP"');
    b.writeln('else');
    b.writeln(
      TerminalBuildWatchdog.invokeBashC(
        label: 'flutter build ios $flutterBuildFlag',
        livenessNeedleShellQuoted: qRoot,
        logShellExpr: '"\$DELETEFIX_LOG"',
        commandShellQuoted: _shellQuote(flutterBuildRun),
      ),
    );
    b.writeln('fi');
    b.writeln('');
    b.writeln(
      IosManualTerminalRecipe.orchestratorPostBuildInstallLaunch(
        flutterQuoted: qFlutter,
        qRunnerApp: qRunner,
        qDev: qDev,
        qRoot: qRoot,
        targetBundle: bundleIdentifier,
        flutterDeviceId: flutterDeviceId,
        deviceNameHint: deviceNameHint,
        preserveAppData: preserveAppData,
        installTimeoutSeconds: installTimeoutSeconds,
      ),
    );
    return b.toString();
  }

  static Future<int> _processRunAdapter(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    final ProcessResult r = await Process.run(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    return r.exitCode;
  }

  static Future<String> _resolveFlutterBin() async {
    final ProcessResult w =
        await Process.run('which', <String>['flutter'], runInShell: false);
    if (w.exitCode == 0) {
      final String p = w.stdout.toString().trim();
      if (p.isNotEmpty) return p;
    }
    for (final String p in <String>[
      '/opt/homebrew/bin/flutter',
      '/usr/local/bin/flutter',
    ]) {
      if (await File(p).exists()) return p;
    }
    return 'flutter';
  }

  static String _shellQuote(String s) =>
      "'${s.replaceAll("'", "'\\''")}'";
}

class IosTerminalBuildBundle {
  const IosTerminalBuildBundle({
    required this.bashBody,
    required this.buildRoot,
    required this.canonicalRoot,
    required this.usedMirror,
    this.flutterBuildScriptPath,
    this.durationBudget,
  });

  final String bashBody;
  final String buildRoot;
  final String canonicalRoot;
  final bool usedMirror;
  final String? flutterBuildScriptPath;
  final IosBuildDurationBudgetSnapshot? durationBudget;

  Map<String, dynamic> toMetaJson() => <String, dynamic>{
        'buildRoot': buildRoot,
        'canonicalRoot': canonicalRoot,
        'usedMirror': usedMirror,
        'flutterBuildScriptPath': flutterBuildScriptPath,
        if (durationBudget != null) ...durationBudget!.toMetaJson(),
      };
}

class TerminalBuildRecoveryAdvice {
  const TerminalBuildRecoveryAdvice({
    required this.diagnosis,
    required this.suggestInAppRebuild,
    required this.headlineKo,
    required this.detailKo,
  });

  final TerminalBuildLogDiagnosis? diagnosis;
  final bool suggestInAppRebuild;
  final String headlineKo;
  final String detailKo;
}
