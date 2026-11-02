import 'failure_pattern_memory.dart';
import 'failure_patterns.dart';
import 'jobs.dart';

/// Inserts copy-paste terminal recipes into the job log when the failure text
/// matches a known pattern (stored solutions the user asked for).
class FailurePlaybook {
  FailurePlaybook._();

  static const String _patternXcodeIosPlatform = 'xcode_ios_platform_missing';
  static const String _patternIosPodMinDeploy = 'ios_pod_min_deployment';
  static const String _patternCocoaPodsMissingHost = 'cocoapods_missing_host';
  static const String _patternSwiftCannotFind = 'swift_cannot_find_in_scope';
  static const String _patternXcodeConcurrent = 'xcode_concurrent_builds';
  static const String _patternXcodeRunnerCycle = 'xcode_runner_dependency_cycle';

  static const String _patternDuplicateInfoPlist = 'xcode_duplicate_info_plist';
  static const String _patternIosInstallCodeSignature =
      'ios_install_code_signature';
  static const String _patternCoreDeviceInstallDeviceNotFound =
      'ios_coredevice_install_device_not_found';
  static const String _patternIosDefineFlagPath = 'ios_define_flag_path_spaces';
  static const String _patternXcodeBuildDbLocked = 'xcode_build_db_locked';
  static const String _patternMacDiskFull = 'mac_disk_full_enospc';
  static const String _patternScrollRestoreCast =
      'scroll_restore_bool_double_cast';
  static const String _patternIosSwiftSdkMismatch =
      'ios_swift_sdk_api_mismatch';
  static const String _patternDartNullableMismatch =
      'dart_nullable_type_mismatch';

  /// Call before Korean prose / buttons so the scroll-to-bottom shows recipes.
  static void appendMatchingRecipes(Job job) {
    final String text = job.log.join('\n');
    if (failureLogLooksLikeMissingDevelopmentCertificatePrivateKey(text)) {
      job.appendLine('');
      job.appendLine('▌ ═══ Apple Development 개인 키 복구 ═══');
      job.appendLine(
        '▌ 빌드 서명 단계에서 멈춰 iPhone 설치는 시작되지 않았습니다. 인증서가 계정에 있어도 이 Mac에 개인 키가 없으면 서명할 수 없습니다.',
      );
      job.appendLine(
        '▌ Xcode → Settings → Accounts → 팀 → Manage Certificates → + → Apple Development 에서 새 인증서를 만들거나, 원래 인증서를 만든 Mac에서 인증서와 개인 키를 함께 가져오세요.',
      );
      job.appendLine(
        '▌ Xcode가 기존 인증서를 폐기하라고 하면 바로 진행하지 말고, 기존 인증서를 쓰는 다른 Mac·앱이 있는지 먼저 확인하세요. 폐기하면 그 인증서로 서명하던 빌드가 중단될 수 있습니다.',
      );
      job.appendLine(
        '▌ 복구 후 개인 키를 .p12로 백업하고 `security find-identity -v -p codesigning` 에서 유효한 Apple Development 신원이 보이는지 확인한 뒤 Delete Fix에서 다시 시도하세요.',
      );
      job.appendLine('▌ ═══════════════════════════════════════════════');
    }
    if (failureLogLooksLikeMacAppBundlePathMismatch(text)) {
      _appendMacAppBundlePathMismatchRecipes(job);
    }
    if (failureLogLooksLikeMacDestinationButIosSdk(text)) {
      _appendMacIosPlatformMismatchRecipes(job);
    }
    if (failureLogLooksLikeXcodeDevelopmentTeamMissing(text) ||
        failureLogLooksLikeTerminalNativeYourAppPlaceholder(text) ||
        failureLogLooksLikeCoreDeviceMissingBuiltApp(text)) {
      _appendXcodeSigningAutofixRecipes(job);
    }
    if (failureLogLooksLikeAndroidApkGradleNotProduced(text) ||
        failureLogLooksLikeAndroidAabGradleNotProduced(text) ||
        failureLogLooksLikeAndroidGradlePluginConflict(text)) {
      _appendAndroidApkGradleRecipes(job);
      if (failureLogLooksLikeAndroidAabGradleNotProduced(text) ||
          text.toLowerCase().contains('appbundle')) {
        _appendAndroidAabGradleRecipes(job);
      }
    }
    if (failureLogLooksLikeAndroidBuildBusyConflict(text) ||
        failureLogLooksLikeFlutterInstallNoMatchingAndroidDevice(text) ||
        failureLogLooksLikeAndroidAlarmPostNotificationsDenied(text) ||
        failureLogLooksLikeAndroidAlarmReliabilityAudit(text) ||
        (text.contains('[SOP 0]') && text.contains('flutter devices'))) {
      _appendAndroidDeviceInstallSopRecipes(job);
    }
    if (failureLogLooksLikeAndroidAlarmPostNotificationsDenied(text) ||
        failureLogLooksLikeAndroidAlarmReliabilityAudit(text)) {
      _appendAndroidAlarmReliabilityRecipes(job);
    }
    if (failureLogLooksLikeZshAndroidRecipePasteFailure(text)) {
      _appendZshAndroidRecipePasteRecipes(job);
    }
    if (failureLogLooksLikeScrollRestoreBoolDoubleCast(text)) {
      _appendScrollRestoreCastRecipes(job);
    }
    if (text.contains('ios_rebuild') && text.contains('active_job.log')) {
      _appendIosRebuildKillRecipes(job);
    }
    if (failureLogLooksLikeBinWaitAfterBuildSucceeded(text)) {
      _appendBinWaitFalseFailureRecipes(job);
    }
    if (failureLogLooksLikeMissingProgressEmitHelper(text)) {
      _appendMissingProgressEmitRecipes(job);
    }
    if (failureLogLooksLikeBrokenQuotedBundlePreamblePatch(text)) {
      _appendBrokenQuotedBundlePreambleRecipes(job);
    }
    if (failureLogLooksLikeInstallParseSigpipe141(text)) {
      _appendInstallParseSigpipeRecipes(job);
    }
    if (failureLogLooksLikeTerminalBuildWatchdogHang(text)) {
      _appendTerminalBuildWatchdogRecipes(job);
    }
    if (failureLogLooksLikeTerminalScriptMissingWatchdog(text)) {
      _appendTerminalQuietSwiftCompileRecipes(job, staleScript: true);
    } else if (failureLogLooksLikeTerminalQuietSwiftCompile(text)) {
      _appendTerminalQuietSwiftCompileRecipes(job, staleScript: false);
    }
    if (failureLogLooksLikeNativePerRunColdDerivedData(text)) {
      _appendNativeIosBuildSpeedRecipes(job);
    }
    if (failureLogLooksLikeXcodebuildDeviceBusyConnecting(text) ||
        failureLogLooksLikeNativeXcodegenProject(text)) {
      _appendNativeIosDeviceBlueprintRecipes(job);
    }
    if (text.contains('RAM 부족') &&
        (text.contains('강제 종료 방지') || text.contains('빌드가 차단'))) {
      _appendBuildPressureBlockRecipes(job);
    }
    final String? inferredRoot = inferProjectRootFromJobLogLines(job.log);
    if (failureLogLooksLikeCommaPathIosProject(inferredRoot)) {
      _appendCommaPathCrashRecipes(job, inferredRoot!);
    }
    if (failureLogLooksLikeIosDeviceInstallCodeSignature(text)) {
      _appendIosInstallCodeSignatureRecipes(job, text);
    }
    if (failureLogLooksLikeIosAppexDuplicateBundleId(text)) {
      _appendAppexDuplicateBundleIdRecipes(job);
    }
    if (failureLogLooksLikeIosAppDataWipeRisk(text)) {
      _appendIosAppDataSurvivalRecipes(job);
    }
    if (failureLogLooksLikeCoreDeviceInstallDeviceNotFound(text)) {
      _appendCoreDeviceInstallDeviceNotFoundRecipes(job);
    }
    if (failureLogLooksLikeStuckDeviceInstallAfterBuild(text)) {
      _appendIosInstallStuckRecipes(job);
    }
    if (failureLogLooksLikeDevicectlDdiInstallStall(text)) {
      _appendDevicectlDdiInstallStallRecipes(job);
    }
    if (failureLogLooksLikeEmbeddedBinaryBundlePrefix(text)) {
      _appendEmbeddedBinaryFamilyPatchRecipes(job);
    }
    if (failureLogLooksLikeImproperlyFormattedDefineFlag(text)) {
      _appendImproperDefineFlagPathRecipes(job, text);
    }
    if (failureLogLooksLikeXcodeBuildDatabaseLocked(text)) {
      _appendXcodeBuildDbLockedRecipes(job, text);
    }
    if (failureLogLooksLikePhoneLockedAtLaunch(text)) {
      _appendPhoneLockedLaunchRecipes(job);
    }
    if (failureLogLikelyShowsDiskPressureFailure(text)) {
      _appendMacDiskFullRecipes(job, text);
    }
    if (failureLogLooksLikeDuplicateInfoPlistOutputs(text)) {
      final bool repeated = FailurePatternMemory.recordAndWasRepeated(
        _patternDuplicateInfoPlist,
      );
      if (repeated) {
        job.appendLine(
          '▌ ※ 과거에도 같은 유형(Info.plist 중복 출력)이 기록되었습니다.',
        );
      }

      if (failureLogLooksLikeAppexProductNameCollision(text)) {
        job.appendLine('');
        job.appendLine('▌ ═══ Self-healing: .appex PRODUCT_NAME 누락 자동 감지 ═══');
        job.appendLine(
          '▌ 앱 확장(app extension) 타깃에 `PRODUCT_NAME` 설정이 없어서 '
          '두 확장 모두 `.appex`(이름 없음)를 출력 → Xcode 충돌.',
        );
        job.appendLine(
          '▌ 다시 「Terminal에서 빌드」를 누르면 새 스크립트가 자동으로 '
          '`PRODUCT_NAME = "\$(TARGET_NAME)"`을 삽입한 뒤 빌드합니다.',
        );
        job.appendLine('▌ ═══════════════════════════════════════════════');
        job.appendLine('');
      } else {
        job.appendLine('');
        job.appendLine('▌ ═══ Xcode: 같은 산출물을 두 번 생성하는 오류 ═══');
        job.appendLine(
          '▌ 보통 `Multiple commands produce` 는 Info.plist 또는 .appex 산출물이 '
          '중복될 때 발생합니다 (타깃 번들 ID가 잘못 맞춰져도 재현됨).',
        );
        job.appendLine('▌ ');
        job.appendLine('▌ # Xcode에서 확인 (수동)');
        job.appendLine('▌ 1) 타깃 선택 → Build Phases → Copy Bundle Resources');
        job.appendLine('▌ 2) 목록에 Info.plist 가 있으면 **제거** (삭제 아님, 빌드 단계에서만)');
        job.appendLine('▌ 3) Build Settings → 검색 "INFOPLIST" → Generate Info.plist 와 충돌 없는지');
        job.appendLine('▌ 4) Product → Clean Build Folder 후 다시 빌드');
        job.appendLine('▌ ═══════════════════════════════════════════════');
        job.appendLine('');
      }
    }
    if (failureLogLooksLikeCocoaPodsMissingOnHost(text)) {
      _appendCocoaPodsMissingRecipes(job, text);
    }
    if (failureLogLooksLikeIosPodMinDeploymentFailure(text)) {
      _appendPodMinDeploymentRecipes(job, text);
    }
    if (failureLogLooksLikeSwiftCannotFindInScope(text)) {
      _appendSwiftMissingSymbolRecipes(job, text);
    }
    if (failureLogLooksLikeIosSwiftSdkApiMismatch(text)) {
      _appendIosSwiftSdkMismatchRecipes(job, text);
    }
    if (failureLogLooksLikeDartNullableTypeMismatch(text)) {
      _appendDartNullableAutofixRecipes(job);
    }
    if (failureLogLooksLikeXcodeConcurrentBuilds(text)) {
      _appendXcodeConcurrentBuildRecipes(job, text);
    }
    if (failureLogLooksLikeXcodeRunnerDependencyCycle(text)) {
      _appendXcodeRunnerCycleRecipes(job);
    }
    if (failureLogLooksLikeStaleProvisioningProfileFile(text)) {
      _appendStaleProvisioningProfileRecipes(job);
    }
    if (failureLogLooksLikeIosEntitlementProvisioningMismatch(text)) {
      _appendIosEntitlementProvisioningRecipes(job);
    }
    if (failureLogLooksLikeReceiveSharingIntentExtensionPlugin(text)) {
      _appendReceiveSharingIntentExtensionRecipes(job);
    }
    if (failureLogLooksLikeWidgetBundleIdMisalignedAsMain(text)) {
      _appendWidgetBundleMisalignRecipes(job);
    }
    if (failureLogLooksLikeBuiltBundleQuoteArtifactMismatch(text)) {
      _appendBuiltBundleQuoteArtifactRecipes(job);
    }
    if (failureLogLooksLikeIosExtensionBundleIdInstallConflict(text)) {
      _appendExtensionBundleInstallConflictRecipes(job);
    }
    if (failureLogLooksLikeIosNativeAssetsObjectiveCMissing(text)) {
      _appendIosNativeAssetsObjectiveCRecipes(job);
    }
    if (failureLogLooksLikeFlutterVersionMismatch(text)) {
      job.appendLine('');
      job.appendLine('▌ ═══ Flutter: pubspec ↔ app_version 불일치 ═══');
      job.appendLine(
        '▌ Delete Fix는 재설치 **전에** `lib/.../app_version.dart` 기준으로 '
        'pubspec.yaml 을 자동 맞추고 `--build-name` / `--build-number` 를 붙입니다.',
      );
      job.appendLine(
        '▌ 수동 확인: `app_version.dart` 의 mac/ios 버전·빌드 번호를 올린 뒤 '
        '다시 「재설치」만 누르면 됩니다 (별도 확인 창 없음).',
      );
      job.appendLine('▌ ═══════════════════════════════════════════════');
      job.appendLine('');
    }
    if (failureLogLooksLikeFlutterIosProjectRootIsAppBundle(text)) {
      job.appendLine('');
      job.appendLine('▌ ═══ Flutter iOS: cwd가 .app 번들 (소스 루트 아님) ═══');
      job.appendLine(
        '▌ # Delete Fix가 할 일: 소스 스캔에서 `Something.app/` 는 Flutter '
        '프로젝트로 등록하지 않습니다. 재설치 시 형제 폴더의 같은 `name:` 을 '
        '가진 실제 루트로 자동 보정합니다.',
      );
      job.appendLine('▌ # 직접 고칠 때 (터미널):');
      job.appendLine('▌ cd "<pubspec.yaml 이 있는 실제 폴더>"');
      job.appendLine('▌ flutter pub get');
      job.appendLine('▌ flutter build ios --release');
      job.appendLine('▌ ═══════════════════════════════════════════════');
      job.appendLine('');
    }
    if (failureLogLooksLikeIosCoredeviceTunnelOrInventoryFailure(text) ||
        failureLogLooksLikeFlutterInstallNoMatchingIosDevice(text)) {
      _appendIosCoredeviceTunnelRecipes(job);
    }
    if (failureLogLooksLikeFalseDeviceLinkDisconnect(text)) {
      _appendFalseDeviceLinkRecipes(job);
    }
    if (failureLogLooksLikeMissingIosDevicePlatform(text)) {
      final bool repeated =
          FailurePatternMemory.recordAndWasRepeated(_patternXcodeIosPlatform);
      if (repeated) {
        job.appendLine(
          '▌ ※ 같은 유형의 오류가 과거에도 기록되었습니다. 아래 절차가 동일하게 적용됩니다.',
        );
      }
      job.appendLine('');
      job.appendLine('▌ ═══ 터미널에 그대로 붙여 넣기 (순서대로) ═══');
      job.appendLine('▌ # 1) 연결된 기기 OS에 맞는 iOS 디바이스 플랫폼 받기');
      job.appendLine('▌ xcodebuild -downloadPlatform iOS');
      job.appendLine('▌ ');
      job.appendLine('▌ # 2) Xcode에서 설치 여부 확인');
      job.appendLine('▌ open -a Xcode');
      job.appendLine(
        '▌ # 메뉴: Xcode → Settings → Platforms (구 버전은 Components)',
      );
      job.appendLine('▌ ');
      job.appendLine(
        '▌ # 3) 위가 끝나면 Delete Fix로 돌아와 같은 앱 「재설치」를 다시 누르세요.',
      );
      job.appendLine(
        '▌ Delete Fix는 기본으로 Xcode와 설정(⌘,)을 자동으로 열어 줍니다. '
        '끄려면: 더보기(⋮) → 복구 화면 자동 열기.',
      );
      job.appendLine('▌ ═══════════════════════════════════════════════');
      job.appendLine('');
    }
  }

  static void _appendMacDiskFullRecipes(Job job, String text) {
    final bool repeated = FailurePatternMemory.recordAndWasRepeated(
      _patternMacDiskFull,
    );
    if (repeated) {
      job.appendLine('▌ ※ 과거에도 Mac 디스크 부족(ENOSPC)이 기록되었습니다.');
    }
    job.appendLine('');
    job.appendLine('▌ ═══ Mac 디스크 부족 (No space left on device) ═══');
    job.appendLine(
      '▌ 원인: **Macintosh HD** 여유가 없어 Xcode DerivedData·ModuleCache·'
      'Flutter 임시 파일을 쓸 수 없습니다. UIKit/Metal 모듈 오류는 2차 증상일 수 있습니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 자동 (같은 재설치 작업)');
    job.appendLine(
      '▌ DerivedData·ModuleCache·flutter_tools 임시·(선택) build/ios 를 지운 뒤 '
      '한 번 더 `flutter build ios` 를 시도합니다.',
    );
    job.appendLine(
      '▌ 더보기 → 「용량 큰 항목 검사」: 오래된 DerivedData·build/ 목록, '
      '10일 이상 자동 정리(선택). Mac 앱은 수동만.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 터미널 (명령만 — 설명 문장은 붙여 넣지 마세요)');
    job.appendLine('▌ rm -rf ~/Library/Developer/Xcode/DerivedData/*');
    job.appendLine(
      '▌ rm -rf ~/Library/Developer/Xcode/DerivedData/ModuleCache.noindex/*',
    );
    job.appendLine('▌ open "x-apple.systempreferences:com.apple.settings.Storage"');
    job.appendLine('▌ # 공간 확보 후 Delete Fix에서 「재설치」');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendCommaPathCrashRecipes(Job job, String projectRoot) {
    job.appendLine('');
    job.appendLine('▌ ═══ 쉼표(,) 프로젝트 경로 — Delete Fix 자동 면역 ═══');
    job.appendLine('▌ 경로: `$projectRoot`');
    job.appendLine(
      '▌ Delete Fix는 **원본 소스를 수정하지 않고** ~/Library/Caches/DeleteFix/… '
      '미러에서만 `flutter build ios` 합니다.',
    );
    job.appendLine(
      '▌ 크래시 후: 비정상 종료 시트 → **자동 완화 적용** → 다른 재설치 취소 → '
      '이 프로젝트만 재시도.',
    );
    job.appendLine('▌ # 장기 해결 (선택, 터미널 명령만)');
    job.appendLine(
      '# mkdir -p ~/Projects && rsync -a --delete '
      '"$projectRoot/" ~/Projects/isle/',
    );
    job.appendLine('# 이후 Delete Fix에서 ~/Projects/isle 로 소스 연결');
    job.appendLine(
      '▌ **동시 빌드 금지**: 작업 서랍에 다른 「재설치」·「네이티브 iOS 빌드」가 '
      '돌고 있으면 isle만 남기고 취소 후 재시도.',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendBuildPressureBlockRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ RAM 부족 — 빌드 차단 (강제 종료 방지) ═══');
    job.appendLine(
      '▌ Delete Fix가 **빌드를 시작하지 않았어요**. 여유 RAM이 너무 낮으면 '
      '앱이 Terminal 로그를 읽는 동안에도 macOS가 Delete Fix를 끌 수 있습니다.',
    );
    job.appendLine(
      '▌ **가장 안전**: 발견된 프로젝트 카드 → 「터미널 명령 복사」→ '
      'Terminal.app에 붙여넣기 (Delete Fix는 닫아도 됨).',
    );
    job.appendLine('▌ # 활동 모니터 — 메모리 탭에서 무거운 앱 종료');
    job.appendLine('▌ open -a "Activity Monitor"');
    job.appendLine(
      '▌ RAM 여유 **1 GB 이상** 후 Delete Fix에서 「RAM 다시 확인」 또는 재시도.',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendNativeIosBuildSpeedRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ 네이티브 Xcode · 빌드 속도 (자동 self-heal) ═══');
    job.appendLine(
      '▌ Delete Fix → iPhone 탭 → 「Terminal에서 빌드」 (스크립트·active 캐시 자동)',
    );
    job.appendLine(
      '▌ 설정 → 빌드 라우팅 → 「네이티브 Xcode · 빠른 Debug 설치」 (선택)',
    );
    job.appendLine('▌ # active 캐시 확인 (프로젝트 루트에서)');
    job.appendLine('▌ ls -la build/DeleteFixNativeDerivedData/active 2>/dev/null || true');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendNativeIosDeviceBlueprintRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ 네이티브 실기기 블루프린트 (RiseSync / XcodeGen) ═══');
    job.appendLine(
      '▌ ① 기기: UDID(xctrace) ≠ CoreDevice UUID(devicectl) — 설치는 UUID',
    );
    job.appendLine('▌ # 아래는 Terminal 전용 (설명 줄은 # 로 시작)');
    job.appendLine('▌ xcrun xctrace list devices 2>/dev/null | grep -v Simulator');
    job.appendLine('▌ xcrun devicectl list devices');
    job.appendLine('▌ # project.yml 있으면 Delete Fix가 xcodegen 자동 실행');
    job.appendLine('▌ xcodegen generate');
    job.appendLine(
      '▌ # 빌드: generic/platform=iOS (기기 busy 방지) — Delete Fix 스크립트가 동일',
    );
    job.appendLine(
      '▌ xcrun devicectl device install app --device <CoreDevice-UUID> <path>.app',
    );
    job.appendLine(
      '▌ xcrun devicectl device process launch --device <UUID> <bundle.id>',
    );
    job.appendLine(
      '▌ 빠른 UI 테스트: project.yml → CODE_SIGN_ENTITLEMENTS: *-Test.entitlements',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendTerminalQuietSwiftCompileRecipes(
    Job job, {
    required bool staleScript,
  }) {
    job.appendLine('');
    job.appendLine('▌ ═══ CompileSwift · 조용한 구간 (멈춤 아님) ═══');
    if (staleScript) {
      job.appendLine(
        '▌ 이 로그에는 watchdog 하트비트가 없습니다 — **구 Terminal 스크립트**입니다.',
      );
      job.appendLine('▌ Delete Fix 재빌드 후 「Terminal에서 빌드」로 스크립트를 새로 만드세요.');
    } else {
      job.appendLine(
        '▌ watchdog 하트비트가 보이면 정상입니다. Activity Monitor에서 swift-frontend CPU 확인.',
      );
    }
    job.appendLine('▌ # 대형 SwiftUI 앱(Release·WMO)은 5~15분 로그가 없을 수 있음');
    job.appendLine('▌ open -a "Activity Monitor"');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendBinWaitFalseFailureRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ BUILD SUCCEEDED · /bin/wait (Delete Fix 스크립트) ═══');
    job.appendLine(
      '▌ Xcode 빌드는 성공했어요. `/bin/wait` 는 macOS에 없습니다 — 프로젝트 코드 문제 아님.',
    );
    job.appendLine(
      '▌ Delete Fix 앱 재빌드 후 iPhone 탭 → 「Terminal에서 빌드」(스크립트 재생성).',
    );
    job.appendLine(
      '▌ 최신 스크립트는 실행 시작 시 `/bin/wait` → `wait` 자동 패치합니다.',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendMissingProgressEmitRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ BUILD SUCCEEDED · _df_progress_emit (Delete Fix 스크립트) ═══');
    job.appendLine(
      '▌ Xcode 빌드는 성공했어요. 설치 직전 `_df_progress_emit: command not found` '
      '(exit 127) — RiseSync/서명 문제가 아니라 Delete Fix **진행률 헬퍼 누락**입니다.',
    );
    job.appendLine(
      '▌ 최신 Delete Fix: 스크립트 **시작 시** 누락 헬퍼 자동 삽입 + 캐시 스크립트 디스크 패치.',
    );
    job.appendLine('▌ # Delete Fix 자동 복구 (Terminal 명령만)');
    job.appendLine('▌ iPhone 탭 → 「Terminal에서 빌드」');
    job.appendLine(
      '▌ (또는 같은 term_build_*.sh 재실행 — preamble runtime self-heal 적용)',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendBrokenQuotedBundlePreambleRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ 캐시 스크립트 전처리(sed) 구문 오류 ═══');
    job.appendLine(
      '▌ preamble의 quoted bundle patch 한 줄이 깨져 bash가 시작 직후 종료된 상태입니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 자동 복구');
    job.appendLine('▌ iPhone 탭에서 「Terminal에서 빌드」를 눌러 스크립트 재생성');
    job.appendLine('▌ 최신 스크립트는 sed 대신 python 패치로 동일 케이스를 자동 수정');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendInstallParseSigpipeRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ 설치 성공 후 exit 141 (로그 파싱 SIGPIPE) ═══');
    job.appendLine(
      '▌ `installed bundle id (per devicectl)`가 보이면 설치 자체는 성공입니다.',
    );
    job.appendLine(
      '▌ 구 스크립트의 `grep | head` 파이프가 `pipefail`에서 141로 끝난 케이스예요.',
    );
    job.appendLine(
      '▌ iPhone 탭 → 「Terminal에서 빌드」로 스크립트를 다시 생성하세요.',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendTerminalBuildWatchdogRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ Terminal 빌드 watchdog (멈춤 자동 종료) ═══');
    job.appendLine(
      '▌ Delete Fix: 최신 스크립트는 CompileSwift 조용한 구간에 45초·1분마다 하트비트를 찍고, '
      '진짜 hang 만 kill 합니다.',
    );
    job.appendLine('▌ # 활동 상태 보기 — swift-frontend CPU 확인');
    job.appendLine('▌ open -a "Activity Monitor"');
    job.appendLine('▌ # 꼬인 빌드 프로세스 수동 정리 (watchdog 이후에도 남았을 때)');
    job.appendLine('▌ killall -9 xcodebuild swift-frontend 2>/dev/null || true');
    job.appendLine(
      '▌ # Delete Fix → iPhone 탭 → 「Terminal에서 빌드」 (스크립트 재생성)',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendIosRebuildKillRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ iPhone 재설치 중 Delete Fix 종료 (Mac 메모리) ═══');
    job.appendLine(
      '▌ Delete Fix: 다음 실행 시 **재설치 다시 시작** 버튼 · '
      'active_job.log 자동 복구',
    );
    job.appendLine(
      '▌ 앱 안: 더보기(⋮) → **메모리 절약 모드** — iPhone 진단 폴링을 늦추고 '
      '첫 기기 검색을 잠시 미룹니다. (터미널에서 `open` 한 것만으로는 '
      '`flutter`/`xcodebuild` RAM이 줄지 않습니다.)',
    );
    job.appendLine(
      '▌ Delete Fix 앱 번들과 함께 있는 `scripts/run_delete_fix_low_memory.sh` 로 '
      '`DELETE_FIX_LOW_MEMORY=1` 과 함께 실행할 수 있습니다.',
    );
    job.appendLine(
      '▌ 재설치·네이티브 iOS 빌드 **시작 전** RAM을 읽고, 부족하면 메모리 절약 모드를 '
      '자동으로 켠 뒤 안내 창을 띄웁니다 (그래도 맥이 끌 수는 있음).',
    );
    job.appendLine('▌ # Mac 여유 공간 · Xcode 부하 줄이기');
    job.appendLine('▌ open "x-apple.systempreferences:com.apple.settings.Storage"');
    job.appendLine('▌ # 그 다음 Delete Fix → iPhone 탭 → 재설치');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendScrollRestoreCastRecipes(Job job) {
    final bool repeated = FailurePatternMemory.recordAndWasRepeated(
      _patternScrollRestoreCast,
    );
    if (repeated) {
      job.appendLine('▌ ※ 과거에도 UI 스크롤 복원 오류가 기록되었습니다.');
    }
    job.appendLine('');
    job.appendLine('▌ ═══ Delete Fix UI 스크롤 상태 오류 ═══');
    job.appendLine(
      '▌ 원인: 「실패 기록」목록에서 ExpansionTile 에 PageStorageKey 를 쓰면 '
      'bool 이 저장되고, 같은 ListView 스크롤이 double 을 읽다 크래시합니다.',
    );
    job.appendLine(
      '▌ 조치: Delete Fix 최신 빌드로 업데이트 후 앱을 한 번 완전히 종료·재실행. '
      '같은 오류가 나면 열려 있는 바닥 시트를 모두 닫고 iPhone 재설치를 다시 시도.',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendPhoneLockedLaunchRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ iPhone 잠금 · devicectl launch 거부 ═══');
    job.appendLine(
      '▌ 빌드·설치가 끝난 뒤 자동 실행만 실패한 경우가 많습니다. '
      '재빌드 없이 아래만 하면 됩니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 폰에서');
    job.appendLine('▌ # 화면 켜기 · Face ID/암호로 잠금 해제');
    job.appendLine('▌ # 홈 화면에서 방금 설치한 앱 탭');
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 앱에서');
    job.appendLine('▌ # iPhone 탭 → 같은 프로젝트 → 「실행」');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendXcodeBuildDbLockedRecipes(Job job, String text) {
    final bool repeated = FailurePatternMemory.recordAndWasRepeated(
      _patternXcodeBuildDbLocked,
    );
    if (repeated) {
      job.appendLine('▌ ※ 과거에도 Xcode build.db 잠금이 기록되었습니다.');
    }
    job.appendLine('');
    job.appendLine('▌ ═══ Xcode DerivedData / build.db ═══');
    job.appendLine(
      '▌ 원인: 터미널·Xcode·Delete Fix **동시 빌드**, 강제 종료, 또는 '
      'DerivedData `build.db` **disk I/O** / `Mkdtemp` 중간 산출물 손상.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 자동');
    job.appendLine(
      '▌ Terminal 스크립트: 실패 시 `deriveddata` autofix 가 Runner DerivedData·'
      'ModuleCache·`build/ios/XCBuildData` 를 지운 뒤 **한 번 더** 빌드합니다.',
    );
    job.appendLine(
      '▌ `tool/install_iphone.sh` 가 있으면 **프로젝트 설치 스크립트**(profile)로 '
      'release 실패를 우회할 수 있어요.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 수동');
    job.appendLine('▌ # 다른 터미널/Xcode 빌드 중지');
    job.appendLine('▌ # Delete Fix 작업 창에서 겹치는 「재설치」 취소');
    job.appendLine('▌ # 끝난 뒤 다시 「재설치」');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendImproperDefineFlagPathRecipes(Job job, String text) {
    final bool repeated = FailurePatternMemory.recordAndWasRepeated(
      _patternIosDefineFlagPath,
    );
    if (repeated) {
      job.appendLine(
        '▌ ※ 과거에도 같은 유형(경로 공백·define flag)이 기록되었습니다.',
      );
    }
    final String? frag = extractImproperDefineFlagFragment(text);
    job.appendLine('');
    job.appendLine('▌ ═══ Flutter iOS: 경로 공백·쉼표 (define flag) ═══');
    job.appendLine(
      '▌ 원인: 프로젝트 폴더 경로에 **공백**이나 **쉼표**가 있으면 Xcode 패키징 단계에서 '
      '`Improperly formatted define flag` 로 실패합니다. '
      '(예: `AI chat, Educate/…`)',
    );
    if (frag != null && frag.isNotEmpty) {
      job.appendLine('▌ 로그 조각: `$frag` ← 경로가 중간에서 잘린 흔적입니다.');
    }
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix가 자동으로 하는 일');
    job.appendLine(
      '▌ 재설치 시: **rsync 미러**(공백·쉼표 없는 복사본) + `pod install` + '
      'ios/ 경로 치환 + `Generated.xcconfig` 고정 + `flutter build ios --no-pub`.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 장기 해결 (선택)');
    job.appendLine(
      '▌ 프로젝트를 공백·쉼표 없는 경로로 옮기면 링크 없이도 빌드가 단순해집니다.',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendIosInstallCodeSignatureRecipes(Job job, String text) {
    final bool repeated = FailurePatternMemory.recordAndWasRepeated(
      _patternIosInstallCodeSignature,
    );
    if (repeated) {
      job.appendLine(
        '▌ ※ 과거에도 같은 유형(폰 설치·코드 서명 무결성)이 기록되었습니다.',
      );
    }
    job.appendLine('');
    job.appendLine('▌ ═══ 폰 설치: 코드 서명 / 무결성 (0xe8008014 등) ═══');
    job.appendLine(
      '▌ Xcode 로그의 **Create Symlinks to Header Folders** 경고(BoringSSL, '
      'gRPC, abseil 등)는 보통 이 설치 실패와 **무관**합니다. 무시해도 됩니다.',
    );
    job.appendLine(
      '▌ 원인 요약: `flutter build ios` 는 성공했지만, 폰의 installd 가 '
      '`.app` 안의 프레임워크(예: `objective_c.framework`) 서명을 신뢰하지 '
      '못했습니다. 흔한 경우: 오래된 `build/ios` 산출물, Pods 캐시 꼬임, '
      'Xcode 서명 설정과 CLI 빌드 불일치.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix가 자동으로 하는 일');
    job.appendLine(
      '▌ 같은 작업에서 한 번 감지되면 `flutter clean` + `build/ios` 삭제 후 '
      '빌드·설치를 자동 재시도합니다. 그래도 실패하면 아래 수동 절차를 보세요.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 터미널 (프로젝트 루트로 이동한 뒤)');
    job.appendLine('▌ flutter clean');
    job.appendLine('▌ rm -rf build/ios ios/Pods ios/Podfile.lock ios/.symlinks');
    job.appendLine('▌ flutter pub get');
    job.appendLine('▌ cd ios && pod install --repo-update && cd ..');
    job.appendLine('▌ flutter build ios --release');
    job.appendLine('▌ ');
    job.appendLine(
      '▌ # Xcode: Runner → Signing & Capabilities → Team / 자동 서명 확인 후 '
      'Product → Clean Build Folder (⇧⌘K)',
    );
    job.appendLine(
      '▌ Delete Fix 작업 창의 「iOS 설치 서명 복구 (clean·pods)」버튼으로 '
      '일부를 앱 안에서 실행할 수 있어요.',
    );
    if (text.contains('objective_c.framework')) {
      job.appendLine(
        '▌ 로그에 `objective_c.framework` 가 보이면: 위 정리 후에도 반복되면 '
          'Flutter SDK·Xcode를 최신 안정판으로 올리고, Apple 포럼에서 같은 '
          '조합(Flutter 버전 + Xcode)을 검색해 보세요.',
      );
    }
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendCoreDeviceInstallDeviceNotFoundRecipes(Job job) {
    final bool repeated = FailurePatternMemory.recordAndWasRepeated(
      _patternCoreDeviceInstallDeviceNotFound,
    );
    if (repeated) {
      job.appendLine(
        '▌ ※ 과거에도 같은 유형(CoreDevice device identifier 불일치)이 기록되었습니다.',
      );
    }
    job.appendLine('');
    job.appendLine('▌ ═══ CoreDevice device id 불일치 (1011/1000) ═══');
    job.appendLine(
      '▌ 빌드는 성공했지만 `devicectl install --device <id>` 단계에서 '
      '저장된 ID가 현재 연결 상태와 달라 설치가 멈춘 상황입니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 터미널 — 명령만 붙여 넣기');
    job.appendLine('▌ xcrun devicectl list devices');
    job.appendLine('▌ flutter devices --machine');
    job.appendLine('▌ ');
    job.appendLine(
      '▌ # 앱에서 복구 (권장): iPhone 탭 → 「Terminal에서 빌드」를 다시 눌러 '
      '새 스크립트 생성 → 같은 앱 다시 실행',
    );
    job.appendLine(
      '▌ # 또는 iPhone 탭 → 「재설치」 (Delete Fix가 최신 기기 id를 다시 고릅니다)',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendEmbeddedBinaryFamilyPatchRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ 별도 앱 · 확장 번들 ID (Embedded binary) ═══');
    job.appendLine(
      '▌ Runner만 접미사를 붙이고 Share/VPN 확장은 그대로면 Xcode가 '
      '「Embedded binary bundle identifier is not prefixed」 로 거절합니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 자동 파일럿 (최신 빌드)');
    job.appendLine('▌ 같은 재설치 작업 안에서 **패밀리 패치** 후 자동 재빌드');
    job.appendLine('▌ 성공하면 다음부터 `build_solution_memory.json` 에 기억');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendFalseDeviceLinkRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ 가짜 「연결 끊김」 (USB OK · CoreDevice 만 끊김) ═══');
    job.appendLine(
      '▌ Mac Finder 에 iPhone 이 보이는데 Delete Fix 상단만 빨간 '
      '「연결 끊김」이면 **물리 분리가 아닐** 수 있습니다.',
    );
    job.appendLine(
      '▌ Delete Fix: 노란 **「연결 자동 검열 중」** → devicectl 터널 웜업 '
      '(앱이 스스로 시도). 40초 간격·끊김당 최대 4회.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 터미널 — 한 줄씩만 (필요할 때)');
    job.appendLine('▌ xcrun devicectl list devices');
    job.appendLine('▌ ');
    job.appendLine(
      '▌ 앱: iPhone 탭 상단 **새로 고침** · 케이블 USB 허브 없이 직결 · '
      '폰 잠금 해제',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendIosCoredeviceTunnelRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ iPhone · CoreDevice 터널 / Flutter 기기 ID ═══');
    job.appendLine(
      '▌ Finder 와 Xcode 에 폰이 보여도 **`devicectl`** 과 **`flutter devices`** '
      '가 다른 UUID 를 쓰거나 한쪽만 응답하지 않을 수 있습니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 터미널 — 한 줄씩만 붙여 넣기');
    job.appendLine('▌ flutter devices --machine');
    job.appendLine('▌ xcrun devicectl list devices');
    job.appendLine('▌ ');
    job.appendLine(
      '▌ Delete Fix: 상단 도구줄 **USB 아이콘**(Mac↔iPhone 연결 환경) 또는 '
      '더보기(⋮) 같은 이름 메뉴에서 요약을 보고 **전체 복사** 할 수 있습니다.',
    );
    job.appendLine(
      '▌ Delete Fix: iPhone 탭 상단 새로 고침 · 재설치 로그의 「시도 순서」에서 '
      '`flutter install` 이 앞서면 정상입니다.',
    );
    job.appendLine(
      '▌ 폰: 잠금 해제 · 직접 USB 포트 · 다른 재설치/설치 작업 취소',
    );
    job.appendLine(
      '▌ Xcode **Devices** 창에 노란 **「Preparing …」** 이 보이면 CoreDevice 가 '
      '바쁜 상태입니다. 끝날 때까지 기다리거나 Xcode 를 닫은 뒤 Delete Fix 를 '
      '새로 고침 하세요 (동시에 여러 `devicectl` 이 뜨는 것과 같은 원인).',
    );
    job.appendLine('▌ ');
    job.appendLine(
      '▌ **예방·복구 순서 (한 번에 하나씩)** — '
      '`.cursor_trace/BLUEPRINT_IPHONE_COREDEVICE_STABILITY.md` 와 동일 뼈대',
    );
    job.appendLine(
      '▌ ① USB **직결**·잠금 해제·「이 컴퓨터 신뢰」 — 무선만 쓰면 Delete Fix 가 '
      '느려질 수 있어요.',
    );
    job.appendLine(
      '▌ ② Xcode → **Devices** 에서 기기가 **Disconnected** 이고 '
      '**Browsing on the local area network for …** 이면, 케이블로 붙였는지 확인하고 '
      '가능하면 **Connect via network** 를 끄거나 USB 가 잡힐 때까지 기다리세요.',
    );
    job.appendLine(
      '▌ ③ 노란 **Preparing …** 배너가 있으면 끝날 때까지 대기 — 또는 Xcode 종료 후 '
      'Delete Fix 만 새로 고침.',
    );
    job.appendLine(
      '▌ ④ **재설치·다른 Xcode 빌드** 를 동시에 돌리지 않기.',
    );
    job.appendLine(
      '▌ ⑤ 활동 모니터로 **여유 RAM** 확보(수십 MB대면 `devicectl` 타임아웃 빈번).',
    );
    job.appendLine(
      '▌ ⑥ 그래도 동일하면 **Mac 재시작** — stuck `devicectl` 이 풀리는 경우가 많습니다.',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendDevicectlDdiInstallStallRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ devicectl DDI/터널 설치 멈춤 (빌드 성공) ═══');
    job.appendLine(
      '▌ `Enabling developer disk image services` 에서 멈추거나 '
      '「설치 시간 초과」가 나오면 CoreDevice DDI 터널이 cold 상태입니다.',
    );
    job.appendLine(
      '▌ 최신 Delete Fix 스크립트는 USB가 없으면 **Wi-Fi 가능한 ios-deploy** 경로로 우회 설치를 시도합니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 앱');
    job.appendLine('▌ iPhone 탭 → 프로젝트 → 「Terminal에서 빌드」 (스크립트 재생성)');
    job.appendLine('▌ iPhone: USB 직결 · 잠금 해제 · 「이 Mac 신뢰」');
    job.appendLine('▌ ');
    job.appendLine('▌ # ios-deploy 수동 확인 (설치만, 명령만 붙여넣기)');
    job.appendLine('▌ brew install ios-deploy');
    job.appendLine('▌ xcrun devicectl list devices');
    job.appendLine(
      '▌ # UDID = hardware UDID · ios-deploy --id <UDID> --bundle <App.app>',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendIosInstallStuckRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ 폰 설치 멈춤 (Xcode 빌드는 끝남) ═══');
    job.appendLine(
      '▌ Mac 컴파일은 끝났는데 `devicectl install` 이 5분 넘게 걸리면 '
      'USB·잠금·동시 재설치를 먼저 확인하세요.',
    );
    job.appendLine(
      '▌ 로그에 `✓ 폰에 설치 성공` 다음 줄이 `devicectl … process launch` 이면 '
      '그때는 **설치가 아니라 실행** 단계입니다. 출력 없이 수십 초 걸리면 '
      '폰 잠금·홈 화면을 확인하세요.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 앱');
    job.appendLine('▌ 작업 창에서 다른 「재설치」 취소 → 한 프로젝트만 다시 실행');
    job.appendLine('▌ iPhone: 잠금 해제 · 케이블 · 「이 Mac 신뢰」');
    job.appendLine('▌ ');
    job.appendLine('▌ # 터미널 (멈춘 devicectl 만 확인할 때)');
    job.appendLine('▌ ps aux | grep devicectl');
    job.appendLine('▌ # 필요 시 PID 종료 후 Delete Fix에서 재설치');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendCocoaPodsMissingRecipes(Job job, String text) {
    final bool repeated = FailurePatternMemory.recordAndWasRepeated(
      _patternCocoaPodsMissingHost,
    );
    if (repeated) {
      job.appendLine(
        '▌ ※ 과거에도 같은 유형(CocoaPods / PATH)이 기록되었습니다.',
      );
    }
    job.appendLine('');
    job.appendLine('▌ ═══ 터미널에 붙여 넣기 (한 줄씩, 설명 문장은 넣지 마세요) ═══');
    job.appendLine('▌ # 1) Homebrew로 CocoaPods 설치(또는 최신화)');
    job.appendLine('▌ brew install cocoapods');
    job.appendLine('▌ ');
    job.appendLine('▌ # 2) pod 이 보이는지 확인');
    job.appendLine('▌ which pod');
    job.appendLine('▌ ');
    job.appendLine(
      '▌ # 3) Delete Fix 앱: 「관리자 symlink 설치」또는 비밀번호 창 허용 '
      '(자동 detect→repair)',
    );
    job.appendLine('▌ ');
    job.appendLine(
      '▌ # 4) 수동 symlink (버튼이 안 될 때만, 한 줄)',
    );
    job.appendLine(
      '▌ sudo ln -sf /opt/homebrew/bin/pod /usr/local/bin/pod',
    );
    job.appendLine('▌ ');
    job.appendLine(
      '▌ # 5) Delete Fix: 「CocoaPods 자동 복구」또는 iPhone 「재설치」',
    );
    job.appendLine(
      '▌ # 6) Delete Fix 자체가 오래됐으면: 더보기 → Delete Fix 자체 최신 빌드',
    );
    job.appendLine(
      '▌ 참고: https://guides.cocoapods.org/using/getting-started.html#installation',
    );
    if (text.contains('not in valid state')) {
      job.appendLine(
        '▌ (로그에 "not in valid state"가 있으면) Ruby gem 설치가 꼬였을 수 있어요. '
        '`brew reinstall cocoapods` 또는 공식 가이드의 gem 절차를 보세요.',
      );
    }
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendPodMinDeploymentRecipes(Job job, String text) {
    final bool repeated =
        FailurePatternMemory.recordAndWasRepeated(_patternIosPodMinDeploy);
    if (repeated) {
      job.appendLine(
        '▌ ※ 과거에도 같은 유형(CocoaPods 최소 iOS 버전)이 기록되었습니다.',
      );
    }
    final String? ver = extractRequiredIosDeploymentVersion(text);
    final String v = ver ?? '15.0';
    job.appendLine('');
    job.appendLine('▌ ═══ 터미널 / 편집 (최소 iOS 배포 버전 올리기) ═══');
    job.appendLine(
      '▌ 원인 요약: 플러그인(Firebase 등)이 iOS $v 이상을 요구하는데, '
      'Podfile/Xcode 타깃이 더 낮게 잡혀 있어 pod install이 실패했습니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 1) ios/Podfile 맨 위(또는 주석 아래)에 고정 버전 추가/수정:');
    job.appendLine("▌ platform :ios, '$v'");
    job.appendLine('▌ ');
    job.appendLine(
      '▌ # 2) Xcode → Runner 타깃 → General → Minimum Deployments → iOS $v 이상',
    );
    job.appendLine(
      '▌    (또는 Build Settings → iOS Deployment Target = $v)',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 3) 프로젝트 루트에서 (아래 경로는 본인 폴더로 바꾸세요):');
    job.appendLine('▌ cd "<프로젝트_루트>"');
    job.appendLine('▌ flutter clean && flutter pub get');
    job.appendLine('▌ cd ios && pod install --repo-update && cd ..');
    job.appendLine('▌ flutter build ios --release');
    job.appendLine('▌ ');
    job.appendLine(
      '▌ 참고: https://flutter.dev/to/ios-deploy',
    );
    job.appendLine(
      '▌ 「Podfile iOS + pod install (앱에서 실행)」버튼으로 터미널 없이 '
      'Podfile 수정 + flutter pub get + pod install 을 할 수 있어요.',
    );
    job.appendLine(
      '▌ Delete Fix는 기본으로 Xcode/Runner를 자동으로 열어 줍니다. '
      '끄려면: 더보기(⋮) → 복구 화면 자동 열기.',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendIosSwiftSdkMismatchRecipes(Job job, String text) {
    final bool repeated = FailurePatternMemory.recordAndWasRepeated(
      _patternIosSwiftSdkMismatch,
    );
    if (repeated) {
      job.appendLine(
        '▌ ※ 과거에도 같은 유형(iOS Swift SDK API 불일치)이 기록되었습니다.',
      );
    }
    final String? root = inferProjectRootFromJobLogLines(job.log);
    final List<String> swiftFiles = extractIosSwiftErrorFileNames(text);
    job.appendLine('');
    job.appendLine('▌ ═══ iOS Swift SDK API (Xcode 컴파일) ═══');
    job.appendLine(
      '▌ **원인**: Flutter·`pod install` 은 통과했지만 **Xcode Swift 컴파일**이 '
      '새 iOS SDK 규칙과 맞지 않아 실패했습니다. '
      '이 경우 `flutter install` 이 실행되지 않아 **폰 앱 버전이 그대로**일 수 있어요.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ | 오류 | 흔한 파일 | 조치 |');
    job.appendLine('▌ |------|-----------|------|');
    if (failureLogLooksLikeCmTimeMultiplyMissingLabel(text)) {
      job.appendLine(
        '▌ | `multiplier:` 라벨 | AppDelegate.swift | '
        '`CMTimeMultiplyByFloat64(_, multiplier:)` |',
      );
    }
    if (failureLogLooksLikeAvAudioMaximumDelayTime(text)) {
      job.appendLine(
        '▌ | `maximumDelayTime` | VoiceRecorderEngine.swift | '
        'iOS `AVAudioUnitDelay` 에 없음 → 제거 |',
      );
    }
    if (failureLogLooksLikeAvAudioSetInputVolume(text)) {
      job.appendLine(
        '▌ | `setInputVolume` | VoiceRecorderEngine.swift | '
        'dry/wet `AVAudioMixerNode` + `outputVolume` |',
      );
    }
    if (failureLogLooksLikeManagedSettingsWebDomainsSpecific(text)) {
      job.appendLine(
        '▌ | `webDomains` `.specific` | ScreenTimeBridge.swift | '
        '`webDomains = selection.webDomainTokens` |',
      );
    }
    if (swiftFiles.isNotEmpty) {
      job.appendLine('▌ ');
      job.appendLine('▌ 로그에 나온 Swift: ${swiftFiles.join(', ')}');
    }
    job.appendLine('▌ ');
    job.appendLine(
      '▌ Delete Fix는 위 패턴이면 **Runner Swift 소스를 자동 패치**한 뒤 '
      '빌드를 한 번 더 시도합니다 (「다시 시도」도 가능).',
    );
    job.appendLine('▌ ');
    if (root != null && root.isNotEmpty) {
      job.appendLine('▌ # 프로젝트 루트 (본인 경로):');
      job.appendLine('▌ cd "$root"');
    } else {
      job.appendLine('▌ # 프로젝트 루트로 이동:');
      job.appendLine('▌ cd "<프로젝트_루트>"');
    }
    job.appendLine('▌ flutter build ios --release');
    job.appendLine('▌ # 서명 오류면 Xcode에서 Team 선택 후 Run');
    job.appendLine('▌ open ios/Runner.xcworkspace');
    job.appendLine('▌ ');
    job.appendLine(
      '▌ 설치까지: iPhone USB·잠금 해제 → Delete Fix **재설치** 또는 '
      '프로젝트 `scripts/install_ios_device.sh` (있을 때).',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendSwiftMissingSymbolRecipes(Job job, String text) {
    final bool repeated = FailurePatternMemory.recordAndWasRepeated(
      _patternSwiftCannotFind,
    );
    if (repeated) {
      job.appendLine(
        '▌ ※ 과거에도 같은 유형(Swift 심볼을 찾을 수 없음)이 기록되었습니다.',
      );
    }
    final String? sym = extractSwiftMissingSymbolName(text);
    final String s = sym ?? 'YourType';
    job.appendLine('');
    job.appendLine('▌ ═══ Xcode에서 확인 (Swift — Cannot find in scope) ═══');
    job.appendLine('▌ # 1) 워크스페이스 열기');
    job.appendLine('▌ open -a Xcode ios/Runner.xcworkspace   # 프로젝트 ios 폴더 기준');
    job.appendLine('▌ ');
    job.appendLine(
      '▌ # 2) Xcode: 왼쪽에서 `$s` 검색 → 정의가 있는 .swift 선택 → '
      '우측 File Inspector → Target Membership → Runner 체크',
    );
    job.appendLine('▌ ');
    job.appendLine(
      '▌ # 3) AppDelegate.swift 에 필요한 import 가 있는지, 오타·이름 변경은 없는지 확인',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 4) Product → Clean Build Folder (⇧⌘K) 후 다시 빌드');
    job.appendLine('▌ ');
    if (sym == 'ScreenTimeManager') {
      job.appendLine(
        '▌ Screen Time API: Family Controls / DeviceActivity 를 쓰는 경우 '
        '엔타이틀먼트·용량·별도 Swift 구현이 필요합니다.',
      );
      job.appendLine(
        '▌ https://developer.apple.com/documentation/familycontrols',
      );
      job.appendLine('▌ ');
    }
    if ((sym ?? '').endsWith('Factory')) {
      job.appendLine(
        '▌ Factory 타입 누락은 정의 파일의 Runner Target Membership 해제가 흔한 원인입니다.',
      );
      job.appendLine('▌ Xcode File Inspector에서 해당 .swift의 Runner 체크를 먼저 확인하세요.');
      job.appendLine('▌ ');
    }
    job.appendLine(
      '▌ Delete Fix는 이 오류가 나면 기본으로 Xcode Runner를 자동으로 엽니다. '
      '끄려면: 더보기(⋮) → 복구 화면 자동 열기.',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendZshAndroidRecipePasteRecipes(Job job) {
    final String? root = inferProjectRootFromJobLogLines(job.log);
    final String folder =
        root != null ? root.split('/').last : '<프로젝트폴더명>';
    job.appendLine('');
    job.appendLine('▌ ═══ Android APK / zsh 붙여넣기 ═══');
    job.appendLine(
      '▌ 긴 레시피(주석·mkdir·echo)를 통째로 붙이면 **zsh: no matches found** '
      '가 날 수 있어요. 경로 `Delete Fix Android (카톡용)` 의 괄호 때문입니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 권장 — 이 한 줄만 Terminal에 붙여넣기 (아래 경로는 예시):');
    job.appendLine(
      '▌ exec bash \'\$HOME/Library/Caches/dev.rogan.deletefix/term_apk_$folder.sh\'',
    );
    job.appendLine('▌ ');
    job.appendLine(
      '▌ 또는 Delete Fix **Android 탭 → 카톡용 APK 만들기** (Terminal 자동 실행).',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendAndroidApkGradleRecipes(Job job) {
    final String? root = inferProjectRootFromJobLogLines(job.log);
    job.appendLine('');
    job.appendLine('▌ ═══ Android APK / Gradle (카톡용) ═══');
    job.appendLine(
      '▌ Delete Fix는 pub get · flutter clean · Gradle clean 후 '
      '빌드를 **한 번** 더 시도했을 수 있어요.',
    );
    job.appendLine('▌ ');
    if (root != null && root.isNotEmpty) {
      job.appendLine('▌ # 프로젝트 (아래만 터미널에 붙여넣기)');
      job.appendLine('▌ cd ${_shellQuote(root)}');
    }
    job.appendLine('▌ flutter doctor');
    job.appendLine('▌ flutter pub get');
    job.appendLine('▌ flutter clean');
    job.appendLine('▌ cd android && ./gradlew clean && cd ..');
    job.appendLine('▌ flutter build apk -v');
    job.appendLine(
      '▌ AGP 버전 경고만 있으면: flutter build apk --release '
      '--android-skip-build-dependency-validation',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendAndroidDeviceInstallSopRecipes(Job job) {
    final String? root = inferProjectRootFromJobLogLines(job.log);
    job.appendLine('');
    job.appendLine('▌ ═══ Android 실기기 설치 SOP (USB) ═══');
    job.appendLine(
      '▌ **한 번에 Android 경로만** — iOS Delete Fix Terminal과 동시 실행 금지.',
    );
    job.appendLine('▌ ');
    if (root != null && root.isNotEmpty) {
      final String parent = root.contains('/')
          ? root.substring(0, root.lastIndexOf('/'))
          : root;
      job.appendLine('▌ # 0 기기 확인');
      job.appendLine('▌ flutter devices');
      job.appendLine('▌ # 1 idle 대기 (부모 scripts/ 있으면 자동)');
      job.appendLine('▌ $parent/scripts/is-build-busy.sh  # exit 1=idle');
      job.appendLine('▌ # 2 버전 동기화');
      job.appendLine('▌ $parent/scripts/sync-version.sh');
      job.appendLine('▌ # 3–4 빌드·설치');
      job.appendLine('▌ cd ${_shellQuote(root)}');
    }
    job.appendLine('▌ flutter build apk --release');
    job.appendLine('▌ flutter install -d <DEVICE_ID> --release');
    job.appendLine(
      '▌ Delete Fix 「Terminal에서 빌드」= 위 SOP + JVM/compileSdk self-heal.',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendAndroidAlarmReliabilityRecipes(Job job) {
    final String? root = inferProjectRootFromJobLogLines(job.log);
    job.appendLine('');
    job.appendLine('▌ ═══ Android 알람 신뢰도 (RiseSync build 59+ SOP) ═══');
    job.appendLine('▌ 자동 테스트 47/47: alarm_reliability_guards · chat_routing · alarm_scheduler · sleep');
    job.appendLine('▌ ');
    job.appendLine('▌ 실기기 체크 (설치 후 Terminal [SOP 5]):');
    job.appendLine('▌   USE_EXACT_ALARM / SCHEDULE_EXACT_ALARM — 허용');
    job.appendLine('▌   USE_FULL_SCREEN_INTENT — 허용');
    job.appendLine('▌   POST_NOTIFICATIONS — **폰에서 알림 허용 필수**');
    job.appendLine('▌ ');
    if (root != null && root.isNotEmpty) {
      job.appendLine('▌ # Mac 단위 테스트');
      job.appendLine('▌ cd ${_shellQuote(root)}');
      job.appendLine('▌ flutter test test/core/alarm_reliability_guards_test.dart test/core/chat_routing_test.dart test/services/alarm_scheduler_config_test.dart');
    }
    job.appendLine('▌ iOS-only gap: AlarmKit · CLVisit · EverydayAlarmReliabilityScenarios — TODO.md');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendAndroidAabGradleRecipes(Job job) {
    final String? root = inferProjectRootFromJobLogLines(job.log);
    job.appendLine('');
    job.appendLine('▌ ═══ Play Store AAB / Gradle ═══');
    job.appendLine(
      '▌ Delete Fix Android 탭 → **2단계 · Play Store AAB 만들기** 로 '
      '같은 자동 복구·검증을 다시 시도할 수 있어요.',
    );
    job.appendLine('▌ ');
    if (root != null && root.isNotEmpty) {
      job.appendLine('▌ # 프로젝트 (아래만 터미널에 붙여넣기)');
      job.appendLine('▌ cd ${_shellQuote(root)}');
    }
    job.appendLine('▌ flutter doctor');
    job.appendLine('▌ flutter pub get');
    job.appendLine('▌ flutter build appbundle --release -v');
    job.appendLine(
      '▌ 산출물: build/app/outputs/bundle/release/app-release.aab',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static String _shellQuote(String path) =>
      "'${path.replaceAll("'", "'\\''")}'";

  static void _appendXcodeConcurrentBuildRecipes(Job job, String text) {
    final bool repeated = FailurePatternMemory.recordAndWasRepeated(
      _patternXcodeConcurrent,
    );
    if (repeated) {
      job.appendLine(
        '▌ ※ 과거에도 Xcode 동시 빌드 경고/실패가 기록되었습니다.',
      );
    }
    job.appendLine('');
    job.appendLine('▌ ═══ Xcode 동시 빌드 (한 번에 하나만) ═══');
    job.appendLine(
      '▌ Delete Fix 최신 버전은 iOS 릴리스 빌드를 내부 큐로 순차 실행합니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 다른 터미널이나 앱에서 돌아가는 flutter build ios / xcodebuild 중지');
    job.appendLine('▌ # Delete Fix 작업 창에서 불필요한 「재설치」는 취소');
    job.appendLine('▌ # 하나가 끝난 뒤 다시 「재설치」');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendStaleProvisioningProfileRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ Stale .mobileprovision (삭제된 프로파일 경로) ═══');
    job.appendLine(
      '▌ Xcode가 없어진 수동 provisioning profile 파일을 참조하고 있습니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 자동 복구');
    job.appendLine('▌ project.pbxproj 에서 PROVISIONING_PROFILE 경로 제거');
    job.appendLine('▌ CODE_SIGN_STYLE → Automatic');
    job.appendLine('▌ ');
    job.appendLine('▌ # 앱에서');
    job.appendLine('▌ 「Terminal에서 빌드」를 다시 눌러 새 스크립트 실행');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendIosEntitlementProvisioningRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ iOS entitlement · App Group · 서명 ═══');
    job.appendLine(
      '▌ Default Web Browser / App Groups / Xcode Accounts 문제로 '
      'provisioning profile 이 맞지 않습니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 자동 복구 (Terminal 1회 재시도)');
    job.appendLine('▌ dev 빌드: Runner.entitlements 에서 web-browser 제거 (백업)');
    job.appendLine('▌ pbxproj: 확장 타깃 포함 DEVELOPMENT_TEAM · Automatic signing');
    job.appendLine('▌ ');
    job.appendLine('▌ # Xcode (수동)');
    job.appendLine('▌ open ios/Runner.xcworkspace');
    job.appendLine('▌ Xcode → Settings → Accounts → Apple ID 추가');
    job.appendLine('▌ Runner + Extension → Signing & Capabilities → Team');
    job.appendLine('▌ ');
    job.appendLine('▌ # App Groups (developer.apple.com)');
    job.appendLine('▌ Identifiers → App ID → App Groups → group.com.isle.app 등록');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendReceiveSharingIntentExtensionRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ receive_sharing_intent · Share Extension ═══');
    job.appendLine(
      '▌ Share Extension(IsleShareExtension)이 있으면 플러그인의 '
      '`addApplicationDelegate` 가 Xcode에서 거부됩니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 자동 (Terminal Python rsishareext)');
    job.appendLine('▌ SwiftReceiveSharingIntentPlugin.swift 에');
    job.appendLine('▌ #if !APPLICATION_EXTENSION 가드 삽입 → 빌드 1회 재시도');
    job.appendLine('▌ ');
    job.appendLine('▌ # 앱에서');
    job.appendLine('▌ iPhone 탭 → 「Terminal에서 빌드」로 스크립트 재생성');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendIosNativeAssetsObjectiveCRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ iOS native assets (objective_c) · Deep Clean ═══');
    job.appendLine(
      '▌ Flutter/Xcode 캐시 꼬임 — `pub get` 만으로는 iOS native asset 이 생기지 않습니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 자동 복구 (스크립트/앱)');
    job.appendLine('▌ flutter clean');
    job.appendLine('▌ rm -rf build .dart_tool/flutter_build');
    job.appendLine('▌ rm -rf ios/Pods ios/Podfile.lock');
    job.appendLine('▌ flutter pub get && (cd ios && pod install)');
    job.appendLine('▌ flutter build ios --release');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendExtensionBundleInstallConflictRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ 확장 번들 ID 설치 충돌 (BundleIDConflict) ═══');
    job.appendLine(
      '▌ appex 번들이 이미 폰에 있어 메인 앱 설치가 거부된 상태입니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 자동 복구');
    job.appendLine('▌ devicectl uninstall → 재설치 (스크립트 내 self-heal)');
    job.appendLine('▌ 메인 앱 번들 ID로 빌드되었는지 로그의 target bundle id 확인');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendAppexDuplicateBundleIdRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ appex 번들 ID 중복 (DuplicateIdentifier · MIInstaller 57) ═══');
    job.appendLine(
      '▌ Share·Content Blocker 등 확장이 메인 앱과 **같은** 번들 ID를 쓰면 '
      '빌드는 성공해도 설치가 실패합니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 자동 복구 (Terminal 명령만)');
    job.appendLine('▌ iPhone 탭 → Terminal에서 빌드 (스크립트 재생성)');
    job.appendLine('▌ # 빌드 전 pbxproj 자동 패치 + 실패 시 autofix 재시도');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendIosAppDataSurvivalRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ iPhone 앱 데이터·설정 보존 (Data Survival) ═══');
    job.appendLine('▌ 데이터가 리셋된 것처럼 보일 때 — 아래만 확인하세요.');
    job.appendLine('▌ ');
    job.appendLine('▌ # 유지되는 경우');
    job.appendLine('▌ 같은 번들 ID · devicectl 덮어쓰기 설치 · Delete Fix 데이터 보존 ON');
    job.appendLine('▌ ');
    job.appendLine('▌ # 지워지는 경우');
    job.appendLine('▌ 홈 화면에서 앱 삭제 후 재설치');
    job.appendLine('▌ 번들 ID 변경 (dev / prod / dfbeta 접미사)');
    job.appendLine('▌ flutter install (Delete Fix 기본 비활성화)');
    job.appendLine('▌ Delete Fix 버전 조회 버그 → 불필요한 제거·재설치 (최신 빌드에서 수정)');
    job.appendLine('▌ 성공 후 **build_fast_path** — pub get·pod·터널 워밍업 자동 생략 (같은 lockfile)');
    job.appendLine('▌ ');
    job.appendLine('▌ # Isle iPhone');
    job.appendLine('▌ 설정 → 데이터 백업 → iCloud Drive 폴더 지정');
    job.appendLine('▌ 앱 로그: Checkpoint restore / fresh install → restore 반복 여부');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendWidgetBundleMisalignRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ 확장 번들 ID가 메인 앱으로 오정렬됨 ═══');
    job.appendLine(
      '▌ Runner가 appex/위젯 번들(예: IsleDeviceActivityMonitor)로 맞춰졌을 수 있어요.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 최신 빌드');
    job.appendLine('▌ 메인 앱 번들만 정렬 · `.widget` 은 확장으로 유지');
    job.appendLine('▌ 「Terminal에서 빌드」로 스크립트 재생성 후 다시 실행');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendBuiltBundleQuoteArtifactRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ 빌드 번들 ID 검증 오탐 (쉘 따옴표) ═══');
    job.appendLine(
      '▌ `.app` 은 올바른 CFBundleIdentifier 로 빌드됐지만, '
      'external Terminal 스크립트가 target 변수에 따옴표 문자를 남겨 '
      '설치·실행을 중단했습니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 최신 빌드');
    job.appendLine('▌ 「Terminal에서 빌드」로 스크립트 재생성 (자동 따옴표 제거 + pbxproj 정렬)');
    job.appendLine('▌ 캐시 스크립트만 다시 실행해도 시작 시 self-heal 패치가 적용됩니다');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendXcodeRunnerCycleRecipes(Job job) {
    final bool repeated = FailurePatternMemory.recordAndWasRepeated(
      _patternXcodeRunnerCycle,
    );
    if (repeated) {
      job.appendLine('▌ ※ 과거에도 같은 유형(Runner dependency cycle)이 기록되었습니다.');
    }
    job.appendLine('');
    job.appendLine('▌ ═══ Xcode Runner dependency cycle (Thin Binary/Pods) ═══');
    job.appendLine(
      '▌ 빌드 순서가 서로 물려서 `Cycle inside Runner` 로 멈춘 상황입니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # Delete Fix 자동 복구');
    job.appendLine(
      '▌ Runner build phases 자동 정렬: `Thin Binary`를 맨 아래로, '
      '`Embed Foundation Extensions`는 `[CP]` Pods 단계 뒤로 이동.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 앱에서');
    job.appendLine('▌ 같은 앱 「재설치」 또는 「Terminal에서 빌드」를 다시 실행');
    job.appendLine(
      '▌ (새 스크립트는 cycle 자동수리 + 자동 재시도 경로를 포함합니다)',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendMacIosPlatformMismatchRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ macOS destination · iOS SDK 불일치 ═══');
    job.appendLine(
      '▌ **원인**: iOS 전용 Xcode 프로젝트(Veli·VPN 등)에 '
      '`-destination platform=macOS` 를 쓰면 iPhoneOS SDK 로 빌드되고 '
      'Mac `open` 은 **incorrect executable format** 으로 실패합니다.',
    );
    job.appendLine(
      '▌ **앱 안**: Mac 탭 → **Mac 빌드 (Terminal)** 을 다시 눌러 '
      '스크립트를 갱신하세요 (최신 Delete Fix 는 `generic/platform=iOS` + 폰 설치).',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # iOS 전용 — Mac Applications 폴더에 설치되지 않습니다.');
    job.appendLine('▌ # USB iPhone 연결 → Delete Fix iPhone 탭 → 재설치');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendMacAppBundlePathMismatchRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ Mac .app 경로 · 이름 불일치 ═══');
    job.appendLine(
      '▌ **원인**: Xcode `PRODUCT_NAME`(예: CutSync) ≠ `pubspec.yaml` name, '
      '또는 xcodebuild 가 DerivedData 에만 `.app` 을 둔 경우.',
    );
    job.appendLine(
      '▌ **앱 안**: Mac 탭 → **Mac 빌드 (Terminal)** 을 다시 눌러 '
      '캐시 스크립트를 갱신하세요.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 수동 실행 (프로젝트 루트 — 명령만)');
    job.appendLine('▌ cd "/path/to/your/flutter/project"');
    job.appendLine('▌ flutter build macos --release --config-only');
    job.appendLine(
      '▌ xcodebuild -workspace macos/Runner.xcworkspace -scheme Runner '
      '-configuration Release -destination "platform=macOS" '
      '-derivedDataPath build/macos -allowProvisioningUpdates build',
    );
    job.appendLine(
      '▌ open -W "\$(find build/macos/Build/Products/Release -maxdepth 1 '
      '-name *.app -type d | head -1)"',
    );
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendXcodeSigningAutofixRecipes(Job job) {
    job.appendLine('');
    job.appendLine('▌ ═══ Xcode 서명 · 번들 ID (Delete Fix 자동 점검) ═══');
    job.appendLine(
      '▌ **앱 안**: 같은 프로젝트에서 「재설치」 또는 iPhone **Terminal 빌드**를 '
      '다시 누르면 `project.pbxproj` 에 Team · 번들 ID 를 자동 넣습니다.',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 수동 확인 (프로젝트 루트 — 명령만)');
    job.appendLine('▌ open -a Xcode');
    job.appendLine('▌ # Xcode → Settings → Accounts → Apple ID 추가');
    job.appendLine('▌ # 타깃 → Signing & Capabilities → Team · Automatically manage signing');
    job.appendLine('▌ # Product → Clean Build Folder 후 다시 빌드');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }

  static void _appendDartNullableAutofixRecipes(Job job) {
    final bool repeated = FailurePatternMemory.recordAndWasRepeated(
      _patternDartNullableMismatch,
    );
    if (repeated) {
      job.appendLine(
        '▌ ※ 과거에도 같은 유형(Dart nullable 타입 불일치)이 기록되었습니다.',
      );
    }
    job.appendLine('');
    job.appendLine('▌ ═══ Dart 컴파일 — nullable 자동 수리 ═══');
    job.appendLine(
      '▌ **원인**: `final String x = … ? … : null` 처럼 nullable 값을 '
      'non-nullable 변수에 넣었습니다.',
    );
    job.appendLine(
      '▌ **Delete Fix 자동 수리**: `lib/` 안 해당 줄의 `String` → `String?` '
      'widening (작업 로그 「자동 코딩 수리」 참고).',
    );
    job.appendLine('▌ ');
    job.appendLine('▌ # 수동 확인 (프로젝트 루트에서만 실행)');
    job.appendLine('▌ flutter analyze');
    job.appendLine('▌ # 자체 빌드: 앱 메뉴 「Delete Fix 자체 최신 빌드」');
    job.appendLine('▌ ═══════════════════════════════════════════════');
    job.appendLine('');
  }
}
