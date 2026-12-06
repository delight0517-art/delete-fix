import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'comma_path_auto_relocate.dart';
import 'build_auto_fix_registry.dart';
import 'dart_compile_autofix.dart';
import 'developer_problem_guide.dart';
import 'error_actions.dart';
import 'failure_playbook.dart';
import 'failure_patterns.dart';
import 'signing_failure_notification.dart';
import 'dart_missing_file_autofix.dart';
import 'ios_cocoapods_auto_repair.dart';
import 'ios_cocoapods_prepare.dart';
import 'ios_coredevice_tunnel_warmup.dart';
import 'ios_entitlement_provisioning_fix.dart';
import 'ios_profile_dev_fast_path.dart';
import 'job_auto_retry.dart';
import 'project_ios_install_script.dart';
import 'project_rebuild_script.dart';
import 'receive_sharing_intent_extension_fix.dart';
import 'jobs.dart';
import 'recovery_prefs.dart';
import 'iphone_storage_probe.dart';
import 'mac_disk_space_recovery.dart';
import 'mac_storage_hogs_sheet.dart';
import 'native_ios_device_blueprint.dart';
import 'page_storage_scroll_recovery.dart';

/// Heuristics for attaching recovery actions and human-readable guidance when
/// a job fails — especially Xcode / Flutter iOS device builds.
class FailureHints {
  FailureHints._();

  /// Xcode / Flutter may fail with "iOS xx.x is not installed" when the
  /// device OS is newer than the installed Xcode platform support.
  static bool looksLikeMissingIosXcodePlatform(String logText) =>
      failureLogLooksLikeMissingIosDevicePlatform(logText);

  /// First matching `iOS 26.5 is not installed` style version, if any.
  static String? extractMissingIosVersion(String logText) =>
      extractMissingIosPlatformVersion(logText);

  static void _appendKoreanGuidance(Job job, String logText) {
    final String? ver = extractMissingIosVersion(logText);
    final String verBit = ver != null ? ' (로그에 따르면 필요: iOS $ver 플랫폼)' : '';

    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 ───');
    job.appendLine(
      '▌ 원인: Xcode에 연결된 iPhone의 OS에 맞는 iOS 디바이스 플랫폼이 '
      '이 Mac에 설치되어 있지 않아, 물리 기기용 빌드 destination을 만들 수 없습니다.$verBit',
    );
    job.appendLine(
      '▌ 해결: 아래 버튼으로 Xcode / 설정을 열거나, 터미널에서 '
      '`xcodebuild -downloadPlatform iOS` 후 Xcode → Settings → Platforms 에서 '
      '해당 버전이 보이는지 확인하세요.',
    );
    job.appendLine('▌ 그다음: Delete Fix에서 같은 앱의 「재설치」를 다시 누르면 됩니다.');
    job.appendLine(
      '▌ 재발 방지: 폰 iOS를 올릴 때마다 Xcode에 같은 iOS 플랫폼이 있는지 '
      '한 번 확인해 두세요.',
    );
  }

  /// Prepends platform-recovery actions when the log matches.
  static void attachIfMissingIosPlatform(Job job) {
    if (!looksLikeMissingIosXcodePlatform(job.log.join('\n'))) return;
    final List<JobAction> head = <JobAction>[
      JobAction(
        label: 'Runner.xcworkspace 열기 (Xcode)',
        tag: 'hint_open_runner_ws_iosplat',
        run: () async {
          final String? root = inferProjectRootFromJobLogLines(job.log);
          if (root == null) return;
          await FixShortcuts.openRunnerInXcode(root);
        },
      ),
      JobAction(
        label: 'Xcode 설정 열기 (⌘,)',
        tag: 'hint_xcode_prefs_shortcut',
        run: FixShortcuts.openXcodeSettingsViaKeyboardShortcut,
      ),
      JobAction(
        label: '시스템 설정 열기',
        tag: 'hint_macos_system_settings',
        run: FixShortcuts.openSystemSettingsApp,
      ),
      JobAction(
        label: '개인정보 보호 및 보안',
        tag: 'hint_macos_privacy',
        run: FixShortcuts.openPrivacySettings,
      ),
      JobAction(
        label: '터미널 해결 명령 복사',
        tag: 'hint_copy_ios_terminal',
        run: () async {
          await Clipboard.setData(
            const ClipboardData(
              text:
                  'xcodebuild -downloadPlatform iOS\n'
                  'open -a Xcode\n'
                  '# Xcode에서 ⌘, → Platforms 에서 iOS 확인 후 Delete Fix에서 재설치',
            ),
          );
        },
      ),
      JobAction(
        label: 'iOS 플랫폼 CLI 받기',
        tag: 'hint_xcode_dl_ios',
        run: () async {
          await Process.run('xcodebuild', <String>[
            '-downloadPlatform',
            'iOS',
          ], runInShell: false);
        },
      ),
      JobAction(
        label: 'Xcode만 열기',
        tag: 'hint_xcode_open',
        run: () async {
          await Process.run('open', <String>['-a', 'Xcode']);
        },
      ),
    ];
    job.setFailureActions(<JobAction>[...head, ...job.failureActions]);
  }

  /// Best-effort automatic download (network + time). Outcome is appended to
  /// the same job log so the user sees it without opening Terminal.
  static Future<void> _tryAutoDownloadIosPlatform(Job job) async {
    try {
      job.appendLine(
        '▌ → 자동: `xcodebuild -downloadPlatform iOS` 실행 중… '
        '(네트워크·수 분 걸릴 수 있어요)',
      );
      final ProcessResult r = await Process.run('xcodebuild', <String>[
        '-downloadPlatform',
        'iOS',
      ], runInShell: false);
      final String err = r.stderr.toString().trim();
      final String out = r.stdout.toString().trim();
      if (r.exitCode == 0) {
        job.appendLine(
          '▌ ✓ 플랫폼 다운로드 명령이 완료됐어요. Xcode Platforms를 확인한 뒤 '
          'Delete Fix에서 재설치를 다시 눌러 보세요.',
        );
      } else {
        job.appendLine(
          '▌ ⚠ 자동 다운로드가 실패했어요 (exit ${r.exitCode}). '
          '위 「iOS 플랫폼 CLI 받기」/ Xcode를 직접 사용하세요.',
        );
        if (err.isNotEmpty) {
          for (final String line in err.split('\n').take(8)) {
            job.appendLine('   $line');
          }
        } else if (out.isNotEmpty) {
          for (final String line in out.split('\n').take(8)) {
            job.appendLine('   $line');
          }
        }
      }
    } catch (e) {
      job.appendLine('▌ ⚠ 자동 다운로드 중 예외: $e');
    }
  }

  static void _appendKoreanPodMinDeploymentGuidance(Job job, String logText) {
    final String? ver = extractRequiredIosDeploymentVersion(logText);
    final String v = ver ?? '15.0';
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (CocoaPods / 최소 iOS) ───');
    job.appendLine(
      '▌ 원인: `pod install` 단계에서 플러그인(예: cloud_firestore / Firebase)이 '
      '요구하는 최소 iOS 버전($v)보다, Podfile 또는 Xcode Runner 타깃의 '
      '배포 버전이 낮습니다. (로그의 "Automatically assigning platform iOS 13.0" '
      '도 힌트예요.)',
    );
    job.appendLine(
      '▌ 해결: `ios/Podfile`에 `platform :ios, \'$v\'` 를 명시하고, '
      'Xcode에서 Runner의 Minimum Deployments를 $v 이상으로 맞춘 뒤 '
      '`ios` 폴더에서 `pod install`을 다시 실행하세요.',
    );
    job.appendLine(
      '▌ 아래 「Podfile iOS + pod install (앱에서 실행)」을 누르면 터미널 없이 '
      '같은 작업을 Delete Fix가 대신 실행합니다.',
    );
  }

  static void _attachPodMinDeploymentActions(Job job, String logText) {
    final String? ver = extractRequiredIosDeploymentVersion(logText);
    final String v = ver ?? '15.0';
    final String clip =
        "ios/Podfile 맨 위에 다음 한 줄을 넣거나 수정하세요:\n"
        "platform :ios, '$v'\n\n"
        'Xcode → Runner → General → Minimum Deployments → iOS $v 이상\n\n'
        '터미널 (프로젝트 루트):\n'
        'flutter clean && flutter pub get\n'
        'cd ios && pod install --repo-update && cd ..\n'
        'flutter build ios --release\n';
    job.setFailureActions(<JobAction>[
      JobAction(
        label: 'Podfile iOS + pod install (앱에서 실행)',
        tag: 'hint_run_ios_pod_recovery',
        run: () async {
          IosPodMinRecovery.startFromFailedJob(job);
        },
      ),
      JobAction(
        label: 'Xcode에서 Runner 열기',
        tag: 'hint_open_runner_xcworkspace',
        run: () async {
          final String? root = inferProjectRootFromJobLogLines(job.log);
          if (root == null) return;
          await FixShortcuts.openRunnerInXcode(root);
        },
      ),
      JobAction(
        label: 'Xcode 설정 (⌘,)',
        tag: 'hint_xcode_prefs_pod',
        run: FixShortcuts.openXcodeSettingsViaKeyboardShortcut,
      ),
      JobAction(
        label: '시스템 설정 열기',
        tag: 'hint_macos_system_settings_pod',
        run: FixShortcuts.openSystemSettingsApp,
      ),
      JobAction(
        label: '최소 iOS 해결 명령 복사',
        tag: 'hint_copy_pod_ios_min',
        run: () async {
          await Clipboard.setData(ClipboardData(text: clip));
        },
      ),
      ...job.failureActions,
    ]);
  }

  static void _appendCocoaPodsMissingKoreanGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (CocoaPods) ───');
    job.appendLine(
      '▌ 원인: Delete Fix는 `pod install`을 직접 실행할 수 있지만, '
      'Flutter는 `which pod`와 **PATH 없이** `pod --version`만 검사합니다. '
      'Homebrew `/opt/homebrew/bin/pod`만 있으면 GUI 빌드에서 '
      '「CocoaPods not installed」가 날 수 있어요.',
    );
    job.appendLine(
      '▌ 자동: detect→repair(관리자 symlink·xcconfig·bash 래퍼) 후 '
      '`flutter build`를 재시도합니다. 비밀번호 창이 뜨면 **허용**하세요.',
    );
    job.appendLine(
      '▌ 「관리자 symlink 설치」·「터미널에서 symlink」 버튼으로도 같은 복구를 실행할 수 있어요.',
    );
    job.appendLine(
      '▌ 주의: 채팅·가이드의 설명 문장은 터미널에 붙여 넣지 마세요. '
      '`brew …` 같은 명령 줄만 실행하세요.',
    );
  }

  static void _appendBundleIdPatchNoMatchGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (별도 앱 · 번들 ID) ───');
    job.appendLine(
      '▌ 원인: `project.pbxproj` 안의 번들 ID와 패치하려는 ID가 달랐어요. '
      '백업(`.deletefixbak`) 복구 직후 접미사를 또 붙이면 '
      '`.dfbeta.dfbeta` 처럼 이중 접미사가 됩니다.',
    );
    job.appendLine(
      '▌ 자동: Delete Fix가 **덮어쓰기(접미사 없음)** 로 다시 시도하거나, '
      '이미 목표 ID면 패치를 건너뜁니다. 「재설치」를 한 번 더 누르세요.',
    );
    job.appendLine(
      '▌ 팁: 폰에 있는 앱 ID와 프로젝트 ID가 다르면 「덮어쓰기」를 고르거나, '
      '접미사를 짧게(`dfbeta`) 유지하세요.',
    );
  }

  static void _appendShellEnvBashMissingGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (bash / PATH) ───');
    job.appendLine(
      '▌ 원인: 로그인 셸(`zsh -l`)에 Cursor/IDE 환경 변수를 통째로 넘기면 '
      'PATH가 `/opt/homebrew/bin:\$PATH`처럼 **고정**되어 `bash`를 찾지 못할 수 '
      '있습니다 (`env: bash: No such file or directory`).',
    );
    job.appendLine(
      '▌ 자동: Delete Fix는 **`/bin/bash` 래퍼 스크립트**로 flutter를 실행합니다 '
      '(공백·쉼표 경로 포함). 같은 앱에서 「재설치」를 다시 누르세요.',
    );
  }

  static void attachCocoaPodsMissingActions(Job job) {
    const String clip =
        'sudo ln -sf /opt/homebrew/bin/pod /usr/local/bin/pod\nwhich pod\n';
    job.setFailureActions(<JobAction>[
      JobAction(
        label: 'CocoaPods 자동 복구 (detect→repair+빌드)',
        tag: 'hint_cocoapods_auto_retry',
        run: () async {
          IosCocoaPodsMissingRecovery.startFromFailedJob(job);
        },
      ),
      JobAction(
        label: '관리자 symlink 설치 (자동)',
        tag: 'hint_cocoapods_admin_symlink',
        run: () async {
          await _runCocoaPodsAdminSymlinkFromJob(job);
        },
      ),
      JobAction(
        label: '터미널에서 symlink 실행',
        tag: 'hint_cocoapods_terminal_symlink',
        run: () async {
          await _openTerminalCocoaPodsSymlinkFromJob(job);
        },
      ),
      JobAction(
        label: 'CocoaPods 설치 안내 (웹)',
        tag: 'hint_cocoapods_web',
        run: () async {
          await Process.run('open', <String>[
            'https://guides.cocoapods.org/using/getting-started.html#installation',
          ]);
        },
      ),
      JobAction(
        label: '설치·확인 명령 복사',
        tag: 'hint_copy_cocoapods_install',
        run: () async {
          await Clipboard.setData(const ClipboardData(text: clip));
        },
      ),
      JobAction(
        label: '터미널 열기',
        tag: 'hint_open_terminal_cocoapods',
        run: () async {
          await Process.run('open', <String>['-a', 'Terminal']);
        },
      ),
      ...job.failureActions,
    ]);
  }

  static void _appendIosSwiftSdkMismatchGuidance(Job job, String joined) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (iOS Swift SDK API) ───');
    job.appendLine(
      '▌ **Xcode Swift 컴파일** 단계에서 실패했습니다 (Flutter/Dart·Pods와 별개). '
      '빌드가 끝나지 않으면 `flutter install` 이 돌지 않아 **폰 앱 버전이 안 바뀝니다**.',
    );
    if (failureLogLooksLikeCmTimeMultiplyMissingLabel(joined)) {
      job.appendLine(
        '▌ `CMTimeMultiplyByFloat64` → 두 번째 인자에 **`multiplier:`** 라벨 필요 '
        '(보통 AppDelegate.swift).',
      );
    }
    if (failureLogLooksLikeAvAudioMaximumDelayTime(joined)) {
      job.appendLine(
        '▌ `maximumDelayTime` → iOS `AVAudioUnitDelay` 에 없음 (제거 또는 mac 전용 분기).',
      );
    }
    if (failureLogLooksLikeAvAudioSetInputVolume(joined)) {
      job.appendLine(
        '▌ `setInputVolume` → iOS `AVAudioMixerNode` 에 없음. '
        'dry/wet용 보조 믹서 + `outputVolume` 으로 바꿉니다.',
      );
    }
    if (failureLogLooksLikeManagedSettingsWebDomainsSpecific(joined)) {
      job.appendLine(
        '▌ `webDomains` → `Set<WebDomainToken>?` 에 `.specific` 을 쓸 수 없어요. '
        '`store.shield.webDomains = selection.webDomainTokens` 로 바꿉니다. '
        '(`applicationCategories` 만 `.specific` 정책)',
      );
    }
    job.appendLine(
      '▌ Delete Fix가 **자동 패치 + 빌드 재시도**를 시도했을 수 있어요. '
      '계속 실패하면 작업 서랍의 **▌ ═══ iOS Swift SDK API** 블록과 Xcode를 확인하세요.',
    );
  }

  static void _appendSwiftMissingSymbolGuidance(Job job, String joined) {
    final String? sym = extractSwiftMissingSymbolName(joined);
    final String label = sym ?? '해당 심볼';
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (Swift / Xcode) ───');
    job.appendLine(
      '▌ 원인: Xcode가 `$label` 이름을 현재 컴파일 단위에서 찾지 못했습니다. '
      '보통 정의한 `.swift` 파일이 Runner 타깃에 포함되지 않았거나, '
      '`import`가 빠졌거나, 이름이 바뀐 경우입니다.',
    );
    if (sym == 'ScreenTimeManager') {
      job.appendLine(
        '▌ Screen Time / 스크린 타임 차단 앱: FamilyControls·DeviceActivity 등 '
        'Apple 프레임워크와 엔타이틀먼트, 별도 Swift 구현이 필요합니다. '
        '문서: https://developer.apple.com/documentation/familycontrols',
      );
    }
    if ((sym ?? '').endsWith('Factory')) {
      job.appendLine(
        '▌ `$label` 처럼 Factory 타입이 없다고 나오면, 해당 타입을 담은 '
        '.swift 파일이 Runner Target Membership에서 빠진 경우가 흔합니다.',
      );
    }
    job.appendLine(
      '▌ Delete Fix가 먼저 Target Membership 자동 복구를 시도합니다. '
      '자동 복구가 적용되지 않으면 아래 「Xcode에서 Runner 열기」로 `ios/Runner`를 연 다음, '
      'File Inspector에서 Target Membership 과 import 를 확인하세요.',
    );
  }

  static void _appendSwiftProjectSourceCompileGuidance(Job job, String joined) {
    final List<String> paths = extractSwiftXcodebuildProjectSourceErrorPaths(
      joined,
    );
    final String files = paths.isEmpty
        ? '문제의 .swift'
        : paths.map((String p) => p.split('/').last).join(', ');
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (Swift 소스 컴파일) ───');
    job.appendLine(
      '▌ 원인: **서명·Entitlement·Delete Fix 버그가 아니라** 프로젝트 Swift 코드 '
      '컴파일 오류예요. Xcode가 `$files` 등을 거부했습니다.',
    );
    if (failureLogLooksLikeSwiftProjectSourceSyntaxError(joined)) {
      if (joined.contains("static member '") &&
          joined.contains('cannot be used on instance')) {
        job.appendLine(
          '▌ `static` 멤버는 `Self.` 또는 타입 이름으로 호출하세요 '
          '(인스턴스에서 바로 호출하면 실패).',
        );
      }
      if (joined.contains("extraneous argument label 'category:'")) {
        job.appendLine(
          '▌ `RiseLog.log(메시지, "카테고리")` 형식 — `category:` 인자 라벨은 없습니다.',
        );
      }
      if (joined.contains("Cannot find '") && joined.contains('in scope')) {
        job.appendLine(
          '▌ 심볼 누락: 함수 이름 오타(`handleDirectToggle` vs `handleDirectToggleCommand`) '
          '또는 import·Target Membership 을 확인하세요.',
        );
      }
    }
    job.appendLine(
      '▌ 👉 Xcode에서 해당 줄을 고친 뒤 「Terminal에서 빌드」를 다시 실행하세요. '
      '로그 맨 아래 서명 체크리스트는 이 오류와 무관할 수 있어요.',
    );
  }

  static void attachSwiftMissingSymbolActions(Job job, String joined) {
    final String? root = inferProjectRootFromJobLogLines(job.log);
    final String? sym = extractSwiftMissingSymbolName(joined);
    final String s = sym ?? 'YOUR_TYPE';
    job.setFailureActions(<JobAction>[
      JobAction(
        label: 'Xcode에서 Runner 열기',
        tag: 'hint_open_runner_swift_scope',
        run: () async {
          if (root == null) return;
          await FixShortcuts.openRunnerInXcode(root);
        },
      ),
      JobAction(
        label: 'Swift 심볼 체크리스트 복사',
        tag: 'hint_copy_swift_scope_checklist',
        run: () async {
          await Clipboard.setData(
            ClipboardData(
              text:
                  'Xcode: ios/Runner.xcworkspace 열기\n'
                  '- 검색(⌘⇧F)으로 $s 찾기\n'
                  '- 정의가 있는 .swift → File Inspector → Target Membership → Runner 체크\n'
                  '- AppDelegate.swift 에 필요한 import 확인\n'
                  '- Product → Clean Build Folder (⇧⌘K) 후 재빌드\n',
            ),
          );
        },
      ),
      ...job.failureActions,
    ]);
  }

  static void _appendXcodeConcurrentBuildGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (Xcode 동시 빌드) ───');
    job.appendLine(
      '▌ 원인: 이 Mac에서 두 개 이상의 iOS/Xcode 빌드가 겹치면 Xcode가 '
      '"concurrent builds"로 거부하거나 재시도합니다.',
    );
    job.appendLine(
      '▌ 자동 조치: Delete Fix는 iOS 릴리스 빌드를 큐로 순차 실행합니다. '
      '그래도 이 메시지가 보이면 다른 터미널의 `flutter build ios` 를 중지하고, '
      '작업 목록에서 불필요한 재설치를 취소한 뒤 한 번에 하나만 돌려 주세요.',
    );
  }

  static void attachXcodeConcurrentBuildActions(Job job) {
    const String clip =
        '# 다른 터미널 / CI 의 flutter build ios 중지\n'
        '# Delete Fix에서 돌아가는 다른 재설치는 취소\n'
        '# 하나 끝난 뒤 다시 재설치\n';
    job.setFailureActions(<JobAction>[
      JobAction(
        label: '동시 빌드 방지 체크리스트 복사',
        tag: 'hint_copy_concurrent_build_checklist',
        run: () async {
          await Clipboard.setData(const ClipboardData(text: clip));
        },
      ),
      JobAction(
        label: '터미널 열기',
        tag: 'hint_open_terminal_concurrent',
        run: () async {
          await Process.run('open', <String>['-a', 'Terminal']);
        },
      ),
      ...job.failureActions,
    ]);
  }

  static void _appendDuplicateInfoPlistGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 ───');
    job.appendLine(
      '▌ 원인: Xcode 가 **같은 출력 경로**(`…/Info.plist`)를 두 개의 빌드 단계가 '
      '동시에 만들려고 해서 충돌했습니다. (Copy Resources + Generate Info.plist 등)',
    );
    job.appendLine(
      '▌ 해결: Xcode에서 해당 타깃의 **Build Phases → Copy Bundle Resources** '
      '에 들어 있는 `Info.plist` 항목을 제거하거나, Generate Info.plist 설정과 '
      '한쪽만 남기도록 정리하세요.',
    );
    job.appendLine(
      '▌ 위쪽 로그에 `copy command from` 과 `process command with output` 이 '
      '같은 파일을 가리키면 그 두 단계가 겹친 것입니다.',
    );
    job.appendLine(
      '▌ 정리 후: Product → **Clean Build Folder** → Delete Fix에서 다시 '
      '「폰에 빌드」를 실행하세요.',
    );
  }

  static void attachDuplicateInfoPlistActions(Job job) {
    final String? root = inferProjectRootFromJobLogLines(job.log);
    job.setFailureActions(<JobAction>[
      JobAction(
        label: 'Xcode에서 프로젝트 열기',
        tag: 'hint_open_xcode_dup_plist',
        run: () async {
          if (root != null) {
            await Process.run('open', <String>['-a', 'Xcode', root]);
          } else {
            await Process.run('open', <String>['-a', 'Xcode']);
          }
        },
      ),
      JobAction(
        label: 'Info.plist 중복 해결 체크리스트 복사',
        tag: 'hint_copy_dup_plist',
        run: () async {
          await Clipboard.setData(
            const ClipboardData(
              text:
                  '# Xcode — Multiple commands produce …/Info.plist\n'
                  '# 1) Target → Build Phases → Copy Bundle Resources\n'
                  '#    → Remove "Info.plist" if present (do not delete file from disk).\n'
                  '# 2) Target → Build Settings → search INFOPLIST_FILE / GENERATE_INFOPLIST_FILE\n'
                  '#    → ensure only one mechanism generates the app Info.plist.\n'
                  '# 3) Product → Clean Build Folder, then rebuild from Delete Fix.\n',
            ),
          );
        },
      ),
      ...job.failureActions,
    ]);
  }

  /// When [rebuildAndInstall] bails out early because the path is an `.app`
  /// bundle, or when a failed log shows `.dart_tool` missing under `.app`.
  static void attachFlutterIosWrongAppBundleRoot(
    Job job, {
    required String badRoot,
  }) {
    final List<JobAction> head = <JobAction>[
      if (badRoot.isNotEmpty)
        JobAction(
          label: '문제 경로 Finder에서 보기',
          tag: 'hint_wrong_flutter_root_reveal',
          run: () async {
            await Process.run('open', <String>['-R', badRoot]);
          },
        ),
      JobAction(
        label: '올바른 루트 추정 → 터미널 명령 복사',
        tag: 'hint_copy_resolved_flutter_root',
        run: () async {
          final String? fixed = await resolveFlutterIosProjectRootForBuild(
            badRoot,
          );
          if (fixed == null) {
            await Clipboard.setData(
              const ClipboardData(
                text:
                    '# Delete Fix가 `.app` 옆/상위에서 매칭되는 Flutter 소스를 '
                    '찾지 못했습니다.\n'
                    '# iPhone 탭에서 `pubspec.yaml` + `ios/` + `.dart_tool` 이 '
                    '함께 있는 폴더를 고른 뒤 다시 「재설치」하세요.\n',
              ),
            );
            return;
          }
          await Clipboard.setData(
            ClipboardData(
              text:
                  '# 잘못된 cwd였던 경로:\n# $badRoot\n\n'
                  'cd ${jsonEncode(fixed)}\n'
                  'flutter pub get\n'
                  'flutter build ios --release\n',
            ),
          );
        },
      ),
      JobAction(
        label: '잘못된 `.app` 루트 — 설명 복사',
        tag: 'hint_copy_wrong_app_bundle_explain',
        run: () async {
          await Clipboard.setData(
            const ClipboardData(
              text:
                  'Delete Fix / Flutter iOS 빌드 오류 — cwd가 .app 번들인 경우\n'
                  '\n'
                  '증상: .dart_tool/package_config.json 를 읽지 못함.\n'
                  '원인: 바탕화면 등에 복사한 Something.app 안에 pubspec만 있고 '
                  '실제 툴체인(.dart_tool)이 없는 채로 빌드가 돌아감.\n'
                  '\n'
                  '해결: Delete Fix 소스 스캔에서 해당 .app 은 더 이상 프로젝트로 '
                  '잡히지 않습니다. 실제 소스 트리를 스캔 경로에 두고 같은 앱을 '
                  '다시 선택하세요.\n',
            ),
          );
        },
      ),
    ];
    job.setFailureActions(<JobAction>[...head, ...job.failureActions]);
  }

  static void _appendFlutterIosWrongAppBundleRootGuidance(
    Job job,
    String joined,
  ) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (Flutter iOS · 프로젝트 경로) ───');
    job.appendLine(
      '▌ 원인: `flutter build` 작업 폴더가 **.app 번들**(복사본·껍데기)을 '
      '가리키고 있어 `.dart_tool/package_config.json` 을 열지 못했습니다.',
    );
    job.appendLine(
      '▌ Delete Fix는 이제 스캔 시 `.app` 안의 `pubspec.yaml` 만으로는 '
      '프로젝트로 등록하지 않으며, 재설치 전에 가능한 한 **옆 폴더·상위 폴더**에서 '
      '같은 패키지 이름의 실제 소스 루트로 경로를 바로잡습니다.',
    );
    job.appendLine(
      '▌ 그다음: 아래 「올바른 루트 추정 → 터미널 명령 복사」로 확인한 뒤, '
      'iPhone 탭에서 올바른 폴더를 고르고 다시 「재설치」하세요.',
    );
  }

  static void _appendFlutterVersionMismatchGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (버전 불일치) ───');
    job.appendLine(
      '▌ `pubspec.yaml` 과 `lib/.../app_version.dart` 숫자가 달랐습니다. '
      '재설치 시 Delete Fix가 **자동으로 pubspec 을 맞추고** '
      '`--build-name` / `--build-number` 로 빌드합니다.',
    );
    job.appendLine(
      '▌ 다음에도 Finder·앱 배지가 다르면 `app_version.dart` 의 '
      'mac/ios 버전·빌드 번호를 올린 뒤 다시 「재설치」만 누르세요.',
    );
  }

  static void _appendSelfBuildMinimalPathGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자체 빌드 (PATH / git) ───');
    job.appendLine(
      '▌ 원인: 앱 안에서 스크립트를 실행할 때 PATH에 `/usr/bin` 이 없어 '
      '`dirname`·`git`·CocoaPods가 실패했습니다.',
    );
    job.appendLine(
      '▌ 자동: PATH·UTF-8 보강 후 **한 번 더** `build_release.sh` 를 실행합니다. '
      '「전체 클린으로 자체 빌드 재시도」도 사용할 수 있어요.',
    );
  }

  static void _appendTargetAppDartCompileGuidance(Job job, String joined) {
    job.appendLine('');
    if (failureLogLooksLikeDartGoRouterContextExtension(joined)) {
      job.appendLine(
        '▌ ─── Flutter 앱 · go_router `context.push` (import/오버레이) ───',
      );
      job.appendLine(
        '▌ `context.push` / `go` / `pop` 은 **go_router** 확장입니다. '
        '일반 import 가 없거나, GoRouter 셸 **밖** 오버레이에서는 흰 화면이 날 수 있어요.',
      );
      job.appendLine(
        '▌ **Delete Fix 자동 수리**: `package:go_router/go_router.dart` 추가 또는 '
        '프로젝트 `*Navigation.push(..., from: context)` 래퍼로 교체 후 「재시도」.',
      );
      job.appendLine(
        '▌ Cursor: 해당 `.dart` 줄 — import 추가 vs `IsleNavigation` 같은 래퍼 선택.',
      );
      return;
    }
    if (failureLogLooksLikeDartMissingImportFile(joined)) {
      final String? mirrorRoot = inferMirrorBuildRootFromJobLogLines(job.log);
      final String? canonRoot =
          inferCanonicalProjectRootFromJobLogLines(job.log) ??
          inferProjectRootFromJobLogLines(job.log);
      if (mirrorRoot != null &&
          canonRoot != null &&
          failureLogLooksLikeStaleSpaceSafeMirrorDart(
            joined,
            canonicalRoot: canonRoot,
            buildRoot: mirrorRoot,
          )) {
        job.appendLine('▌ ─── **공백·쉼표 경로 미러** · 오래된 `lib/` 복사본 ───');
        job.appendLine(
          '▌ 원본 폴더의 Dart 는 고쳤지만, 빌드는 **미러 경로**에서 돌아가 '
          '`pubspec.lock` 만 같으면 rsync 가 생략될 수 있어요.',
        );
        job.appendLine(
          '▌ **Delete Fix 자동 수리**: Terminal 실패 시 `lib/` rsync 동기화 후 '
          '빌드 **한 번 더** 시도 · 「Terminal에서 빌드」로 스크립트 재생성.',
        );
        return;
      }
      final String? missing = DartMissingFileAutofix.parseMissingRelativePath(
        joined,
      );
      job.appendLine(
        '▌ ─── **당신 Flutter 앱** 소스에 파일이 없어요 (Delete Fix 버그 아님) ───',
      );
      if (missing != null) {
        job.appendLine('▌ 누락: `$missing`');
      }
      job.appendLine(
        '▌ import 가 가리키는 `.dart` 파일이 프로젝트 `lib/` 안에 없습니다. '
        'Git에서 빠졌거나, rename 후 import 를 안 고친 경우가 많아요.',
      );
      job.appendLine(
        '▌ **Delete Fix가 할 수 있는 것**: 같은 이름 파일이 다른 폴더에 있으면 import '
        '경로 수정 · 없으면 **임시 스텁** 생성 후 아래 「재시도」.',
      );
      job.appendLine(
        '▌ **당신이 Cursor에서 할 것**: 스텁을 실제 구현으로 바꾸거나, '
        '파일을 프로젝트에 다시 추가하세요.',
      );
      job.appendLine('▌ `flutter clean` 만으로는 이 오류가 사라지지 않습니다 — 소스를 고쳐야 해요.');
      return;
    }
    job.appendLine('▌ ─── 대상 앱 Dart 컴파일 오류 (Gradle/SDK 아님) ───');
    final RegExp firstError = RegExp(
      r'(lib/[^\s:]+\.dart):(\d+):(\d+):\s*Error:\s*(.+)',
    );
    final Match? m = firstError.firstMatch(joined);
    if (m != null) {
      job.appendLine('▌ 첫 오류: ${m.group(1)}:${m.group(2)} — ${m.group(4)}');
    }
    job.appendLine(
      '▌ 로그의 `*.dart:줄:열: Error:` 는 **설치하려는 Flutter 앱 소스** 문제입니다. '
      '`flutter clean`·SDK만으로는 API/문법 오류가 사라지지 않아요.',
    );
    job.appendLine(
      '▌ 프로젝트 루트에서 `flutter analyze` → 해당 파일 수정 → '
      'Delete Fix에서 Android 설치를 다시 실행하세요.',
    );
    if (joined.contains('No named parameter with the name')) {
      job.appendLine(
        '▌ **위젯 API 오류** 예: `Material`에는 `border`가 없습니다. '
        '`shape: RoundedRectangleBorder(side: BorderSide(...))` 로 테두리를 넣으세요.',
      );
    }
  }

  /// Kotlin `Unresolved reference 'X'` → `compileXxxKotlin` 실패. 대상 앱의
  /// **Kotlin 소스**가 선언되지 않은 심볼을 참조한 것이라, Delete Fix가 값을
  /// 지어낼 수 없습니다. 정확한 파일:줄:심볼 위치와 가장 흔한 원인(액티비티
  /// 결과 요청 코드 상수 누락)을 짚어 주고, **예전 APK는 설치하지 않는다**는
  /// 보증을 다시 확인합니다.
  static void _appendKotlinUnresolvedReferenceGuidance(Job job, String joined) {
    final List<KotlinUnresolvedRef> refs = extractKotlinUnresolvedReferences(
      joined,
    );
    job.appendLine('');
    job.appendLine('▌ ─── Android Kotlin 컴파일 오류 (Gradle/SDK 아님) ───');
    if (refs.isEmpty) {
      job.appendLine(
        '▌ 대상 앱의 **Kotlin 소스**에 `Unresolved reference`(선언되지 않은 '
        '심볼 참조)가 있어 `compileXxxKotlin` 태스크가 실패했습니다. '
        '로그의 `e: file://….kt:줄:열` 줄을 찾아 해당 위치를 여세요.',
      );
    } else {
      for (final KotlinUnresolvedRef r in refs.take(5)) {
        job.appendLine(
          "▌ 미해결 심볼 `${r.symbol}` → ${r.location} (열 ${r.column}): "
          '이 이름이 참조되지만 어디에도 **선언**돼 있지 않습니다.',
        );
      }
      if (refs.length > 5) {
        job.appendLine('▌ … 외 ${refs.length - 5}건 더 (로그 참고).');
      }
    }
    if (kotlinUnresolvedRefLooksLikeMissingRequestCode(joined, refs)) {
      job.appendLine(
        '▌ **가장 흔한 원인**: `startActivityForResult` / `onActivityResult` 가 '
        '쓰는 요청 코드 상수(예: `REQUEST_VPN`)가 클래스 `companion object` 안의 '
        '`private const val REQUEST_VPN = 5xxxx` 선언과 함께 추가되지 않았습니다. '
        '`companion object` 에 정수 상수를 선언하면 해결됩니다.',
      );
    }
    job.appendLine(
      '▌ `flutter clean`·SDK·Gradle 옵션으로는 사라지지 않는 **소스 코드** '
      '문제입니다. Android Studio에서 해당 파일을 열어 심볼을 선언/임포트한 뒤 '
      'Delete Fix에서 「Android 폰 설치」를 다시 실행하세요.',
    );
    job.appendLine(
      '▌ 안심: 빌드가 실패했으므로 **예전 APK는 설치되지 않습니다** — '
      '폰에는 옛 버전이 그대로 남아 있습니다.',
    );
  }

  static void _appendSelfBuildCompileGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자체 빌드 (Dart / Xcode 컴파일) ───');
    final String joined = job.log.join('\n');
    if (failureLogLooksLikeDartNullableTypeMismatch(joined)) {
      job.appendLine(
        '▌ **nullable 타입 불일치** (`String?` → `String` 등)는 Delete Fix가 '
        '`lib/` 소스에서 `String` → `String?` 로 **자동 widening** 을 시도합니다. '
        '작업 로그 위쪽에 「자동 코딩 수리」가 보이면 한 번 더 빌드하세요.',
      );
    }
    if (failureLogLooksLikeDartStringDollarEscape(joined)) {
      job.appendLine(
        '▌ **문자열 안 셸 dollar-paren (playbook·Terminal 레시피)** 오류는 '
        'Delete Fix가 lib/ 해당 줄을 **자동 이스케이프** 합니다. '
        '「자동 코딩 수리」 후 빌드를 한 번 더 시도하세요.',
      );
    }
    job.appendLine(
      '▌ **그 외 문법 오류**(`isn\'t a type`, `unawaited` 등)는 '
      '코드를 고쳐야 합니다 — `--full-clean` 만으로는 안 됩니다.',
    );
    job.appendLine(
      '▌ 수동: 프로젝트 루트에서 `flutter analyze` → 빨간 줄 수정 → '
      '다시 「Delete Fix 자체 최신 빌드」',
    );
  }

  static void _appendDeployQueueGuidance(Job job, String joined) {
    job.appendLine('');
    job.appendLine('▌ ─── 배포 대기열 ───');
    if (joined.contains('iPhone USB 기기가 선택되지 않음')) {
      job.appendLine(
        '▌ **iPhone** 항목은 상단 **iPhone** 탭에서 USB 기기를 선택한 뒤 '
        '다시 「선택 항목 빌드·배포」를 누르세요.',
      );
    }
    if (joined.contains('Terminal') ||
        joined.contains('대기열') ||
        joined.contains('자동 Terminal')) {
      job.appendLine(
        '▌ RAM이 낮으면 **Terminal만** 순서대로 열고 Delete Fix 안에서는 빌드·로그 tail을 '
        '하지 않습니다. RAM **차단** 수준이면 Terminal도 열지 않고 대기·중단합니다.',
      );
    }
    if (joined.contains('iPhone UUID 없음')) {
      job.appendLine(
        '▌ **배포 대기열**이 UUID 를 못 찾았어요. 최신 Delete Fix 는 '
        '**직전 연결값 → devicectl 목록** 순으로 UUID 를 쓰고, '
        '상단 「연결 끊김」이어도 **Terminal 대기열**을 엽니다.',
      );
      job.appendLine('▌ iPhone 탭 **새로 고침** 한 번이면 Mac 전체 직전 UUID 가 저장됩니다.');
    }
    if (failureLogLooksLikeFalseDeviceLinkDisconnect(joined)) {
      job.appendLine(
        '▌ **가짜 연결 끊김** 가능: Finder·USB 에는 폰이 보이는데 Delete Fix 만 '
        '빨간 「연결 끊김」일 수 있어요. 앱이 **자동 검열**(CoreDevice 웜업)을 '
        '시도합니다 — 노란 「연결 자동 검열 중」이 잠깐 보이면 정상입니다.',
      );
      job.appendLine(
        '▌ 1분 후에도 빨간색이면 iPhone 탭 상단 **새로 고침** · 케이블 직결 · '
        '잠금 해제 후 다시 시도하세요.',
      );
    } else if (failureLogLooksLikeDeviceTunnelLost(joined) ||
        joined.contains('device_link_lost')) {
      job.appendLine(
        '▌ iPhone 연결이 끊겨 있어요 — 케이블·잠금 해제·개발자 모드 후 '
        'F5 새로고침 → 한 프로젝트씩 「재설치」로 먼저 확인하세요.',
      );
    } else if (failureLogLooksLikeDevicectlDdiInstallStall(joined)) {
      job.appendLine(
        '▌ **빌드는 성공 · devicectl 설치가 DDI/터널에서 멈춤** — 최신 Delete Fix는 '
        '~60초 무진행 시 **ios-deploy(lockdownd)** 로 자동 전환하고, '
        '다음 빌드부터 그 경로를 **우선** 시도합니다.',
      );
      job.appendLine('');
      for (final String line in IosCoredeviceTunnelWarmup.koreanGuidanceLines) {
        job.appendLine(line);
      }
    } else if (failureLogLooksLikeCoredeviceWarmupInstallPrepStall(joined)) {
      job.appendLine(
        '▌ **빌드는 성공(30초~1분) · 설치 준비에서 멈춤** — 터널이 이미 connected 인데도 '
        'DDI 동기화·`devicectl device info` 가 무한 대기한 경우입니다.',
      );
      job.appendLine(
        '▌ 최신 Delete Fix: 터널 connected 이면 워밍업 생략 · DDI/device info 는 '
        '**최대 90s/45s** 후 설치로 진행합니다. Terminal **Ctrl+C** 후 '
        '「Terminal에서 빌드」로 스크립트 재생성하세요.',
      );
      job.appendLine(
        '▌ 이미 빌드된 .app 은 DerivedData/active 아래에 있습니다 — 재빌드 없이 '
        '설치만 다시 시도해도 됩니다.',
      );
    }
    if (failureLogLooksLikeTerminalRamWaitBeforeOpen(joined)) {
      job.appendLine(
        '▌ **예전 빌드** — RAM이 낮다고 **Terminal 열기 전에 대기**했어요. '
        '최신 Delete Fix는 RAM이 낮아도 **Terminal을 즉시** 엽니다. '
        'Delete Fix를 재설치한 뒤 「Android 폰 설치」/「Terminal 재설치」를 다시 누르세요.',
      );
    }
    if (joined.contains('cancelled') && joined.contains('Terminal')) {
      job.appendLine(
        '▌ 예전 빌드에서 RAM 차단 때문에 **cancelled**만 보일 수 있어요. '
        '최신 Delete Fix는 **Terminal을 즉시** 열고, 빌드·로그는 Terminal 창에서 확인합니다.',
      );
    }
    if (joined.contains('건너뜀') && joined.contains('RAM')) {
      job.appendLine(
        '▌ **실패가 아닙니다** — RAM이 차단 수준이면 Delete Fix가 의도적으로 '
        '빌드를 시작하지 않습니다. RAM 회복 후 다시 「선택 항목 빌드·배포」하거나 '
        '「터미널 명령 복사」를 쓰세요.',
      );
    }
    job.appendLine(
      '▌ 대기열은 항목마다 **재설치**와 같은 작업 서랍 줄을 만듭니다. '
      '노란 ⏸ = Terminal 앞 대기 · ⊘ 건너뜀 = RAM 등으로 **시작 안 함**.',
    );
  }

  static void _attachSelfBuildCompileActions(Job job) {
    job.setFailureActions(<JobAction>[
      JobAction(
        label: '전체 클린으로 자체 빌드 재시도',
        tag: 'hint_self_build_full_clean',
        run: () async {
          final String? root = inferProjectRootFromJobLogLines(job.log);
          if (root == null) return;
          await runDeleteFixReleaseBuildJob(repoRoot: root, fullClean: true);
        },
      ),
      ...job.failureActions,
    ]);
  }

  static void _appendXcodeBuildDbLockedGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (Xcode build.db) ───');
    job.appendLine(
      '▌ **DerivedData 손상** (`build.db` disk I/O · `Mkdtemp` · 중간 산출물 누락) — '
      '동시 빌드·강제 종료·디스크 압박 후 흔합니다. Delete Fix가 DerivedData·'
      'ModuleCache·`build/ios/XCBuildData` 를 정리한 뒤 **한 번 더** 빌드합니다.',
    );
    job.appendLine(
      '▌ 터미널에서 다른 `flutter build ios` / Xcode Product → Build 를 '
      '중지한 뒤 「재설치」 또는 **같은 Terminal 스크립트를 다시 실행**하세요.',
    );
  }

  static void _attachXcodeBuildDbLockedActions(Job job) {
    job.setFailureActions(<JobAction>[
      JobAction(
        label: 'build.db 잠금 — 다시 빌드 시도',
        tag: 'hint_ios_build_db_retry',
        run: () async {
          IosBuildDbLockRecovery.startFromFailedJob(job);
        },
      ),
      ...job.failureActions,
    ]);
  }

  static void _appendProjectInstallScriptGuidance(Job job, String joined) {
    if (failureLogLooksLikeProjectInstallBlockedByDirtySource(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── 프로젝트 설치 중단 · 소스 변경사항 확인 필요 ───');
      job.appendLine('▌ 프로젝트에 미커밋/미추적 파일이 있어 release_source_guard가 빌드를 막았어요.');
      job.appendLine('▌ 이번 시도는 `flutter pub get`, 빌드, iPhone 설치 전에 종료됐어요.');
      job.appendLine('▌ 변경사항을 확인해 커밋하거나, 현재 작업본을 설치할지 먼저 결정한 뒤 다시 실행하세요.');
      return;
    }
    final String? root = inferProjectRootFromJobLogLines(job.log);
    if (root == null) return;
    final ProjectRebuildRoute? rebuild =
        ProjectRebuildScript.findNativeIosDeviceRouteSync(root);
    if (rebuild != null) {
      job.appendLine('');
      job.appendLine('▌ ─── 프로젝트 rebuild (${rebuild.labelKo}) ───');
      job.appendLine(
        '▌ `version.json` 검증 경로 — parallelizeTargets·devicectl 이슈 우회.',
      );
      job.appendLine(
        '▌ iPhone 탭 → **「Terminal에서 빌드」** (최신 Delete Fix는 자동) 또는 '
        '**「프로젝트 rebuild」** 버튼.',
      );
      return;
    }
    final String? rel = ProjectIosInstallScript.findRelativePathSync(root);
    if (rel == null) return;
    job.appendLine('');
    job.appendLine('▌ ─── 프로젝트 설치 스크립트 ($rel) ───');
    if (failureLogLooksLikeProjectInstallBlockedByDirtySource(joined)) {
      job.appendLine(
        '▌ 앱 소스 파일이 수정 중이라 안전 가드가 설치를 막았어요. '
        '이번 실행은 빌드·기기 설치 단계에 도달하지 않았습니다.',
      );
      job.appendLine(
        '▌ 같은 Profile 설치를 바로 다시 누르지 마세요. Isle에서 반복 수정은 '
        '`./tool/agent_build_dispatch.sh iphone-hot-reload <iPhone-UDID>` '
        '세션으로 연결한 뒤 터미널에서 `r`을 눌러 반영하세요.',
      );
      job.appendLine('▌ 편집과 핫리로드를 끝내고 소스를 커밋한 다음에만 Profile 설치를 사용하세요.');
      return;
    }
    if (rel.contains('install-device-native')) {
      job.appendLine('▌ 네이티브 Xcode 빌드 + devicectl 설치 **검증된 얇은 경로**가 있어요.');
    } else {
      job.appendLine(
        '▌ 이 폴더에 **검증된 얇은 경로**가 있어요 (`flutter build ios --profile` + devicectl).',
      );
    }
    if (failureLogLooksLikeProjectInstallScriptEarlyFail(joined)) {
      job.appendLine(
        '▌ **이미 profile 경로**였지만 즉시 실패 — 구 Delete Fix가 device ID를 '
        '스크립트에 넘기지 않았을 수 있어요.',
      );
      job.appendLine('▌ 「Terminal에서 빌드」로 스크립트 **재생성** (우하단 배지 최신 확인) 후 재시도.');
    } else if (failureLogLooksLikeTerminalIosReleaseBuildFailed(joined) ||
        failureLogLooksLikeTerminalBuildExitedBeforeFlutterBuild(joined)) {
      job.appendLine(
        '▌ Terminal **release** 는 실패했지만 `$rel` **profile** 설치는 성공할 수 있어요.',
      );
    }
    job.appendLine('▌ iPhone 탭 → **「프로젝트 설치 스크립트」** 또는 아래 버튼을 사용하세요.');
  }

  static void _attachProjectInstallScriptActions(Job job, String joined) {
    final String? root = inferProjectRootFromJobLogLines(job.log);
    if (root == null) return;
    final String? deviceId = inferDeviceIdFromJobLogLines(job.log);
    final ProjectRebuildRoute? rebuild =
        ProjectRebuildScript.findNativeIosDeviceRouteSync(root);
    if (rebuild != null) {
      job.setFailureActions(<JobAction>[
        JobAction(
          label: ProjectRebuildScript.buttonLabel(rebuild),
          tag: 'hint_project_rebuild_script',
          run: () async {
            await ProjectRebuildScript.runInAppJob(
              route: rebuild,
              deviceId: deviceId,
            );
          },
        ),
        ...job.failureActions,
      ]);
      return;
    }
    final String? rel = ProjectIosInstallScript.findRelativePathSync(root);
    if (rel == null) return;
    job.setFailureActions(<JobAction>[
      JobAction(
        label: ProjectIosInstallScript.buttonLabel(rel),
        tag: 'hint_project_install_script',
        run: () async {
          await ProjectIosInstallScript.runInAppJob(
            projectRoot: root,
            relativePath: rel,
            deviceId: deviceId,
          );
        },
      ),
      ...job.failureActions,
    ]);
  }

  static void _appendProfileDevFastPathGuidance(Job job, String joined) {
    job.appendLine('');
    job.appendLine('▌ ─── Profile fast path (개발용 · Isle와 동일) ───');
    job.appendLine(
      '▌ **release** Terminal 파이프라인이 실패했을 때, 같은 프로젝트의 '
      '`flutter build ios --profile` + devicectl 경로로 폰 확인을 이어갈 수 있어요.',
    );
    job.appendLine('▌ 스토어/TestFlight 제출 전에는 **release** 도 별도로 통과해야 합니다.');
  }

  static void _attachProfileDevFastPathActions(Job job, String joined) {
    if (!failureLogLooksLikeTerminalIosReleaseBuildFailed(joined) &&
        !failureLogLooksLikeTerminalBuildExitedBeforeFlutterBuild(joined)) {
      return;
    }
    final String? deviceId = inferDeviceIdFromJobLogLines(job.log);
    job.setFailureActions(<JobAction>[
      JobAction(
        label: 'Profile로 시도 (Isle와 동일)',
        tag: 'hint_ios_profile_dev_fast_path',
        run: () async {
          IosProfileDevFastPath.startFromFailedJob(job, deviceId: deviceId);
        },
      ),
      ...job.failureActions,
    ]);
  }

  static void _appendImproperDefineFlagPathGuidance(Job job, String joined) {
    final String? frag = extractImproperDefineFlagFragment(joined);
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (Flutter iOS · 경로) ───');
    job.appendLine(
      '▌ 원인: 프로젝트 **폴더 경로**에 공백·쉼표가 있어 Xcode가 '
      'define 플래그를 잘못 나눕니다. (`Improperly formatted define flag`)',
    );
    if (frag != null && frag.isNotEmpty) {
      job.appendLine('▌ 로그: `$frag` — 전체 경로의 일부만 보이는 경우가 많습니다.');
    }
    job.appendLine(
      '▌ Delete Fix: **rsync 미러**(쉼표 없는 캐시 복사본) + xcconfig 경로 고정 + '
      '`flutter build` — 「재설치」·**Terminal에서 빌드**·**Debug 설치(미러)** 모두 지원. '
      '심볼릭 링크만으로는 `pub get` 이 원본 쉼표 경로로 풀려 같은 오류가 납니다.',
    );
  }

  static void _attachImproperDefineFlagPathActions(Job job) {
    final String? root = inferProjectRootFromJobLogLines(job.log);
    final String? deviceId = inferDeviceIdFromJobLogLines(job.log);
    final List<JobAction> extra = <JobAction>[
      JobAction(
        label: '경로 공백 복구 (링크에서 재빌드)',
        tag: 'hint_ios_define_flag_path_recovery',
        run: () async {
          IosDefineFlagPathRecovery.startFromFailedJob(job);
        },
      ),
      JobAction(
        label: 'Debug 설치 (미러 · flutter run 대체)',
        tag: 'hint_ios_define_flag_debug_mirror',
        run: () async {
          IosDefineFlagPathRecovery.startDebugDeviceInstallFromFailedJob(
            job,
            deviceId: deviceId,
          );
        },
      ),
      JobAction(
        label: '프로젝트 폴더 열기 (Finder)',
        tag: 'hint_open_project_root_define',
        run: () async {
          if (root == null) return;
          await Process.run('open', <String>[root]);
        },
      ),
    ];
    if (root != null) {
      final CommaRelocatePlan? plan = CommaPathAutoRelocate.planFor(root);
      if (plan != null) {
        extra.insert(
          1,
          JobAction(
            label: '폴더 이름 정리 (쉼표 → `-`)',
            tag: 'hint_comma_path_auto_relocate',
            run: () async {
              final String? gate = await CommaPathAutoRelocate.preflight(plan);
              if (gate != null) {
                final Job j = JobController.instance.add(
                  title: '폴더 이름 정리',
                  subtitle: '쉼표 경로',
                );
                j.appendLine('✗ $gate');
                j.finishFailed();
                return;
              }
              final CommaRelocateResult res =
                  await CommaPathAutoRelocate.execute(plan);
              final Job j = JobController.instance.add(
                title: '폴더 이름 정리',
                subtitle: plan.oldAncestor.split('/').last,
              );
              if (res.success) {
                j.appendLine('▌ ${plan.oldAncestor}');
                j.appendLine('▌   → ${plan.newAncestor}');
                j.appendLine('▌ 단축키(심볼릭 링크)로 예전 경로도 동작합니다.');
                j.appendLine('✓ 완료 — iPhone 탭에서 「Terminal에서 빌드」 재시도');
                j.finishSuccess();
              } else {
                j.appendLine('✗ ${res.errorKo ?? "실패"}');
                j.finishFailed();
              }
            },
          ),
        );
      }
    }
    job.setFailureActions(<JobAction>[...extra, ...job.failureActions]);
  }

  static void _appendEmbeddedBinaryFamilyGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (확장 번들 ID) ───');
    job.appendLine(
      '▌ **별도 앱** 설치 시 Runner뿐 아니라 Share·VPN·Shield 확장의 '
      'PRODUCT_BUNDLE_IDENTIFIER 도 같은 접미사로 맞춰야 합니다.',
    );
    job.appendLine(
      '▌ Delete Fix **자동 파일럿**이 패밀리 패치 후 재빌드를 시도합니다. '
      '한 번 성공하면 같은 유형은 더 빨리 같은 방법을 씁니다.',
    );
  }

  static void _appendIosCoredeviceTunnelJobGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (CoreDevice · Flutter 기기 목록) ───');
    job.appendLine(
      '▌ `devicectl`(Finder/Xcode 계열)과 `flutter devices`(Flutter CLI)는 '
      '같은 iPhone 이라도 **서로 다른 id 문자열**을 쓸 수 있습니다.',
    );
    job.appendLine(
      '▌ Delete Fix가 매핑·설치 순서를 바꿔도 실패하면: Xcode Devices 창을 연 뒤 '
      'USB를 재연결하고 iPhone 탭에서 새로 고침(⌘R) 하세요.',
    );
  }

  static void _attachIosCoredeviceTunnelRecoveryActions(Job job) {
    job.setFailureActions(<JobAction>[
      JobAction(
        label: 'Xcode → Devices 창 열기',
        tag: 'hint_xcode_devices_coredevice',
        run: FixShortcuts.openXcodeDevices,
      ),
      JobAction(
        label: '진단 명령 복사 (flutter + devicectl)',
        tag: 'hint_copy_ios_device_diag_clipboard',
        run: () async {
          await Clipboard.setData(
            const ClipboardData(
              text:
                  '# 터미널에 붙여 넣기 — 한 줄씩\n'
                  'flutter devices --machine\n'
                  'xcrun devicectl list devices\n',
            ),
          );
        },
      ),
      JobAction(
        label: '개인정보 보호 및 보안',
        tag: 'hint_privacy_security_ios_tunnel',
        run: FixShortcuts.openPrivacySettings,
      ),
      ...job.failureActions,
    ]);
  }

  static void _appendPhoneLockedLaunchGuidance(Job job, String joined) {
    job.appendLine('');
    job.appendLine('▌ ─── iPhone 잠금 (자동 실행 거부) ───');
    if (failureLogLooksLikeIosInstallSucceededLaunchLocked(joined)) {
      job.appendLine(
        '▌ **빌드·설치는 이미 성공**했어요. `devicectl` 이 앱을 켜려다 '
        '폰이 잠겨 있어서 거부된 경우입니다 — **재빌드는 필요 없습니다.**',
      );
    } else {
      job.appendLine('▌ iPhone 화면을 켜고 **잠금을 해제**한 뒤 다시 실행하세요.');
    }
    job.appendLine(
      '▌ 홈 화면에서 앱을 직접 탭하거나, iPhone 탭 **「실행」** · '
      '작업 로그 **「잠금 해제 후 다시 시도」** 를 누르세요.',
    );
    job.appendLine(
      '▌ Terminal 스크립트는 잠금 해제를 기다리며 최대 **90초** 자동 재시도합니다. '
      'Delete Fix를 재빌드한 뒤 「Terminal에서 빌드」로 스크립트를 다시 생성하세요.',
    );
    final String? deviceId = inferDeviceIdFromJobLogLines(job.log);
    final String? bundleId = _inferBundleIdFromJobLog(job.log);
    if (deviceId != null &&
        deviceId.isNotEmpty &&
        bundleId != null &&
        bundleId.isNotEmpty) {
      job.setFailureActions(<JobAction>[
        JobAction(
          label: '잠금 해제 후 다시 실행',
          tag: 'hint_retry_launch_after_unlock',
          run: () async {
            await Process.run('xcrun', <String>[
              'devicectl',
              'device',
              'process',
              'launch',
              '--device',
              deviceId,
              bundleId,
            ]);
          },
        ),
        ...job.failureActions,
      ]);
    }
  }

  static void _appendIosLaunchImmediateExitGuidance(Job job, String joined) {
    job.appendLine('');
    job.appendLine('▌ ─── iPhone 실행 직후 종료 (설치 성공 후) ───');
    job.appendLine(
      '▌ **빌드·설치·launch 호출은 성공**했지만 앱 프로세스가 바로 내려가고 있어요. '
      '이 경우는 설치 파이프라인 문제가 아니라 앱 런타임(권한/초기화) 이슈 가능성이 큽니다.',
    );
    job.appendLine(
      '▌ Delete Fix가 launch 후 프로세스 생존 확인 + 1회 자동 재실행까지 시도했는데 '
      '같은 결과면, Xcode Devices 로그에서 첫 크래시 원인을 확인해야 합니다.',
    );
  }

  static void _appendNativeIosDeviceBlueprintGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── 네이티브 실기기 블루프린트 (RiseSync / XcodeGen) ───');
    for (final String line in NativeIosDeviceBlueprint.koreanGuidanceLines) {
      job.appendLine(line);
    }
    job.appendLine(
      '▌ Delete Fix가 이미 `generic/platform=iOS` + devicectl 분리 설치를 씁니다. '
      '「Terminal에서 빌드」로 스크립트를 재생성하세요.',
    );
    job.appendLine(
      '▌ CoreDevice UUID ≠ UDID — 설치는 `xcrun devicectl list devices` 의 UUID.',
    );
  }

  static void _appendIosInstallStuckGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (폰 설치 멈춤) ───');
    job.appendLine(
      '▌ Mac Xcode 빌드는 **이미 끝났는데** `devicectl` 이 폰으로 복사하는 단계에서 '
      '오래 걸리거나 멈췄습니다. 8~10분은 **빌드가 아니라 설치·USB** 문제일 때가 많아요.',
    );
    job.appendLine(
      '▌ 동시에 여러 「재설치」를 돌리면 폰 설치가 겹쳐 더 느려집니다. '
      '작업 창에서 다른 재설치를 **취소**하고 한 프로젝트씩 다시 시도하세요.',
    );
    job.appendLine(
      '▌ 폰: 잠금 해제 · USB 케이블 · 「이 Mac 신뢰」 · 설정 → 일반 → '
      'VPN 및 기기 관리에서 개발자 앱 신뢰.',
    );
    job.appendLine(
      '▌ 미러·쉼표 경로 등에서는 **`flutter install`** 을 '
      '`devicectl` 단축 경로보다 **먼저** 자동 시도합니다. '
      '작업 로그의 「시도 순서」 줄을 확인하세요.',
    );
    job.appendLine(
      '▌ 최신 Delete Fix는 설치 무응답 시 프로세스를 끊고 '
      '**서로 다른 설치 경로**로 자동 재시도합니다.',
    );
  }

  static void _appendIosInstallSignatureGuidance(Job job, String joined) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (폰 설치 · 코드 서명) ───');
    job.appendLine(
      '▌ 빌드는 성공했지만 iPhone 이 `.app` 번들(안의 프레임워크) 서명을 '
      '검증하지 못해 설치를 거절했습니다. (로그의 `0xe8008014`, '
      '`ApplicationVerificationFailed`, `invalid signature` 등)',
    );
    job.appendLine(
      '▌ Xcode 가 Pods(gRPC 등)에 대해 띄우는 **Create Symlinks to Header '
      'Folders** 경고는 보통 이 문제와 무관합니다.',
    );
    job.appendLine(
      '▌ Delete Fix는 같은 작업 안에서 한 번 `flutter clean` + `build/ios` '
      '삭제 후 자동 재빌드·재설치를 시도합니다. 실패하면 아래 버튼으로 '
      'Pods까지 정리하거나, Xcode Signing 을 확인하세요.',
    );
    if (joined.contains('term_build_') ||
        joined.contains('external Terminal')) {
      job.appendLine(
        '▌ **외부 Terminal** 스크립트: 최신 Delete Fix는 설치 전 '
        '**Frameworks resign** + `0xe8008014` 시 **build/ios 재빌드**를 '
        '스크립트 안에서 자동 시도합니다. 「Terminal에서 빌드」로 '
        '스크립트를 **다시** 받은 뒤 한 번 더 실행하세요.',
      );
    }
  }

  static void _appendDiskFullGuidance(Job job, String joined) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (디스크 공간) ───');
    job.appendLine(
      '▌ 원인: Mac **저장 공간이 가득** 차서 Xcode·CocoaPods·pbxproj 백업이 '
      '파일을 쓸 수 없습니다. (`No space left on device`, ENOSPC, errno 28)',
    );
    job.appendLine(
      '▌ `pod install` / `project.pbxproj.deletefixbak` 실패도 **같은 Mac 디스크** '
      '문제일 때가 많습니다.',
    );
    job.appendLine(
      '▌ 로그에 UIKit·Metal 모듈 오류가 잔뜩 보여도 **근본 원인은 디스크**인 '
      '경우가 많습니다.',
    );
    job.appendLine(
      '▌ Delete Fix: 같은 작업에서 **DerivedData·ModuleCache·Flutter 임시**를 '
      '지운 뒤 한 번 더 빌드합니다. 부족하면 아래 「디스크 공간 확보」를 누르거나 '
      '시스템 설정 → 저장 공간을 비우세요.',
    );
  }

  static void _attachDiskFullActions(Job job) {
    const String clip =
        '# Mac 디스크 부족 — 개발 캐시만 (프로젝트 소스는 유지)\n'
        'rm -rf ~/Library/Developer/Xcode/DerivedData/*\n'
        'rm -rf ~/Library/Developer/Xcode/DerivedData/ModuleCache.noindex/*\n'
        '# Flutter 빌드 임시 (TMPDIR 아래 flutter_tools.*)\n'
        '# Delete Fix: 작업 창 「디스크 공간 확보」가 위를 앱에서 실행합니다.\n'
        '# 그래도 부족하면: 시스템 설정 → 일반 → 저장 공간\n';
    job.setFailureActions(<JobAction>[
      JobAction(
        label: '디스크 공간 확보 (캐시 정리 + 빌드)',
        tag: 'hint_mac_disk_full_recovery',
        run: () async {
          IosDiskFullRecovery.startFromFailedJob(job);
        },
      ),
      JobAction(
        label: '용량 큰 항목 검사',
        tag: 'hint_mac_storage_hogs_sheet',
        run: () async {
          MacStorageHogsSheetHost.tryOpen();
        },
      ),
      JobAction(
        label: 'Mac 저장 공간 열기',
        tag: 'hint_open_mac_storage',
        run: FixShortcuts.openStorageSettings,
      ),
      JobAction(
        label: 'Xcode에서 iPhone 열기',
        tag: 'hint_open_xcode_device_storage',
        run: () async {
          final String? id = inferDeviceIdFromJobLogLines(job.log);
          if (id == null) {
            await Process.run('open', <String>['-a', 'Xcode']);
            return;
          }
          final snap = await IphoneStorageProbe.fetch(id);
          final String? url = snap.screenViewingUrl;
          if (url != null && url.isNotEmpty) {
            await Process.run('open', <String>[url]);
          } else {
            await Process.run('open', <String>['-a', 'Xcode']);
          }
        },
      ),
      JobAction(
        label: '디스크 정리 명령 복사',
        tag: 'hint_copy_disk_cleanup_cmds',
        run: () async {
          await Clipboard.setData(const ClipboardData(text: clip));
        },
      ),
      ...job.failureActions,
    ]);
  }

  static void _attachIosInstallSignatureActions(Job job) {
    const String clip =
        '# iOS device install — invalid signature / 0xe8008014\n'
        'flutter clean\n'
        'rm -rf build/ios ios/Pods ios/Podfile.lock ios/.symlinks\n'
        'flutter pub get\n'
        'cd ios && pod install --repo-update && cd ..\n'
        'flutter build ios --release\n'
        '# Then install again from Delete Fix.\n';
    job.setFailureActions(<JobAction>[
      JobAction(
        label: 'iOS 설치 서명 복구 (clean·Pods)',
        tag: 'hint_ios_sig_install_recovery',
        run: () async {
          IosInstallSignatureRecovery.startFromFailedJob(job);
        },
      ),
      JobAction(
        label: 'Xcode Signing 열기 (Runner)',
        tag: 'hint_open_xcode_signing_sig',
        run: () async {
          final String? root = inferProjectRootFromJobLogLines(job.log);
          if (root == null) return;
          await FixShortcuts.openRunnerInXcode(root);
        },
      ),
      JobAction(
        label: '서명 복구 명령 복사',
        tag: 'hint_copy_ios_sig_checklist',
        run: () async {
          await Clipboard.setData(const ClipboardData(text: clip));
        },
      ),
      ...job.failureActions,
    ]);
  }

  /// Call when a job transitions to [JobStatus.failed].
  static void onJobFailed(Job job) {
    final String joined = job.log.join('\n');

    // Known recipes (Xcode missing platform + CocoaPods min iOS).
    FailurePlaybook.appendMatchingRecipes(job);

    if (failureLogLooksLikeStandaloneDebugFlutterEngineLaunchFail(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix 자동 진단 · debug 빌드 단독 실행 ───');
      job.appendLine(
        '▌ 원인: 폰에 깔린 앱이 **debug 빌드**예요. Xcode/Flutter 디버거 없이 '
        '홈 화면에서 바로 실행하면 iOS가 ptrace 권한을 막아 스플래시 직후 '
        '죽습니다 ("Cannot create a FlutterEngine instance in debug mode" / '
        '"system-debug children" deny). 코드 버그가 아니라 **빌드 종류** 문제.',
      );
      job.appendLine('▌ 해결: **release**(또는 profile) 모드로 다시 빌드/설치하세요.');
    }

    if (failureLogLooksLikeAndroidSdkMissing(joined)) {
      job.appendLine(
        '▌ **Android SDK** — Mac에 Android Studio SDK 또는 '
        '`flutter doctor --android-licenses` 가 필요합니다. '
        'Android 탭 APK 빌드는 iPhone/Xcode와 별도입니다.',
      );
    }

    if (failureLogLooksLikeTerminalRamWaitBeforeOpen(joined)) {
      job.appendLine(
        '▌ RAM이 낮아 **대기만** 하고 Terminal이 안 열렸어요 (구버전 동작). '
        '앱을 최신으로 빌드한 뒤 같은 버튼을 다시 누르면 **즉시 Terminal**이 열립니다.',
      );
    }

    if (joined.contains('RAM 부족 — 빌드가 차단') || joined.contains('강제 종료 방지')) {
      job.appendLine(
        '▌ **빌드 압력 차단** — Mac 여유 RAM이 너무 낮아 Delete Fix가 '
        '다시 강제 종료될 수 있어요. 「터미널 명령 복사」로 Terminal.app에서 '
        '직접 빌드하거나, 다른 앱을 닫고 「RAM 다시 확인」 후 재시도하세요.',
      );
      job.appendLine(
        '▌ RAM 대화상자·주황 배너가 거슬리면: 더보기(⋮) → **빌드 라우팅** → '
        '「RAM 안내 최소화」·「작업 서랍 자동 펼침 끄기」.',
      );
    }

    if (failureLogLooksLikeGradleSourceCompatibilityFinalized(joined)) {
      job.appendLine('');
      job.appendLine(
        '▌ ─── Android Gradle · sourceCompatibility finalized ───',
      );
      job.appendLine(
        '▌ 원인: Delete Fix JVM 블록이 `compileOptions` 를 너무 늦게 바꿔 '
        'Gradle이 멈췄습니다. **빌드 실패인데 예전 APK가 깔리면 안 됩니다.**',
      );
      job.appendLine(
        '▌ Delete Fix: `tasks.withType` 만 쓰는 JVM 블록으로 교체 후 '
        '「터미널 명령」/「Android 폰 설치」를 **다시** 실행하세요.',
      );
    }

    if (failureLogLooksLikeGradleAfterEvaluateAlreadyEvaluated(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Android Gradle · afterEvaluate 충돌 ───');
      job.appendLine(
        '▌ 원인: Flutter `evaluationDependsOn(:app)` 와 Delete Fix **afterEvaluate** '
        '블록(JVM 또는 compileSdk floor)이 겹치면 `project is already evaluated` 로 멈춥니다.',
      );
      job.appendLine(
        '▌ Delete Fix: JVM → task-only, compileSdk → **plugins.withId** 로 '
        '**자동 교체** 후 「터미널 명령 복사」/「Terminal에서 빌드」를 **다시** 실행하세요.',
      );
    }

    if (failureLogLooksLikeAndroidBuildBusyConflict(joined) ||
        failureLogLooksLikeAndroidBuildBusyWaitStuck(joined) ||
        failureLogLooksLikeAndroidBuildBusyWaitAborted(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Android · is-build-busy 대기 멈춤 ───');
      job.appendLine(
        '▌ 원인: **이 Terminal 스크립트 자신**을 busy로 잡거나, Delete Fix '
        '`jobStatus: running` 만 stale 로 남아 **30s×무한** 대기했을 수 있어요.',
      );
      job.appendLine(
        '▌ Delete Fix: busy self-exclude + **90s cap** + **adb guaranteed install** '
        '로 교체됨 — Android 탭 → 「Terminal에서 빌드」**다시** (스크립트 재생성).',
      );
    }

    if (failureLogLooksLikeAndroidBuildBusyConflict(joined) ||
        failureLogLooksLikeAndroidBuildBusyWaitAborted(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Android · 다른 빌드와 충돌 ───');
      job.appendLine(
        '▌ 원인: 같은 Mac에서 **Isle APK**·**Delete Fix iOS Terminal**·`flutter build` 가 '
        '동시에 돌면 Gradle/xcodebuild 가 겹칩니다.',
      );
      job.appendLine(
        '▌ iOS `term_build_*.sh` 가 **설치 완료 후에도 Terminal 탭만 남아** 있으면 '
        'Android가 busy로 막힐 수 있어요 — iOS 탭을 닫거나, **90s** 기다리면 APK가 **강행**됩니다.',
      );
      job.appendLine(
        '▌ Delete Fix SOP: `is-build-busy.sh` 가 **idle** 될 때까지 대기 후 '
        'Android **단독** 경로만 실행하세요. iOS Terminal은 끝난 뒤에.',
      );
    }

    if (failureLogLooksLikeAndroidBuildBusyWaitAborted(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Android · busy 대기 중 Terminal 종료 ───');
      job.appendLine(
        '▌ 로그가 `15s 대기 (0/90s)` 에서 끊기면 APK 빌드까지 **도달하지 못한** 상태예요.',
      );
      job.appendLine(
        '▌ **창을 닫지 말고** 최대 90s 기다리거나, 멈춘 iOS Delete Fix Terminal 탭을 '
        '종료한 뒤 Android 「Terminal에서 빌드」를 **다시** 실행하세요.',
      );
    }

    if (failureLogLooksLikeFlutterInstallNoMatchingAndroidDevice(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Android flutter install · 기기 ID ───');
      job.appendLine(
        '▌ `adb devices` 에는 보이는데 `flutter install` 이 기기를 못 찾으면 '
        'serial 불일치일 수 있어요.',
      );
      job.appendLine(
        '▌ Delete Fix SOP: `flutter devices` 로 android-arm64 id 확인 → '
        '「Terminal에서 빌드」 재실행 (adb install fallback 포함).',
      );
    }

    if (failureLogLooksLikeAndroidAlarmPostNotificationsDenied(joined) ||
        failureLogLooksLikeAndroidAlarmReliabilityAudit(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Android 알람 · POST_NOTIFICATIONS ───');
      job.appendLine(
        '▌ build 59 실기기 SOP: SCHEDULE_EXACT_ALARM · USE_FULL_SCREEN_INTENT 는 '
        '허용됐는데 **POST_NOTIFICATIONS 미허용** 이면 알람이 안 울릴 수 있어요.',
      );
      job.appendLine('▌ 폰: **설정 → RiseSync → 알림 허용** (또는 앱 「시작하기」→ 권한 설정).');
      job.appendLine(
        '▌ Delete Fix SOP 5: Terminal 설치 로그 끝의 **알림 설정 화면 열기** 를 '
        '눌렀거나, 「Terminal에서 빌드」를 다시 실행하세요.',
      );
      job.appendLine(
        '▌ Mac 검증: `flutter test test/core/alarm_reliability_guards_test.dart` '
        '등 47/47 단위 테스트.',
      );
    }

    if (failureLogLooksLikeFlutterApkFlavorBuiltButToolFailed(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Android flavor APK (Flutter false negative) ───');
      job.appendLine(
        '▌ Gradle은 `app-<flavor>-release.apk` 를 만들었는데 Flutter만 '
        '`app-release.apk` 를 찾다 exit ≠ 0 일 수 있어요 (Isle: full/light).',
      );
      job.appendLine(
        '▌ 최신 Delete Fix Terminal 스크립트는 **--flavor full** 우선 + '
        'APK가 있으면 설치를 계속합니다. 「Terminal에서 실행」을 다시 눌러 주세요.',
      );
    }

    if (failureLogLooksLikeAndroidCompileSdkKtsScriptError(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Android build.gradle.kts 스크립트 오류 ───');
      job.appendLine(
        '▌ 원인: 루트 `android/build.gradle.kts` 에 `BaseExtension.compileSdk` 를 '
        '썼는데, 그 API는 **app/library 모듈 안**에서만 쓸 수 있어요.',
      );
      job.appendLine(
        '▌ Delete Fix: 잘못된 블록을 지우고 **LibraryExtension.compileSdk** + '
        '**BaseExtension.compileSdkVersion(35)** 로 자동 교체합니다. '
        '「Terminal에서 실행」을 다시 눌러 주세요.',
      );
    }

    if (failureLogLooksLikeAndroidResourceLinkingAppCompat(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Android AppCompat 리소스 링크 (compileSdk) ───');
      job.appendLine(
        '▌ 원인: `flutter_inappwebview` 등 플러그인이 **낮은 compileSdk** 로 '
        '빌드되는데 AppCompat 1.7+ 테마는 **compileSdk 35** 가 필요해요.',
      );
      job.appendLine(
        '▌ Delete Fix: `android/build.gradle.kts` 에 **compileSdk 35 floor** 블록을 '
        '자동 추가합니다. Android 탭 → 「Terminal에서 빌드」/「폰 설치」 또는 '
        '작업 실패 로그의 **Terminal에서 실행** 을 다시 눌러 **새 스크립트**를 여세요.',
      );
      job.appendLine(
        '▌ 수동: **내 프로젝트 폴더 → 점검·자동 수리** 로 compileSdk floor 를 적용할 수 있어요.',
      );
    }

    if (failureLogLooksLikeAndroidJvmTargetMismatch(joined)) {
      job.appendLine(
        '▌ **JVM 1.8 vs Kotlin 21** — Delete Fix가 android/build.gradle 에 '
        'Java/Kotlin **17** 정렬 블록을 넣고 Terminal/APK 빌드를 한 번 더 '
        '시도했을 수 있어요.',
      );
      job.appendLine(
        '▌ Mac/iPhone/Android 탭 → **내 프로젝트 폴더** → 「점검·자동 수리」로 '
        '등록된 Flutter 프로젝트를 한 번에 맞출 수 있어요.',
      );
    }

    if (failureLogLooksLikeKotlinUnresolvedReference(joined)) {
      _appendKotlinUnresolvedReferenceGuidance(job, joined);
    }

    if (failureLogLooksLikeCoreDeviceInstallDeviceNotFound(joined)) {
      job.appendLine('');
      for (final String line in IosCoredeviceTunnelWarmup.koreanGuidanceLines) {
        job.appendLine(line);
      }
    }

    if (failureLogLooksLikeFlutterDartCompileError(joined) &&
        !job.title.contains('Delete Fix') &&
        (job.title.contains('Android') ||
            joined.contains('assembleRelease') ||
            joined.contains('flutter build ios') ||
            joined.contains('term_build_') ||
            joined.contains('iPhone build & install'))) {
      _appendTargetAppDartCompileGuidance(job, joined);
    }

    if (failureLogLooksLikeDartMissingMaterialIcon(joined)) {
      job.appendLine(
        '▌ **Material Icons 누락** — 현재 Flutter SDK에 없는 `Icons.*` 이름입니다. '
        'Delete Fix가 알려진 대체 아이콘으로 자동 수정을 시도할 수 있어요 '
        '(예: `headphones_off` → `headset_off`).',
      );
      job.appendLine(
        '▌ 수동: 해당 `.dart` 줄의 `Icons.…` 를 [material.io/icons](https://fonts.google.com/icons) '
        '또는 `flutter analyze` 로 확인한 존재하는 이름으로 바꾸세요.',
      );
    }

    if ((failureLogLooksLikeAndroidApkGradleNotProduced(joined) ||
            failureLogLooksLikeAndroidAabGradleNotProduced(joined) ||
            failureLogLooksLikeAndroidGradlePluginConflict(joined)) &&
        !failureLogLooksLikeFlutterDartCompileError(joined)) {
      job.appendLine(
        '▌ **Android APK/AAB 자동 복구** — pub get / flutter clean / Gradle clean '
        '후 빌드를 한 번 더 시도했을 수 있어요 (프로젝트당 1회). '
        '더보기 → 빌드 설정에서 끌 수 있습니다.',
      );
      job.appendLine(
        '▌ APK: `flutter build apk -v` · Play Store AAB: `flutter build appbundle -v` '
        '로 서명·minSdk·AGP 버전을 확인한 뒤 **다시 시도**를 누르세요.',
      );
    }

    if (failureLogLooksLikeMacAppBundlePathMismatch(joined)) {
      job.appendLine(
        '▌ **Mac .app 이름 불일치** — Xcode는 `PRODUCT_NAME`(예: CutSync)으로 '
        '빌드했는데 스크립트가 `pubspec.yaml` 이름(예: video_editor_auto_sync) '
        '경로만 찾았을 수 있어요.',
      );
      job.appendLine(
        '▌ 해결: Mac 탭에서 **「Mac 빌드 (Terminal)」** 을 다시 눌러 '
        '캐시 스크립트(`~/Library/Caches/dev.rogan.deletefix/mac_build_*.sh`)를 '
        '갱신하세요. 최신 Delete Fix는 `-derivedDataPath build/macos` 후 '
        'Release 폴더에서 실제 `.app` 을 찾아 실행합니다.',
      );
    }

    if (failureLogLooksLikeMacDeployBuildNumberMismatch(joined)) {
      job.appendLine(
        '▌ **Mac 배포** — `/Applications/` 복사 후 빌드 번호가 새 산출물과 '
        '다릅니다. sudo·권한·디스크 공간을 확인한 뒤 Mac 탭에서 '
        '**「Terminal에서 빌드」** 로 스크립트를 재생성하세요.',
      );
      job.appendLine(
        '▌ 앱 UI 버전이 안 바뀌면 VeliMac/Xcode **CFBundleVersion** 이 '
        '올라갔는지도 확인하세요 (빌드는 됐어도 표시 버전은 그대로일 수 있음).',
      );
    }

    if (failureLogLooksLikeMacDestinationButIosSdk(joined)) {
      job.appendLine(
        '▌ **iOS 전용 · Mac 실행 불가** — `platform=macOS` 로 빌드하면 '
        'iPhoneOS `.app` 만 생기고 Mac `open` 은 '
        '**incorrect executable format** 으로 끝납니다.',
      );
      job.appendLine(
        '▌ 해결: Delete Fix 최신 빌드 → Mac 탭 **「Mac 빌드 (Terminal)」** '
        '다시 (자동으로 `generic/platform=iOS` + USB iPhone 설치). '
        '또는 **iPhone 탭 → 재설치**.',
      );
      job.appendLine(
        '▌ 산출물은 `/Applications` 가 아니라 '
        '`build/DeleteFixNativeDerivedData/.../Release-iphoneos/` 에 있습니다.',
      );
    }

    if (failureLogLooksLikeXcodeDevelopmentTeamMissing(joined) ||
        failureLogLooksLikeTerminalNativeYourAppPlaceholder(joined) ||
        failureLogLooksLikeCoreDeviceMissingBuiltApp(joined)) {
      job.appendLine(
        '▌ **Xcode 서명 자동 점검** — Delete Fix가 Development Team · '
        '플레이스홀더 번들 ID(`com.yourname…`) · Terminal `YOUR.app` 경로를 '
        '고칩니다. 「재설치」 또는 iPhone Terminal 빌드를 **한 번 더** 누르세요.',
      );
      job.failureActions = <JobAction>[
        JobAction(
          label: 'Xcode Signing 열기',
          tag: 'hint_xcode_signing_autofix',
          run: () async {
            final String? root = job.retrySpec?.projectRoot;
            if (root != null && root.isNotEmpty) {
              await FixShortcuts.openRunnerInXcode(root);
            }
          },
        ),
        ...job.failureActions,
      ];
    }

    if (failureLogLooksLikeTerminalScriptSedBroken(joined) ||
        (job.title.contains('Terminal') &&
            joined.contains('Terminal 스크립트 오류'))) {
      job.appendLine(
        '▌ **Terminal 별도 앱 스크립트(sed) 오류** — Delete Fix 최신 빌드는 '
        '앱 안에서 pbxproj 를 패치합니다. 더보기 → Delete Fix 자체 최신 빌드 후 '
        '같은 재설치를 다시 시도하세요.',
      );
    }

    if (failureLogLooksLikeOrphanOrSyntaxInCachedScript(joined) ||
        failureLogLooksLikeFastPathFiGlueSyntax(joined)) {
      job.appendLine(
        '▌ **캐시된 Terminal 스크립트 문법 오류** — 옛 생성기가 bash `if`/`fi` '
        '를 깨뜨려 **Terminal이 시작 직후 멈춘 것처럼** 보일 수 있어요. '
        '폰 설치는 아직 안 됐을 가능성이 큽니다.',
      );
      if (failureLogLooksLikeFastPathFiGlueSyntax(joined)) {
        job.appendLine(
          '▌ 원인: 빌드 fast-path 래퍼가 `pub get` 뒤 `fi` 를 한 줄로 붙여 '
          '`pub getfi` / `fifi` 가 됐어요 (Delete Fix 생성기 버그).',
        );
        job.appendLine(
          '▌ 최신 스크립트는 실행 시작 시 자동 복구하거나, '
          '**「Terminal에서 빌드」** 로 재생성하세요.',
        );
      }
      if (failureLogLooksLikePreambleSelfHealFailed(joined)) {
        job.appendLine(
          '▌ **캐시 Terminal preamble self-heal 실패** — 옛 빌드가 깨진 grep/Python '
          '블록을 남겼어요. Delete Fix **최신 빌드** 후 iPhone 탭 '
          '**「Terminal에서 빌드」** 로 스크립트를 재생성하세요 (단일 패스 preamble 패치).',
        );
      }
      if (failureLogLooksLikeDuplicateTerminalPreambleBanner(joined)) {
        job.appendLine(
          '▌ **시작 배너가 두 번** 찍혔어요 — 옛 스크립트가 preamble marker stamp 후 '
          '`exec bash` 로 재시작한 흔적입니다. Mac/iPhone 탭 **「Terminal에서 빌드」** '
          '로 스크립트를 재생성하면 한 번만 출력됩니다 (최신 Delete Fix).',
        );
      }
      if (failureLogLooksLikeFastPathFiSelfHealPythonLoop(joined)) {
        job.appendLine(
          '▌ **self-heal Python 문법 오류** — 옛 빌드 preamble 이 `pub getfi` 를 '
          '고치려다 무한 재실행 루프에 빠졌어요. **「Terminal에서 빌드」** 로 '
          '스크립트를 다시 생성하세요 (최신 빌드는 `chr(10)` 패치).',
        );
      }
      job.appendLine(
        '▌ 해결: Delete Fix **최신 빌드** 확인 후 iPhone 탭 **「Terminal에서 빌드」** '
        '로 스크립트 재생성 (생성 시 `bash -n` 자가 검증).',
      );
    }

    if (failureLogLooksLikeBinWaitAfterBuildSucceeded(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix · 빌드는 성공, 스크립트만 실패 ───');
      job.appendLine(
        '▌ **BUILD SUCCEEDED** 인데 `/bin/wait: No such file or directory` — '
        '프로젝트·Xcode 문제가 아니라 Delete Fix **watchdog 스크립트 버그**였어요. '
        'macOS에는 `/bin/wait` 바이너리가 없고 `wait` 는 쉘 내장 명령입니다.',
      );
      job.appendLine(
        '▌ 해결: Delete Fix 재빌드 후 iPhone 탭 **「Terminal에서 빌드」** 로 '
        '스크립트 재생성 (또는 같은 스크립트를 다시 실행 — 최신 스크립트는 시작 시 '
        '자동으로 `/bin/wait` → `wait` 패치). 이미 빌드된 `.app` 이 있으면 설치만 '
        '빠르게 끝날 수 있어요.',
      );
    }

    if (failureLogLooksLikeMissingProgressEmitHelper(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix · 빌드는 성공, 설치 직전 스크립트만 실패 ───');
      job.appendLine(
        '▌ **BUILD SUCCEEDED** 인데 `_df_progress_emit: command not found` '
        '(exit 127) — RiseSync/Xcode 문제가 아니라 Delete Fix **설치 스크립트 버그**예요. '
        '앱 데이터 백업을 끈 네이티브 스크립트에 진행률 헬퍼가 빠졌습니다.',
      );
      job.appendLine(
        '▌ 해결: Delete Fix **최신 빌드** 후 iPhone 탭 **「Terminal에서 빌드」** 로 '
        '스크립트 재생성. 같은 스크립트를 다시 실행해도 최신 Delete Fix는 **시작 시** '
        '누락 헬퍼를 자동 정의하고 캐시 파일에도 삽입합니다. 이미 빌드된 `.app` 이 있으면 '
        '설치만 빠르게 끝날 수 있어요.',
      );
    }

    if (failureLogLooksLikeInstallParseSigpipe141(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix · 설치는 성공, 스크립트 파싱만 SIGPIPE(141) ───');
      job.appendLine(
        '▌ `installed bundle id (per devicectl)`까지 찍힌 뒤 `exit 141`이면 '
        '구 스크립트의 `grep | head` 파싱이 `pipefail`과 충돌한 케이스입니다.',
      );
      job.appendLine(
        '▌ 해결: iPhone 탭 **「Terminal에서 빌드」** 로 스크립트를 재생성하세요. '
        '최신 스크립트는 `awk ... exit` 파싱으로 141 오탐을 피합니다.',
      );
    }

    if (failureLogLooksLikeTerminalScriptMissingWatchdog(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix · Terminal 멈춤처럼 보임 (구 스크립트) ───');
      job.appendLine(
        '▌ `CompileSwift` 직후 로그가 끊긴 것처럼 보여도, Release·WMO 빌드는 '
        '**5~15분** 조용할 수 있어요 (WordOfLife처럼 Swift 파일이 많을 때).',
      );
      job.appendLine(
        '▌ 이 로그에는 **watchdog 하트비트가 없습니다** — Delete Fix를 재빌드한 뒤 '
        '「Terminal에서 빌드」로 스크립트를 **새로** 만드세요 (45초·1분마다 진행 표시).',
      );
    }

    if (failureLogLooksLikeNativePerRunColdDerivedData(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix · 네이티브 빌드가 유난히 오래 걸림 ───');
      job.appendLine(
        '▌ 예전 Terminal 스크립트는 **매번 새 DerivedData(`run_…`)** 를 만들어 '
        'PCM·Swift 전체 컴파일을 **처음부터** 반복했습니다 (멈춤이 아님).',
      );
      job.appendLine(
        '▌ **자동 반영**: iPhone 탭 **「Terminal에서 빌드」** 한 번이면 스크립트·'
        '`active` 캐시·(설정 시) Debug 설치가 적용됩니다. 구 `run_*` 는 Terminal이 '
        '**active로 승격**을 시도합니다.',
      );
    }

    if (failureLogLooksLikeTerminalAppWaitBudgetExpired(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix · Terminal 아직 실행 중일 수 있음 ───');
      job.appendLine(
        '▌ 앱 대기 한도에 걸렸지만 **Terminal 로그가 갱신 중**이었어요. '
        'Delete Fix 작업은 멈췄어도 **Terminal.app 빌드는 계속**될 수 있습니다.',
      );
      job.appendLine(
        '▌ Terminal 창·`~/Library/Caches/dev.rogan.deletefix/term_build_*.log` '
        '를 확인하세요. 끝나면 iPhone 탭에서 다시 「Terminal에서 빌드」 없이 '
        '「실행」만 해도 됩니다.',
      );
    }

    if (failureLogLooksLikeTerminalQuietSwiftCompile(joined) &&
        !failureLogLooksLikeTerminalScriptMissingWatchdog(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix · Swift 컴파일 조용한 구간 ───');
      job.appendLine(
        '▌ watchdog 하트비트 3줄: **「이 Terminal 빌드」** CPU·프로세스 수 vs '
        '**「Mac 전체 컴파일」** 합계·load — 둘을 구분해 읽으세요.',
      );
      job.appendLine(
        '▌ 「이 작업 CPU」가 높으면 이 터미널 빌드가 바쁜 것이고, '
        'Mac 합계만 높으면 다른 Xcode/Flutter 작업일 수 있습니다.',
      );
      job.appendLine(
        '▌ Firebase·appex 등 **대형 프로젝트**는 최신 스크립트가 '
        '20~30분까지 조용한 컴파일을 허용합니다. '
        'CPU·프로세스가 모두 없을 때만 자동 중단합니다.',
      );
    }

    if (failureLogLooksLikeTerminalBuildWatchdogHang(joined)) {
      job.appendLine(
        '▌ **Terminal 빌드 watchdog** — 로그가 오래 멈추고 컴파일 CPU도 없어서 '
        '(또는 40분 이상 무출력) Delete Fix가 xcodebuild/swift-frontend 를 정리했습니다.',
      );
      job.appendLine(
        '▌ `CompileSwift` 직후 **5~15분** 은 Release·전체 모듈 최적화 때문에 '
        '출력이 없을 수 있어요 — 최신 스크립트는 **45초·1분마다 하트비트**를 찍습니다.',
      );
      job.appendLine(
        '▌ 해결: iPhone 탭 **「Terminal에서 빌드」** 로 스크립트 재생성 후 재시도. '
        '같은 위치에서 반복되면 Xcode에서 **Debug** 빌드로 병목 Swift 파일을 좁혀 보세요.',
      );
    }

    if (failureLogLooksLikeBrokenQuotedBundlePreamblePatch(joined)) {
      job.appendLine(
        '▌ **캐시 스크립트 전처리 구문 오류** — 구버전 preamble의 따옴표 패치 sed 한 줄이 깨져 '
        'bash가 시작 직후 종료됐어요. 앱/프로젝트 코드 문제가 아닙니다.',
      );
      job.appendLine(
        '▌ 해결: iPhone 탭 **「Terminal에서 빌드」** 로 스크립트 재생성. '
        '최신 빌드는 sed 대신 python 패치로 자동 복구합니다.',
      );
    }

    if (failureLogLooksLikeBashArithmeticDollarOverescape(joined)) {
      job.appendLine(
        '▌ **생성 스크립트 bash 산술 구문 오류** — CoreDevice 설치 헬퍼가 raw string에 '
        '잘못 이스케이프된 `\$((_elapsed` 를 그대로 썼어요. Flutter/Xcode 프로젝트 '
        '문제가 아닙니다.',
      );
      job.appendLine(
        '▌ 해결: Delete Fix **최신 빌드** 확인 후 iPhone 탭 **「Terminal에서 빌드」** 로 '
        '스크립트 재생성 (`bash -n` 자가 검증 통과).',
      );
    }

    if (failureLogLooksLikeProgressWithinPhaseDivisionByZero(joined)) {
      job.appendLine(
        '▌ **진행률 헬퍼 산술 오류** — `_df_progress_within_phase` 가 빈 `_max` 로 '
        '0 나눗셈을 했어요 (구 cached 스크립트). 빌드/설치 본문은 계속될 수 있지만 '
        '진행 % 표시가 깨집니다.',
      );
      job.appendLine(
        '▌ 해결: Delete Fix **최신 빌드** 후 **「Terminal에서 빌드」** 로 스크립트 재생성. '
        '최신 스크립트는 빈 timeout 을 1로 보정합니다.',
      );
    }

    if (failureLogLooksLikeIosDeployUdidTablePollution(joined)) {
      job.appendLine(
        '▌ **ios-deploy UDID 오염** — `devicectl list devices --json-output` 의 '
        '텍스트 표가 stdout 으로 섞여 `--id` 에 전달됐어요. '
        '`Waiting for iOS device` 가 무한 대기처럼 보입니다.',
      );
      job.appendLine(
        '▌ 해결: Delete Fix **최신 빌드** 후 **「Terminal에서 빌드」** 로 스크립트 재생성. '
        '최신 스크립트는 devicectl stdout 을 버리고 hardware UDID 만 추출합니다.',
      );
    }

    if (failureLogLooksLikeInstallSkippedAfterPreserveBackup(joined)) {
      job.appendLine(
        '▌ **빌드 성공 · 설치 미완료** — 번들 검증까지 통과했는데 devicectl 설치가 '
        '끝나지 않았어요. 흔한 원인: (1) `devicectl device copy` 백업이 큰 앱 데이터에서 '
        '무한 대기 (구 스크립트), (2) Frameworks resign 의 `codesign | awk` 가 pipefail 로 '
        '조용히 종료.',
      );
      job.appendLine(
        '▌ 해결: iPhone 탭 **「Terminal에서 빌드」** 로 스크립트 재생성 후 재시도. '
        '최신 빌드는 백업 120초 제한 + 진행 로그 + pipefail-safe install 입니다.',
      );
    }

    if (failureLogLooksLikeBuiltBundleQuoteArtifactMismatch(joined)) {
      job.appendLine(
        '▌ **빌드 번들 ID 검증 오탐 (쉘 따옴표)** — `.app` 은 올바른 번들 ID 로 '
        '빌드됐는데, external Terminal 스크립트가 target 변수에 **따옴표 문자**를 '
        '남겨 `com.foo` ≠ `\'com.foo\'` 로 비교해 설치를 중단했어요.',
      );
      job.appendLine(
        '▌ 해결: iPhone 탭 **「Terminal에서 빌드」** 로 스크립트 재생성. '
        '최신 빌드는 따옴표 아티팩트를 자동 제거하고 pbxproj 정렬도 포함합니다.',
      );
    }

    if (failureLogLooksLikeBuiltBundleMismatch(joined)) {
      job.appendLine(
        '▌ **빌드된 .app 번들 ID 불일치** — Runner 타깃의 Release / Debug / Profile '
        '구성 중 하나가 다른 번들 ID 로 남아 있어요. (예: Profile·Debug 는 정렬됐는데 '
        'Release 만 베이스 번들 ID 그대로)',
      );
      job.appendLine(
        '▌ 해결: iPhone 탭에서 **「Terminal에서 빌드」** 를 다시 눌러 스크립트를 '
        '재생성하세요. 최신 정렬 블록은 **모든 메인 구성**을 스윕해 자동 패치합니다.',
      );
    }

    if (failureLogLooksLikeUnsafePathLegacyGuard(joined)) {
      job.appendLine(
        '▌ **공백·쉼표 경로 가드 (구버전 스크립트)** — 캐시된 옛 스크립트는 미러 '
        '자동 생성이 없어 즉시 중단해요. 최신 빌드는 `~/Library/Caches/dev.rogan.deletefix/mirrors/` '
        '아래에 symlink 미러를 자동으로 만들고 그 경로로 `cd` 합니다.',
      );
      job.appendLine(
        '▌ 해결: iPhone 탭에서 **「Terminal에서 빌드」** 를 다시 눌러 스크립트를 '
        '재생성하세요. 새 스크립트는 같은 프로젝트에서 다시 막히지 않습니다.',
      );
    }

    if (successLogLooksLikeMacTabHijackedToIos(joined)) {
      job.appendLine(
        '▌ **Mac 탭 → iPhone 설치 (정상 동작)** — 이 프로젝트는 VPN / Network '
        'Extension 으로 macOS `.app` 실행이 불가능합니다. Delete Fix 가 자동으로 '
        '`generic/platform=iOS` 로 빌드해 **연결된 iPhone 에 설치** 했어요.',
      );
      job.appendLine(
        '▌ iPhone 홈 화면 / App Library 에서 빌드한 앱을 확인하세요. '
        'Mac 에 `.app` 이 필요한 게 아니라면 이 결과가 의도한 동작입니다.',
      );
    }

    if (successLogLooksLikeIosInstallAndLaunchSucceeded(joined)) {
      job.appendLine(
        '▌ **설치·실행 호출 성공** — 이 로그는 `xcodebuild` / `devicectl install` / '
        '`devicectl process launch` 까지 통과한 상태입니다.',
      );
      job.appendLine(
        '▌ 체감상 무반응이면 iPhone 홈 화면 / App Library 에서 앱을 직접 열어 확인하세요. '
        '바로 꺼지면 빌드 실패가 아니라 앱 런타임(권한/초기화) 이슈 가능성이 큽니다.',
      );
    }

    if (failureLogLooksLikeZshAndroidRecipePasteFailure(joined) ||
        (job.title.contains('Android APK') &&
            joined.contains('zsh: no matches found'))) {
      job.appendLine(
        '▌ **zsh 붙여넣기 오류** — `Delete Fix Android (카톡용)` 경로의 **(괄호)** '
        '때문에 긴 레시피를 통째로 붙이면 zsh가 깨질 수 있어요.',
      );
      job.appendLine(
        '▌ 해결: Android 탭에서 **카톡용 APK 만들기**를 다시 누르거나, '
        '「터미널 명령 복사」로 **exec bash … 한 줄만** Terminal에 붙여넣으세요. '
        '수동 `mkdir`/`echo` 블록은 쓰지 마세요.',
      );
    }

    if (failureLogLooksLikeCocoaPodsMissingOnHost(joined)) {
      _appendCocoaPodsMissingKoreanGuidance(job);
      attachCocoaPodsMissingActions(job);
    }

    if (failureLogLooksLikeShellEnvBashMissing(joined)) {
      _appendShellEnvBashMissingGuidance(job);
      attachCocoaPodsMissingActions(job);
    }

    if (failureLogLooksLikeBundleIdPatchNoMatch(joined)) {
      _appendBundleIdPatchNoMatchGuidance(job);
    }

    if (failureLogLooksLikeReceiveSharingIntentExtensionPlugin(joined)) {
      job.appendLine('');
      for (final String line
          in ReceiveSharingIntentExtensionFix.koreanGuidanceLines) {
        job.appendLine(line);
      }
    }

    if (failureLogLooksLikeIosSwiftSdkApiMismatch(joined)) {
      _appendIosSwiftSdkMismatchGuidance(job, joined);
    }

    if (failureLogLooksLikeSwiftCannotFindInScope(joined)) {
      _appendSwiftMissingSymbolGuidance(job, joined);
      attachSwiftMissingSymbolActions(job, joined);
    }

    if (failureLogLooksLikeSwiftXcodebuildProjectSourceError(joined)) {
      _appendSwiftProjectSourceCompileGuidance(job, joined);
    }

    if (failureLogLooksLikeXcodeConcurrentBuilds(joined)) {
      _appendXcodeConcurrentBuildGuidance(job);
      attachXcodeConcurrentBuildActions(job);
    }

    if (failureLogLooksLikeStaleProvisioningProfileFile(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix 자동 분석 (stale provisioning profile) ───');
      job.appendLine(
        '▌ 원인: Xcode 프로젝트가 삭제된 `.mobileprovision` 파일 경로를 '
        '그대로 가리키고 있어요 (수동 서명 잔재).',
      );
      job.appendLine(
        '▌ 자동: Delete Fix가 `project.pbxproj`에서 해당 경로를 제거하고 '
        'Automatic signing으로 되돌린 뒤 빌드를 한 번 더 시도합니다.',
      );
      job.appendLine(
        '▌ 반복되면 iPhone 탭에서 「Terminal에서 빌드」로 스크립트를 '
        '다시 생성하세요 (최신 self-heal 포함).',
      );
    }

    if (failureLogLooksLikeIosEntitlementProvisioningMismatch(joined)) {
      final bool isPla = failureLogLooksLikePlaUpdateRequired(joined);
      final bool isHomeKit = failureLogLooksLikeHomeKitProvisioningMismatch(
        joined,
      );
      final bool isTimeSensitive =
          failureLogLooksLikeTimeSensitiveProvisioningMismatch(joined);
      final String? projectRoot = inferProjectRootFromJobLogLines(job.log);

      // ── PLA-blocked: show visual step-by-step guide card ──────────────
      if (isPla || isHomeKit || isTimeSensitive) {
        final List<String> missingCaps = <String>[
          if (isHomeKit) 'HomeKit(조명 연동)',
          if (isTimeSensitive) 'Time Sensitive(집중모드 돌파 알람)',
        ];
        final String capsStr = missingCaps.isEmpty
            ? 'HomeKit · Time Sensitive'
            : missingCaps.join(' · ');

        job.appendLine('');
        job.appendLine('▌ ─── Delete Fix · PLA 동의 필요 (자동 감지) ───');
        job.appendLine('▌ $capsStr entitlement 을 임시 제거하고 재빌드하면 됩니다.');
        job.appendLine('▌ PLA 동의 후에는 다시 .entitlements 파일 주석을 풀어 주세요.');

        job.setFailureGuide(
          FailureGuide(
            emoji: '🔐',
            headline: '빌드가 막혔어요! Apple 계약서(PLA) 동의가 필요해요',
            subheadline: '아래 순서대로 하면 바로 해결돼요 — 어렵지 않아요! 😊',
            steps: <FailureGuideStep>[
              FailureGuideStep(
                number: 1,
                emoji: '🌐',
                title: 'Safari(사파리)로 Apple 개발자 사이트를 열어요',
                body:
                    'developer.apple.com 에 접속해서 내 계정(Account)으로 로그인해요.\n'
                    '화면 상단에 파란색 "Program License Agreement" 배너가 보일 거예요.',
                actionLabel: 'Apple 개발자 사이트 열기 →',
                actionTag: 'guide_pla_open_devsite',
                actionRun: () => Process.run('open', <String>[
                  'https://developer.apple.com/account',
                ]),
              ),
              FailureGuideStep(
                number: 2,
                emoji: '✍️',
                title: '"동의(Agree)" 파란 버튼을 눌러요',
                body:
                    '"Review" 또는 "Agree to the Program License Agreement" 버튼을 눌러요.\n'
                    '체크박스에 체크하고 → Submit(제출)을 누르면 끝이에요!',
              ),
              FailureGuideStep(
                number: 3,
                emoji: '🔁',
                title: 'Delete Fix로 돌아와서 다시 빌드해요',
                body:
                    'iPhone 탭 → 「Terminal에서 빌드」를 다시 눌러요.\n'
                    'Delete Fix가 새 프로파일을 자동으로 받아와서 빌드해 줘요!',
                actionLabel: projectRoot != null
                    ? 'Xcode 열기 (Signing 확인)'
                    : null,
                actionTag: 'guide_pla_open_xcode',
                actionRun: projectRoot != null
                    ? () async {
                        final String ws = '$projectRoot/ios/Runner.xcworkspace';
                        if (await File(ws).exists()) {
                          await Process.run('open', <String>[ws]);
                        } else {
                          final List<String> xcp = <String>[];
                          try {
                            final ProcessResult r =
                                await Process.run('find', <String>[
                                  projectRoot,
                                  '-maxdepth',
                                  '2',
                                  '-name',
                                  '*.xcodeproj',
                                  '-not',
                                  '-path',
                                  '*/Pods/*',
                                ]);
                            xcp.addAll(
                              (r.stdout as String)
                                  .split('\n')
                                  .where((String s) => s.isNotEmpty),
                            );
                          } catch (_) {}
                          if (xcp.isNotEmpty) {
                            await Process.run('open', <String>[xcp.first]);
                          }
                        }
                      }
                    : null,
              ),
            ],
            noteAfter:
                'Delete Fix가 $capsStr entitlement 를 임시로 제거해뒀어요.\n'
                'PLA 동의 후 재빌드하면 새 프로파일이 자동 생성되고, 그 다음에 .entitlements 파일의 주석을 풀면 기능이 다시 활성화돼요.',
          ),
        );

        job.setFailureActions(<JobAction>[
          JobAction(
            label: '🌐 PLA 동의 (Apple 사이트)',
            tag: 'open_pla_agreement',
            run: () async {
              await Process.run('open', <String>[
                'https://developer.apple.com/account',
              ]);
            },
          ),
          JobAction(
            label: 'Developer Identifiers',
            tag: 'open_dev_identifiers',
            run: () async {
              await Process.run('open', <String>[
                'https://developer.apple.com/account/resources/identifiers/list',
              ]);
            },
          ),
          ...job.failureActions,
        ]);
      } else {
        // ── Generic entitlement hint (web-browser, App Groups, etc.) ──────
        job.appendLine('');
        for (final String line
            in IosEntitlementProvisioningFix.koreanManualGuidanceLines) {
          job.appendLine(line);
        }
        job.setFailureActions(<JobAction>[
          JobAction(
            label: 'Xcode 열기 (Signing)',
            tag: 'open_xcode_signing',
            run: () async {
              if (projectRoot == null) return;
              final String ws = '$projectRoot/ios/Runner.xcworkspace';
              await Process.run('open', <String>[ws]);
            },
          ),
          JobAction(
            label: 'Developer Identifiers',
            tag: 'open_dev_identifiers',
            run: () async {
              await Process.run('open', <String>[
                'https://developer.apple.com/account/resources/identifiers/list',
              ]);
            },
          ),
          ...job.failureActions,
        ]);
      }
    }

    if (failureLogLooksLikeWidgetBundleIdMisalignedAsMain(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix 자동 분석 (확장 번들 ID 오정렬) ───');
      job.appendLine(
        '▌ 원인: 메인 앱 대신 appex/위젯 번들 ID(예: IsleDeviceActivityMonitor)로 '
        'Runner가 맞춰졌어요.',
      );
      job.appendLine(
        '▌ 해결: Delete Fix 최신 빌드는 메인 앱 번들만 정렬합니다. '
        '앱에서 같은 프로젝트 「Terminal에서 빌드」를 다시 눌러 '
        '스크립트를 새로 만든 뒤 실행하세요.',
      );
    }

    if (failureLogLooksLikeFlutterStartupLock(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix · flutter startup lock ───');
      job.appendLine(
        '▌ 다른 터미널/앱에서 flutter 가 동시에 돌고 있어요. '
        '끝날 때까지 기다리거나, Delete Fix 최신 스크립트는 lock 해제를 기다립니다.',
      );
    }

    if (failureLogLooksLikeIosNativeAssetsObjectiveCMissing(joined)) {
      job.appendLine('');
      job.appendLine(
        '▌ ─── Delete Fix 자동 분석 (iOS native assets / objective_c) ───',
      );
      job.appendLine(
        '▌ 원인: 꼬인 `build/` 캐시 — manifest 는 objective_c 를 요구하는데 '
        '`build/native_assets/ios` 가 비어 있어요 (코드 버그가 아니라 캐시 문제).',
      );
      job.appendLine(
        '▌ 자동: flutter clean + build/ 전체 삭제(Deep Clean) 후 재빌드. '
        '「Terminal에서 빌드」로 스크립트를 새로 만들면 사전 Deep Clean 도 포함됩니다.',
      );
    }

    if (failureLogLooksLikeIosExtensionBundleIdInstallConflict(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix 자동 분석 (확장 번들 설치 충돌) ───');
      job.appendLine(
        '▌ 원인: iPhone에 이미 설치된 **확장(appex)** 번들 ID와 같은 ID로 '
        '메인 앱을 설치하려 해서 실패했어요.',
      );
      job.appendLine(
        '▌ 자동: 충돌 번들을 devicectl로 제거한 뒤 재설치를 시도합니다. '
        '스크립트가 옛날이면 「Terminal에서 빌드」로 다시 생성하세요.',
      );
    }

    if (failureLogLooksLikeXcodeRunnerDependencyCycle(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix 자동 분석 (Xcode Runner cycle) ───');
      job.appendLine(
        '▌ 원인: Runner 타깃 Build Phases에서 `Thin Binary` · '
        '`[CP] Embed Pods Frameworks` · `[CP] Copy Pods Resources` · '
        '확장(appex) 복사 단계가 서로 순환 참조를 만들었어요.',
      );
      job.appendLine(
        '▌ 자동: Delete Fix가 Runner의 phase 순서를 정렬합니다 '
        '(Thin Binary 맨 아래 + 확장 임베드 단계는 Pods 단계 뒤).',
      );
      job.appendLine(
        '▌ 같은 작업에서 자동 재시도를 한 번 수행합니다. '
        '반복되면 iPhone 탭에서 같은 앱 「Terminal에서 빌드」를 다시 눌러 '
        '새 스크립트를 생성하세요.',
      );
    }

    if (failureLogLooksLikeIosPodMinDeploymentFailure(joined)) {
      _appendKoreanPodMinDeploymentGuidance(job, joined);
      _attachPodMinDeploymentActions(job, joined);
    }

    if (looksLikeMissingIosXcodePlatform(joined)) {
      _appendKoreanGuidance(job, joined);
      attachIfMissingIosPlatform(job);
      unawaited(_tryAutoDownloadIosPlatform(job));
    }

    if (failureLogLooksLikeDuplicateInfoPlistOutputs(joined)) {
      _appendDuplicateInfoPlistGuidance(job);
      attachDuplicateInfoPlistActions(job);
    }

    if (failureLogLooksLikeIosDeviceInstallCodeSignature(joined)) {
      job.appendLine(
        '▌ Delete Fix self-heal: **Terminal에서 빌드**를 다시 실행하면 '
        '설치 전 Frameworks resign + 서명 실패 시 build/ios 재빌드를 자동 시도합니다.',
      );
      if (joined.contains('objective_c.framework')) {
        job.appendLine(
          '▌ `objective_c.framework` 서명 오류 — native assets가 있어도 '
          '서명이 꼬이면 ledger Deep Clean 잠금을 풀고 iphoneos만 다시 빌드합니다.',
        );
      }
      _appendIosInstallSignatureGuidance(job, joined);
      _attachIosInstallSignatureActions(job);
    }

    if (failureLogLooksLikeIosAppexDuplicateBundleId(joined)) {
      job.appendLine('');
      job.appendLine(
        '▌ ─── appex 번들 ID 중복 (DuplicateIdentifier · MIInstaller 57) ───',
      );
      job.appendLine(
        '▌ Share Extension·Safari Content Blocker 등 **확장 타깃**이 '
        '메인 앱과 **같은** PRODUCT_BUNDLE_IDENTIFIER 를 쓰면 installd가 설치를 거절합니다.',
      );
      job.appendLine(
        '▌ Delete Fix self-heal: project.pbxproj 에서 각 확장을 '
        '`메인앱ID.확장폴더명`(예: com.isle.app.isle.dev.IsleShareExtension) 으로 '
        '자동 분리한 뒤 **재빌드·재설치**합니다.',
      );
      job.appendLine(
        '▌ iPhone 탭 → **Terminal에서 빌드** 로 스크립트를 최신으로 받은 뒤 다시 실행하세요 '
        '(빌드 전 자동 패치 + 실패 시 autofix 재시도).',
      );
    }

    if (failureLogLooksLikeIosAppDataWipeRisk(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── iPhone 앱 데이터·설정 보존 (Data Survival) ───');
      job.appendLine(
        '▌ **같은 번들 ID**로 덮어쓰기 설치하면 Hive·설정은 유지됩니다. '
        '홈 화면에서 앱을 **삭제**한 뒤 설치하거나, 번들 ID가 바뀌면 데이터가 초기화됩니다.',
      );
      job.appendLine(
        '▌ Delete Fix: `flutter install` 은 기본 **비활성화** (삭제 후 재설치 방지). '
        '설정 → 「재설치 시 앱 데이터 보존」이 켜져 있으면 devicectl 설치 전·후 자동 백업/복원합니다.',
      );
      job.appendLine(
        '▌ Isle: iPhone은 설정 → 데이터 백업 → **iCloud Drive 폴더** 지정 권장. '
        '앱 로그에 `Checkpoint restore` / `fresh install → restore` 가 매번 보이면 잘못된 복원 경로입니다.',
      );
      job.appendLine(
        '▌ 개발 중: 앱 아이콘 길게 눌러 삭제하지 말고 **Terminal에서 빌드** 또는 Xcode Run(덮어쓰기)만 사용하세요.',
      );
      if (failureLogLooksLikeFalseInstalledBuildPollution(joined)) {
        job.appendLine(
          '▌ **원인(자동 진단)**: 설치 버전 조회가 devicectl 표 출력을 잘못 읽어 '
          '**불필요한 제거·재설치**가 돌았을 수 있어요. 최신 Delete Fix는 JSON만 읽고 '
          '백업 없으면 강제 삭제를 **하지 않습니다**.',
        );
        job.appendLine('▌ iPhone 탭 → **Terminal에서 빌드** 로 스크립트 재생성 후 다시 설치하세요.');
      }
    }

    if (failureLogLooksLikeEmbeddedBinaryBundlePrefix(joined)) {
      _appendEmbeddedBinaryFamilyGuidance(job);
    }

    if (failureLogLooksLikeStuckDeviceInstallAfterBuild(joined) ||
        failureLogLooksLikeInstallFailedAfterBuildSucceeded(joined) ||
        (joined.contains('devicectl') &&
            joined.contains('시간 초과') &&
            joined.contains('Runner.app'))) {
      _appendIosInstallStuckGuidance(job);
    }

    if (failureLogLooksLikeInstallFailedAfterBuildSucceeded(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix 자동 분석 (빌드 성공 · 설치 타임아웃) ───');
      job.appendLine(
        '▌ 이전 **빠른 업그레이드 설치**(10초대) 기록 때문에 설치 제한이 '
        '90초로 줄었을 수 있어요. 최신 Delete Fix는 **최소 180~300초**로 '
        '자동 보정합니다.',
      );
      job.appendLine(
        '▌ iPhone 탭 → **「Terminal에서 빌드」** 로 스크립트를 재생성한 뒤 '
        '다시 시도하세요. devicectl 무진행 시 **ios-deploy** 로 자동 전환됩니다.',
      );
    }

    if (failureLogLooksLikeXcodebuildDeviceBusyConnecting(joined)) {
      _appendNativeIosDeviceBlueprintGuidance(job);
      job.appendLine(
        '▌ **원인**: xcodebuild가 실기기 페어링(`Device is busy`)을 기다리다 멈췄어요.',
      );
      job.appendLine(
        '▌ **해결**: Delete Fix 네이티브 스크립트는 `generic/platform=iOS` 빌드 후 '
        'devicectl로 **분리 설치**합니다 — 스크립트 재생성 후 재시도.',
      );
    }

    if (failureLogLooksLikeUntrustedDeveloperOnDevice(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Untrusted Developer (폰에서 개발자 신뢰 필요) ───');
      job.appendLine(
        '▌ iPhone → 설정 → 일반 → VPN 및 기기 관리 → '
        '개발자 앱 → **신뢰** 후 다시 설치·실행하세요.',
      );
    }

    if (failureLogLooksLikeNativeEntitlementProvisioningBlock(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── 엔타이틀먼트 · 프로비저닝 (빠른 테스트) ───');
      job.appendLine(
        '▌ HealthKit/HomeKit 등이 개발 인증서에 없으면 '
        '`*-Test.entitlements` (최소)로 `project.yml` 의 '
        '`CODE_SIGN_ENTITLEMENTS` 를 바꾼 뒤 xcodegen → 빌드하세요.',
      );
      job.appendLine(
        '▌ Delete Fix가 일부 엔타이틀먼트는 빌드 전 자동 제거합니다 — '
        '그래도 실패하면 Test entitlements 파일을 쓰세요.',
      );
    }

    if (failureLogLooksLikeNativeXcodegenProject(joined) &&
        joined.contains('네이티브 Xcode Terminal')) {
      _appendNativeIosDeviceBlueprintGuidance(job);
    }

    if (failureLogLooksLikePhoneLockedAtLaunch(joined)) {
      _appendPhoneLockedLaunchGuidance(job, joined);
    }
    if (failureLogLooksLikeIosLaunchImmediateExitAfterSuccess(joined)) {
      _appendIosLaunchImmediateExitGuidance(job, joined);
    }

    if (failureLogLooksLikeIphoneTabBlockedNoIosTarget(joined)) {
      job.appendLine('');
      job.appendLine('▌ iPhone 탭 차단 — 이 폴더에는 iOS 앱이 없어요');
      job.appendLine(
        '▌ Mac 전용 프로젝트는 **Mac 탭 → Terminal에서 Mac 빌드** 를 쓰세요. '
        'iPhone에 Mac `.app` 을 넣을 수 없습니다.',
      );
    }

    if (failureLogLooksLikeMacTabBuiltIosDespiteSiblingMacProject(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Mac 탭이 iOS 앱만 빌드함 (VeliMac 등 Mac 타깃 무시) ───');
      job.appendLine(
        '▌ 같은 폴더에 **VeliMac.xcodeproj** 같은 macOS 전용 프로젝트가 있는데, '
        '워크스페이스(`Blocker_Xcode`)만 열려 **iPhone용 Veli** 가 빌드됐어요.',
      );
      job.appendLine(
        '▌ **재빌드:** Delete Fix 최신 버전 → Mac 탭 「Mac 빌드 (Terminal)」 '
        '— 스크립트가 `VeliMac.xcodeproj` + `platform=macOS` 를 씁니다.',
      );
      job.appendLine(
        '▌ Mac 탭 앱 목록에 안 보이면 **전체 스캔** 후 '
        '`build/.../Release/VeliMac.app` 경로가 잡혔는지 확인하세요.',
      );
    }

    if (failureLogLooksLikeIosCoredeviceTunnelOrInventoryFailure(joined) ||
        failureLogLooksLikeFlutterInstallNoMatchingIosDevice(joined)) {
      _appendIosCoredeviceTunnelJobGuidance(job);
      _attachIosCoredeviceTunnelRecoveryActions(job);
    }

    if (failureLogLooksLikeParallelIosRebuildJobs(joined)) {
      job.appendLine(
        '▌ **다른 재설치가 동시에 돌고 있었어요.** 한 프로젝트씩 하면 '
        'Mac 컴파일·폰 설치가 훨씬 빨라집니다.',
      );
    }

    if (failureLogLooksLikeFlutterIosProjectRootIsAppBundle(joined)) {
      _appendFlutterIosWrongAppBundleRootGuidance(job, joined);
      attachFlutterIosWrongAppBundleRoot(
        job,
        badRoot: inferProjectRootFromJobLogLines(job.log) ?? '',
      );
    }

    if (failureLogLooksLikeImproperlyFormattedDefineFlag(joined)) {
      if (joined.contains('term_build_') ||
          joined.contains('external Terminal')) {
        job.appendLine(
          '▌ **외부 Terminal** 빌드 — 경로 공백·쉼표. Delete Fix 최신으로 '
          '「Terminal에서 빌드」를 **다시** 눌러 미러 스크립트를 받으세요.',
        );
      }
      _appendImproperDefineFlagPathGuidance(job, joined);
      _attachImproperDefineFlagPathActions(job);
    }

    if (failureLogLooksLikeXcodeBuildDatabaseLocked(joined)) {
      _appendXcodeBuildDbLockedGuidance(job);
      _attachXcodeBuildDbLockedActions(job);
    }

    if (failureLogLooksLikeIosInstallBundleIdMismatch(joined)) {
      job.appendLine('');
      job.appendLine('▌ ─── Delete Fix 자동 복구 · 캐시 앱 번들 ID 불일치 ───');
      job.appendLine(
        '▌ install-only가 대상과 다른 CFBundleIdentifier의 .app을 선택했어요. '
        '이 실행은 설치를 중단했고, 자동 재시도가 켜져 있으면 앱 내 Xcode 전체 '
        '빌드·설치를 한 번 실행합니다.',
      );
      job.appendLine(
        '▌ 이 원인은 기존 Unknown build action YES 안내와 다릅니다. '
        'Terminal 전체 로그를 복사해 붙일 필요가 없습니다.',
      );
    }

    if (failureLogLooksLikeXcodebuildUnknownBuildActionYes(joined) &&
        !failureLogLooksLikeIosInstallBundleIdMismatch(joined)) {
      job.appendLine('');
      job.appendLine(
        '▌ ─── Delete Fix · xcodebuild `Unknown build action YES` ───',
      );
      job.appendLine(
        '▌ Debug fast-path 가 `-parallelizeTargets YES` 를 넘겨 Xcode가 '
        '`YES` 를 build action 으로 오해했어요 (exit 65).',
      );
      job.appendLine(
        '▌ **해결**: Delete Fix 최신 빌드 후 iPhone 탭 **「Terminal에서 빌드」** — '
        '캐시 스크립트도 런타임 self-heal로 YES 를 제거합니다. '
        '`version.json` 프로젝트는 **rebuild.sh native-ios-device** 로 자동 전환됩니다.',
      );
    }

    _appendProjectInstallScriptGuidance(job, joined);
    if (!failureLogLooksLikeProjectInstallBlockedByDirtySource(joined)) {
      _attachProjectInstallScriptActions(job, joined);
    }

    if (failureLogLooksLikeTerminalIosReleaseBuildFailed(joined) ||
        failureLogLooksLikeTerminalBuildExitedBeforeFlutterBuild(joined)) {
      _appendProfileDevFastPathGuidance(job, joined);
      _attachProfileDevFastPathActions(job, joined);
    }

    if (failureLogLikelyShowsDiskPressureFailure(joined)) {
      _appendDiskFullGuidance(job, joined);
      _attachDiskFullActions(job);
      unawaited(
        MacDiskSpaceRecovery.appendStorageContextReport(
          job.appendLine,
          deviceId: inferDeviceIdFromJobLogLines(job.log),
        ),
      );
    }

    if (failureLogLooksLikeSelfBuildMinimalPath(joined) &&
        job.title.contains('Delete Fix')) {
      _appendSelfBuildMinimalPathGuidance(job);
      _attachSelfBuildCompileActions(job);
    }

    if (failureLogLooksLikeFlutterDartCompileError(joined) &&
        job.title.contains('Delete Fix')) {
      _appendSelfBuildCompileGuidance(job);
      _attachSelfBuildCompileActions(job);
    }

    if (job.title.contains('배포 대기열')) {
      _appendDeployQueueGuidance(job, joined);
    }

    if (failureLogLooksLikeFlutterVersionMismatch(joined)) {
      _appendFlutterVersionMismatchGuidance(job);
    }

    if (failureLogLooksLikeScrollRestoreBoolDoubleCast(joined)) {
      _appendScrollRestoreCastGuidance(job);
      _attachScrollRestoreCastActions(job);
    }

    if (_jobLooksLikeInterruptedByMacKill(job)) {
      _appendIosRebuildKillGuidance(job);
    }

    final String? crashProject = inferProjectRootFromJobLogLines(job.log);
    if (failureLogLooksLikeCommaPathIosProject(crashProject)) {
      job.appendLine('');
      job.appendLine('▌ ─── 쉼표 경로 프로젝트 ───');
      job.appendLine(
        '▌ `$crashProject` — Xcode define·미러 rsync 중 Delete Fix가 '
        '꺼질 수 있어요. **Isle 앱 소스는 자동 수정하지 않습니다.**',
      );
      job.appendLine(
        '▌ 크래시 시트 → 「자동 완화 적용」 또는 재설치 전 로그의 '
        '「프로젝트 크래시 면역 분석」을 확인하세요.',
      );
    }

    if (failureLogLooksLikeDoubledSiblingBundleSuffix(joined) ||
        failureLogLooksLikeSiblingBundlePlanLogBug(joined)) {
      _appendSiblingBundleGuidance(job);
    }

    if (job.title == '재설치') {
      job.appendLine(
        '▌ Delete Fix가 반복해서 죽거나 재설치만 꼬일 때: iPhone 탭에서 해당 앱 '
        '카드 → 「터미널용 빌드·설치 명령 복사」로 같은 흐름을 Terminal에서 '
        '따로 실행할 수 있어요 (Inspector의 「터미널 명령 복사」도 동일).',
      );
    }

    // Keep diagnosis available even when automatic recovery windows are disabled.
    DeveloperProblemGuide.attachToJob(job, joined);

    // Signing failures require a concrete human action that is easy to miss
    // while a build drawer is in the background. Send one actionable macOS
    // notification; the job log remains the permission-denied fallback.
    unawaited(SigningFailureNotification.notifyIfNeeded(job));

    // Generalised auto-fix registry — runs *after* the human-readable
    // guidance is appended, so the user always sees both the explanation
    // (above) and the auto-repair attempt (below) in chronological order.
    // Each pattern decides for itself whether to auto-retry the build.
    unawaited(_runAutoFixRegistry(job));

    unawaited(_maybeAutoOpenRecoveryUis(job, joined));
  }

  static Future<void> _runAutoFixRegistry(Job job) async {
    final String? projectRoot =
        job.canonicalProjectRoot ??
        job.retrySpec?.projectRoot ??
        inferProjectRootFromJobLogLines(job.log);
    final String? bundleId =
        _inferBundleIdFromJobLog(job.log) ?? job.retrySpec?.bundleId;
    final String? deviceId =
        inferDeviceIdFromJobLogLines(job.log) ?? job.retrySpec?.deviceId;
    final String joined = job.log.join('\n');

    if (projectRoot != null && DartCompileAutofix.isEligible(joined)) {
      try {
        final bool patched = await DartCompileAutofix.attemptRecovery(
          projectRoot: projectRoot,
          logText: joined,
          log: job.appendLine,
        );
        if (patched) {
          if (job.title.contains('Delete Fix')) {
            job.appendLine(
              '▌ ↻ 소스가 수정됐어요 — 「Delete Fix 자체 최신 빌드」 또는 '
              '아래 「전체 클린으로 자체 빌드 재시도」를 눌러 주세요.',
            );
          } else if (bundleId != null &&
              deviceId != null &&
              deviceId.trim().isNotEmpty) {
            job.appendLine('▌ ↻ 소스 수정됨 — 「재설치」 자동 재시도 …');
            final InstallerPipeline pipe = InstallerPipeline(
              deviceId: deviceId,
            );
            unawaited(
              pipe.rebuildAndInstall(
                projectRoot: projectRoot,
                bundleId: bundleId,
                launchAfter: true,
              ),
            );
          }
          return;
        }
      } catch (e, st) {
        job.appendLine('▌ ⚠ 자동 코딩 수리 예외 — 무시: $e');
        debugPrint('DartCompileAutofix: $e\n$st');
      }
    }

    Future<void> autoRetry() async {
      if (projectRoot != null &&
          (job.title == 'df-deploy 자동 우회' ||
              job.title == 'df-deploy 자동 재시도')) {
        final String? dfProject = findDfDeployProjectNameForRoot(projectRoot);
        final String home = Platform.environment['HOME'] ?? '';
        final String dfDeployBin = '$home/.local/bin/df-deploy';
        if (dfProject != null && File(dfDeployBin).existsSync()) {
          unawaited(
            launchDfDeployJob(
              title: 'df-deploy 자동 재시도',
              dfProject: dfProject,
              projectRoot: projectRoot,
              bundleId: bundleId,
              deviceId: deviceId,
              retrySpec: job.retrySpec,
              reasonLabel: '자동 수리 후 재시도',
            ),
          );
          return;
        }
      }
      if (projectRoot == null ||
          bundleId == null ||
          deviceId == null ||
          deviceId.trim().isEmpty) {
        job.appendLine(
          '▌ ⚠ 자동 재시도 불가: 로그에서 프로젝트 루트·bundleId·연결된 '
          'deviceId 를 확정하지 못했어요. 폰이 선택된 상태에서 「재설치」를 '
          '다시 눌러 주세요.',
        );
        return;
      }
      final InstallerPipeline pipe = InstallerPipeline(deviceId: deviceId);
      unawaited(
        pipe.rebuildAndInstall(
          projectRoot: projectRoot,
          bundleId: bundleId,
          launchAfter: true,
        ),
      );
    }

    try {
      await BuildAutoFixRegistry.tryAutoFix(job: job, autoRetry: autoRetry);
    } catch (e, st) {
      job.appendLine('▌ ⚠ 자동 수리 레지스트리 예외 — 무시하고 계속: $e');
      debugPrint('BuildAutoFixRegistry: $e\n$st');
    }
  }

  /// Pulls the iOS bundle identifier out of `flutter build` or `df-deploy` log lines.
  /// Returns null if not found.
  static String? _inferBundleIdFromJobLog(List<String> lines) {
    final RegExp buildingRe = RegExp(
      r'Building (?<id>[A-Za-z0-9._\-]+) for device',
    );
    final RegExp markerRe = RegExp(
      r'▌\s*번들:\s*(?<id>[A-Za-z0-9._\-]+)',
    );
    for (final String l in lines) {
      final RegExpMatch? m =
          buildingRe.firstMatch(l) ?? markerRe.firstMatch(l);
      if (m == null) continue;
      final String? id = m.namedGroup('id');
      if (id != null && id.contains('.')) return id;
    }
    return null;
  }

  static void _appendScrollRestoreCastGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (UI 스크롤 상태) ───');
    job.appendLine(
      '▌ 「실패 기록」 시트의 목록 스크롤 상태가 꼬이면 앱이 연속으로 멈출 수 '
      '있어요. Delete Fix가 시트를 닫고 상태를 초기화합니다.',
    );
    job.appendLine(
      '▌ iPhone 재설치 작업은 그대로 두고, 앱이 안정되면 같은 앱에서 '
      '「재설치」를 다시 눌러 주세요.',
    );
  }

  static bool _jobLooksLikeInterruptedByMacKill(Job job) {
    if (!job.title.contains('재설치')) return false;
    final String joined = job.log.join('\n');
    return joined.contains('강제로 종료') ||
        joined.contains('ios_rebuild_survival') ||
        (job.status == JobStatus.failed &&
            joined.contains('exit') &&
            joined.length < 80);
  }

  static void _appendSiblingBundleGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (별도 앱 · 번들 ID) ───');
    if (failureLogLooksLikeSiblingBundlePlanLogBug(job.log.join('\n'))) {
      job.appendLine(
        '▌ 옛 빌드 로그 표시 버그(`Instance of SiblingBundleIdPatchPlan`) — '
        '앱을 최신 빌드로 올린 뒤 재설치하세요.',
      );
    }
    if (failureLogLooksLikeDoubledSiblingBundleSuffix(job.log.join('\n'))) {
      job.appendLine(
        '▌ 접미사가 두 번 붙었을 수 있어요. 최신 Delete Fix는 **자동으로 한 번만** '
        '쓰도록 정리합니다.',
      );
    }
    job.appendLine('▌ 팁: 같은 앱에 덮어쓰려면 접미사 없이 설치하거나, 접미사는 `dfbeta` 처럼 짧게.');
  }

  static void _appendIosRebuildKillGuidance(Job job) {
    job.appendLine('');
    job.appendLine('▌ ─── Delete Fix 자동 분석 (재설치 중 앱 종료) ───');
    job.appendLine(
      '▌ Mac이 Xcode·Flutter 빌드 부하로 Delete Fix를 끈 것 같습니다. '
      '다른 앱을 줄이고, 앱을 다시 연 뒤 「재설치」를 한 번 더 누르세요.',
    );
    job.appendLine('▌ 로그: ~/Library/Logs/Delete Fix/active_job.log (자동 저장)');
  }

  static void _attachScrollRestoreCastActions(Job job) {
    job.setFailureActions(<JobAction>[
      JobAction(
        label: 'UI 스크롤 상태 초기화',
        tag: 'hint_scroll_storage_recovery',
        run: () async {
          await PageStorageScrollRecovery.recoverFromUncaught();
        },
      ),
      ...job.failureActions,
    ]);
  }

  /// Opens Xcode / workspace using `open` and (when needed) ⌘, via AppleScript.
  /// Respects [RecoveryPrefs.getAutoOpenRecoveryUis] (default on).
  static Future<void> _maybeAutoOpenRecoveryUis(Job job, String joined) async {
    if (!Platform.isMacOS) return;
    try {
      if (!await RecoveryPrefs.getAutoOpenRecoveryUis()) return;
    } catch (_) {
      return;
    }

    final bool podFail = failureLogLooksLikeIosPodMinDeploymentFailure(joined);
    final bool missingPlat = looksLikeMissingIosXcodePlatform(joined);
    final bool swiftSym = failureLogLooksLikeSwiftCannotFindInScope(joined);
    final bool swiftSdk = failureLogLooksLikeIosSwiftSdkApiMismatch(joined);
    final bool sigInstall = failureLogLooksLikeIosDeviceInstallCodeSignature(
      joined,
    );
    if (!podFail && !missingPlat && !swiftSym && !swiftSdk && !sigInstall) {
      return;
    }

    final String? root = inferProjectRootFromJobLogLines(job.log);

    if (swiftSdk || swiftSym) {
      job.appendLine(
        '▌ → 자동: Swift 컴파일 오류이므로 Xcode에서 Runner를 엽니다… '
        '(끄기: 더보기 → 복구 화면 자동 열기)',
      );
      if (root != null) {
        await FixShortcuts.openRunnerInXcode(root);
        if (swiftSdk) {
          final List<String> files = extractIosSwiftErrorFileNames(joined);
          job.appendLine(
            '▌ ✓ 열었어요 → ${files.isEmpty ? 'AppDelegate·Runner Swift' : files.join(', ')} '
            '에서 CMTime·AVAudio API를 확인하세요. '
            'Delete Fix 자동 패치 후 **다시 시도**를 눌러 보세요.',
          );
        } else {
          final String? sy = extractSwiftMissingSymbolName(joined);
          job.appendLine(
            '▌ ✓ 열었어요 → ${sy ?? '문제의 타입'} 를 정의한 .swift 의 Target Membership '
            '(Runner) 과 AppDelegate 의 import 를 확인하세요.',
          );
        }
      } else {
        await Process.run('open', <String>['-a', 'Xcode']);
        job.appendLine('▌ ✓ Xcode만 열었어요. 로그에 (cwd:)가 없어 프로젝트 경로를 못 찾았습니다.');
      }
    } else if (podFail) {
      job.appendLine('▌ → 자동: Xcode에서 Runner를 엽니다… (끄기: 더보기 → 복구 화면 자동 열기)');
      if (root != null) {
        await FixShortcuts.openRunnerInXcode(root);
        job.appendLine(
          '▌ ✓ 열었어요 → Runner 타깃 → General → Minimum Deployments 를 '
          'iOS ${extractRequiredIosDeploymentVersion(joined) ?? '15.0'} 이상으로 맞추세요.',
        );
      } else {
        await Process.run('open', <String>['-a', 'Xcode']);
        job.appendLine('▌ ✓ Xcode만 열었어요. 로그에 (cwd:)가 없어 프로젝트 경로를 못 찾았습니다.');
      }
    } else if (sigInstall) {
      job.appendLine(
        '▌ → 자동: 폰 설치·서명 오류이므로 Xcode에서 Runner를 엽니다… '
        '(Signing & Capabilities 확인 · 끄기: 더보기 → 복구 화면 자동 열기)',
      );
      if (root != null) {
        await FixShortcuts.openRunnerInXcode(root);
        job.appendLine(
          '▌ ✓ 열었어요 → Runner 타깃 → Signing & Capabilities 에서 Team / '
          'Automatically manage signing 을 확인하고, Product → Clean Build '
          'Folder 후 Delete Fix에서 다시 설치해 보세요.',
        );
      } else {
        await Process.run('open', <String>['-a', 'Xcode']);
        job.appendLine('▌ ✓ Xcode만 열었어요. 로그에 (cwd:)가 없어 프로젝트 경로를 못 찾았습니다.');
      }
    }

    if (missingPlat) {
      job.appendLine('▌ → 자동: Xcode를 켜고 설정(⌘,)을 엽니다… (손쉬운 사용 권한이 필요할 수 있어요)');
      await Process.run('open', <String>['-a', 'Xcode']);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await FixShortcuts.openXcodeSettingsViaKeyboardShortcut();
      job.appendLine(
        '▌ ✓ Platforms 탭에서 로그에 나온 iOS 버전을 설치하세요. '
        '⌘,가 안 먹으면 시스템 설정 → 손쉬운 사용 → Delete Fix 를 켜 주세요.',
      );
    }
  }

  static Future<String> _resolvePodBinForJob(Job job) async {
    final Map<String, String> env = Map<String, String>.from(
      Platform.environment,
    );
    final String? resolved = await IosCocoaPodsPrepare.resolvePodExecutable(
      env,
    );
    return resolved ?? '/opt/homebrew/bin/pod';
  }

  static Future<void> _runCocoaPodsAdminSymlinkFromJob(Job job) async {
    final String podBin = await _resolvePodBinForJob(job);
    job.appendLine('▌ 관리자 symlink 설치 시도…');
    final bool ok = await IosCocoaPodsAutoRepair.promptAdminSymlink(
      podBin,
      log: job.appendLine,
    );
    if (ok) {
      job.appendLine('▌ ✓ 완료 — iPhone 탭에서 「재설치」를 다시 누르세요.');
    }
  }

  static Future<void> _openTerminalCocoaPodsSymlinkFromJob(Job job) async {
    final String podBin = await _resolvePodBinForJob(job);
    job.appendLine('▌ 터미널에서 symlink 명령 실행…');
    await IosCocoaPodsAutoRepair.openTerminalSymlink(podBin);
  }
}
