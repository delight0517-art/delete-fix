import 'dart_missing_file_autofix.dart';
import 'failure_patterns.dart';

/// Classifies Terminal build log output for the job drawer and failure hints.
class TerminalBuildLogDiagnosis {
  const TerminalBuildLogDiagnosis({
    required this.kind,
    required this.headlineKo,
    required this.detailKo,
    this.playbookTag,
  });

  final TerminalBuildLogKind kind;
  final String headlineKo;
  final String detailKo;
  final String? playbookTag;
}

enum TerminalBuildLogKind {
  terminalScriptSed,
  terminalEarlyExit,
  iosInstallBundleIdMismatch,
  luxOrFlutterPath,
  commaPathDefineFlag,
  codeSigning,
  networkExtensionSigning,
  deviceConnectionWait,
  macIosPlatformMismatch,
  applePlaAgreement,
  diskSpaceLow,
  iosMissingBundleExecutable,
  provisioningTeam,
  cocoapods,
  xcodeBuild,
  swiftCompile,
  dartGoRouterContext,
  dartMissingImportFile,
  unknown,
}

TerminalBuildLogDiagnosis? diagnoseTerminalBuildLog(String logText) {
  if (logText.trim().isEmpty) return null;

  if (failureLogLooksLikeIosInstallBundleIdMismatch(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.iosInstallBundleIdMismatch,
      headlineKo: '설치 캐시의 앱 ID 불일치 · 전체 재빌드 복구',
      detailKo:
          'install-only가 대상과 다른 번들 ID의 캐시 앱을 선택했어요. '
          'Delete Fix는 이 경우 자동으로 Xcode 전체 빌드·설치를 한 번 다시 시도합니다. '
          '같은 로그를 복사해 붙일 필요는 없습니다.',
      playbookTag: 'ios_install_bundle_id_mismatch',
    );
  }

  if (failureLogLooksLikeIosProfileCertificateMismatch(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.codeSigning,
      headlineKo: '프로파일·개발 인증서 불일치',
      detailKo:
          '현재 인증서를 포함한 프로파일 갱신이 필요해요. '
          '「Apple 연결 확인」으로 기존 API 연결을 먼저 확인하고, '
          '연결이 정상이면 해당 인증 빌드 경로를 사용하세요. '
          '사용할 수 없다면 Xcode → Settings → Accounts에서 로그인하세요.',
      playbookTag: 'terminal_profile_certificate_mismatch',
    );
  }

  if (failureLogLooksLikeZshAndroidRecipePasteFailure(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.terminalEarlyExit,
      headlineKo: 'zsh 붙여넣기 오류 (Android APK 경로)',
      detailKo:
          '카톡용 폴더 경로의 (괄호) 때문에 긴 shell 레시피가 깨졌어요. '
          'Delete Fix가 여는 **exec bash … 한 줄**만 붙이거나, '
          'Android 탭에서 APK 빌드를 다시 시작하세요.',
      playbookTag: 'android_zsh_paste',
    );
  }

  if (failureLogLooksLikeMacTabBuiltIosDespiteSiblingMacProject(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.macIosPlatformMismatch,
      headlineKo: 'Mac 탭 · iOS만 빌드됨 (VeliMac 미사용)',
      detailKo:
          'umbrella 워크스페이스는 iOS(Veli)만 포함합니다. macOS 앱은 VeliMac.xcodeproj '
          '를 빌드해야 해요. Delete Fix 최신 Mac 탭 Terminal이 VeliMac을 자동 선택합니다.',
      playbookTag: 'mac_tab_sibling_mac_project',
    );
  }

  if (failureLogLooksLikeIosInstallSucceededLaunchLocked(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.terminalEarlyExit,
      headlineKo: '설치 완료 · 실행만 폰 잠금',
      detailKo:
          '빌드·devicectl 설치는 성공했어요. iPhone 화면을 켜고 잠금을 해제한 뒤 '
          '홈에서 앱을 탭하거나, Delete Fix iPhone 탭 「실행」을 누르세요. '
          '최신 Terminal 스크립트는 잠금 해제를 기다리며 최대 90초 재시도합니다.',
      playbookTag: 'ios_phone_locked_launch',
    );
  }

  if (successLogLooksLikeIosInstallAndLaunchSucceeded(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.xcodeBuild,
      headlineKo: '설치·실행은 성공 (체감상 무반응 가능)',
      detailKo:
          '이 로그는 xcodebuild, devicectl 설치, launch 호출까지 성공입니다. '
          '앱이 실행 직후 종료되면 홈 화면에서 잠깐 보였다가 사라질 수 있어요. '
          'iPhone에서 앱을 직접 열어 보고, 바로 꺼지면 Xcode Devices의 crash log를 확인하세요.',
      playbookTag: 'ios_install_launch_success_misread',
    );
  }

  if (failureLogLooksLikeBinWaitAfterBuildSucceeded(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.terminalEarlyExit,
      headlineKo: '빌드 성공 · 스크립트 /bin/wait 오류',
      detailKo:
          'Xcode는 **BUILD SUCCEEDED** 까지 끝냈어요. Delete Fix watchdog 가 '
          '존재하지 않는 `/bin/wait` 를 호출해 설치 단계가 건너뛰어졌습니다. '
          '앱을 재빌드한 뒤 「Terminal에서 빌드」로 스크립트를 새로 만드세요.',
      playbookTag: 'terminal_bin_wait_false_fail',
    );
  }

  if (failureLogLooksLikeInstallParseSigpipe141(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.terminalEarlyExit,
      headlineKo: '설치 성공 · 로그 파싱 SIGPIPE(141)',
      detailKo:
          'devicectl 설치는 완료됐지만 구 스크립트의 `grep|head` 파싱이 '
          '`set -euo pipefail`과 충돌해 141로 끝났습니다. '
          '「Terminal에서 빌드」로 스크립트를 다시 생성하세요.',
      playbookTag: 'terminal_install_parse_sigpipe_141',
    );
  }

  if (failureLogLooksLikeTerminalScriptSedBroken(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.terminalScriptSed,
      headlineKo: 'Terminal 스크립트 오류 (별도 앱 sed)',
      detailKo:
          'macOS sed 문법 오류로 빌드가 시작되기 전에 끝났어요. '
          'Delete Fix 최신 빌드는 Dart로 pbxproj를 패치합니다 — '
          '앱을 업데이트한 뒤 같은 작업을 다시 시도해 보세요.',
      playbookTag: 'terminal_sed_sibling',
    );
  }

  if (failureLogLooksLikeTerminalBuildExitedEarly(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.terminalEarlyExit,
      headlineKo: 'Terminal이 곧바로 종료됨',
      detailKo:
          'flutter build 가 보이기 전에 창이 닫혔어요. '
          '위 빨간 줄( sed / set -e / 권한 )을 먼저 확인하세요.',
      playbookTag: 'terminal_early_exit',
    );
  }

  if (failureLogLooksLikeImproperlyFormattedDefineFlag(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.commaPathDefineFlag,
      headlineKo: '경로 공백·쉼표 (define flag)',
      detailKo:
          '프로젝트 경로에 공백/쉼표가 있으면 Xcode가 define 플래그를 잘못 나눕니다. '
          'Delete Fix 최신 빌드는 Terminal에서도 **rsync 미러**를 먼저 적용합니다 — '
          '앱에서 「재설치」를 다시 시도하거나 Terminal 스크립트를 새로 열어 주세요.',
      playbookTag: 'terminal_comma_path',
    );
  }

  if (failureLogLooksLikeDartGoRouterContextExtension(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.dartGoRouterContext,
      headlineKo: 'Flutter 앱 · context.push (go_router)',
      detailKo:
          '`context.push` / `go` / `pop` 은 go_router 확장이에요. '
          'import 누락이거나 오버레이가 GoRouter 밖이면 실패합니다. '
          'Delete Fix가 import 추가 또는 Navigation 래퍼 교체를 시도할 수 있어요.',
      playbookTag: 'dart_go_router_context',
    );
  }

  if (failureLogLooksLikeDartMissingImportFile(logText)) {
    final String? missing = DartMissingFileAutofix.parseMissingRelativePath(
      logText,
    );
    return TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.dartMissingImportFile,
      headlineKo: 'Flutter 앱 · import 대상 파일 없음',
      detailKo:
          'Terminal·Delete Fix가 고칠 **설치 도구** 문제가 아니라, '
          '빌드하려는 **앱 소스**에 파일이 없어요.'
          '${missing != null ? ' 누락: `$missing`.' : ''} '
          'Delete Fix가 import 경로 수정 또는 임시 스텁을 시도할 수 있어요 — '
          '실제 로직은 Cursor에서 구현해야 합니다.',
      playbookTag: 'dart_missing_import_file',
    );
  }

  if (logText.contains('Swift Compiler Error')) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.swiftCompile,
      headlineKo: 'Swift 컴파일 오류 (소스 코드)',
      detailKo:
          'Runner 네이티브 코드의 API/문법 오류입니다. Delete Fix가 자동으로 고칠 수 '
          '없어요 — Xcode에서 해당 파일·줄을 수정한 뒤 다시 빌드하세요.',
      playbookTag: 'terminal_swift',
    );
  }

  if (failureLogLooksLikeXcodeDevelopmentTeamMissing(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.provisioningTeam,
      headlineKo: 'Development Team 미설정 (자동 수정 가능)',
      detailKo:
          'Delete Fix가 **project.pbxproj** 에 Team · Automatically manage signing · '
          '고유 번들 ID 를 넣을 수 있어요. iPhone/ Mac 탭에서 **Terminal에서 빌드**를 '
          '다시 누르면 자동 보정 후 재시도합니다. '
          'Xcode → Settings → Accounts 에 Apple ID 가 있어야 합니다.',
      playbookTag: 'xcode_signing_autofix',
    );
  }

  if (logText.contains('Development Team') &&
      logText.contains('Provisioning Profile')) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.provisioningTeam,
      headlineKo: '개발 팀·프로비저닝 미설정',
      detailKo:
          'Xcode → Runner → Signing & Capabilities → **Team** 선택 · '
          'Automatically manage signing 을 켜 주세요. '
          '번들 ID가 Apple Developer에 등록돼 있어야 합니다.',
      playbookTag: 'terminal_provisioning',
    );
  }

  if (failureLogLooksLikeShellEnvBashMissing(logText) ||
      (logText.contains('command not found') &&
          (logText.contains('flutter') || logText.contains('lux')))) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.luxOrFlutterPath,
      headlineKo: 'PATH / flutter·lux 명령 없음',
      detailKo:
          'Terminal PATH 에 flutter 또는 lux 가 없어요. '
          'Delete Fix → 터미널용 명령 복사 또는 Xcode Command Line Tools 를 확인하세요.',
      playbookTag: 'terminal_path',
    );
  }

  if (failureLogLooksLikeAdHocSigningConflictsWithEntitlements(logText) ||
      failureLogLooksLikeNetworkExtensionSigningFailure(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.networkExtensionSigning,
      headlineKo: 'Network Extension · VPN/DNS 서명',
      detailKo:
          'VPN·DNS Proxy 확장(VeilDNSProxy 등)은 **CODE_SIGN_IDENTITY=-** 임시 서명으로 '
          '빌드할 수 없습니다. Xcode에서 메인 앱·확장 타깃 모두 '
          'Signing & Capabilities → Team · Automatically manage signing. '
          '유료 Apple Developer Program 이 필요할 수 있습니다. '
          'Delete Fix 최신 빌드는 Terminal 스크립트에서 임시 서명을 자동으로 빼고 '
          'iOS destination 으로 교정합니다 — 「Mac 빌드 (Terminal)」을 다시 누르세요.',
      playbookTag: 'terminal_network_extension_signing',
    );
  }

  if (failureLogLooksLikeMacDestinationButIosSdk(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.macIosPlatformMismatch,
      headlineKo: '빌드 대상 불일치 (macOS 명령 · iOS SDK)',
      detailKo:
          '명령은 macOS destination 인데 컴파일은 iPhoneOS SDK 로 진행됐어요. '
          'iOS 전용(Veli·VPN)이면 Mac에서 `.app` 실행은 불가능합니다. '
          'Delete Fix 최신 빌드는 Mac 탭 Terminal도 `generic/platform=iOS` + '
          'USB iPhone 자동 설치로 교정합니다 — 「Mac 빌드 (Terminal)」을 다시 누르세요.',
      playbookTag: 'terminal_platform_mismatch',
    );
  }

  if (logText.contains('MissingBundleExecutable') ||
      logText.contains('missing or invalid CFBundleExecutable')) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.iosMissingBundleExecutable,
      headlineKo: 'iOS 앱/확장 Info.plist CFBundleExecutable 누락',
      detailKo:
          '로그에 적힌 .app 또는 .appex(PlugIns/*.appex)의 Info.plist에 '
          '`CFBundleExecutable` (`\$(EXECUTABLE_NAME)`) 키가 누락되었습니다.\n'
          '해당 타깃의 Info.plist에 CFBundleExecutable을 추가한 뒤 다시 빌드·설치하세요.',
      playbookTag: 'ios_missing_bundle_executable',
    );
  }

  if (logText.contains('용량 부족') ||
      logText.contains('shortfallGiB') ||
      logText.contains('No space left on device')) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.diskSpaceLow,
      headlineKo: 'Mac 디스크 여유 공간 부족',
      detailKo:
          'iOS 빌드 여유 공간 가드(약 33GB 필요)에 걸렸습니다.\n'
          'Delete Fix 상단의 용량 정리 또는 Xcode DerivedData / 빌드 캐시를 비운 뒤 다시 시도하세요.',
      playbookTag: 'disk_space_low',
    );
  }

  if (logText.contains('PLA Update available') ||
      logText.contains('Program License Agreement')) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.applePlaAgreement,
      headlineKo: 'Apple 개발자 약관(PLA) 동의 필요',
      detailKo:
          'Apple Developer Program License Agreement(PLA)가 업데이트되어 '
          '서명·프로비저닝 프로파일 갱신이 차단되었습니다.\n'
          '1) https://developer.apple.com/account 에 로그인\n'
          '2) 상단 안내의 최신 Program License Agreement 약관에 동의(Agree)\n'
          '3) 완료 후 Delete Fix에서 다시 설치를 실행하세요.',
      playbookTag: 'apple_pla_agreement',
    );
  }

  if (failureLogLooksLikeIosDeviceInstallCodeSignature(logText) ||
      logText.toLowerCase().contains('codesign') &&
          logText.toLowerCase().contains('failed')) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.codeSigning,
      headlineKo: '코드 서명 / 프로비저닝',
      detailKo: '별도 앱 번들 ID 는 Apple 개발자 포털·Xcode 서명 프로필에 등록되어 있어야 합니다.',
      playbookTag: 'terminal_signing',
    );
  }

  if (failureLogLooksLikeXcodebuildDeviceBusyConnecting(logText)) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.deviceConnectionWait,
      headlineKo: 'iPhone 연결 또는 빌드 대상 확인 필요',
      detailKo:
          'Xcode가 iPhone 연결을 기다렸거나 iOS 빌드 대상을 찾지 못했습니다. '
          '이 로그는 Apple 계정·코드 서명·프로비저닝 실패를 뜻하지 않습니다. '
          '선택된 iPhone의 연결·신뢰·잠금 상태와 빌드 대상을 확인한 뒤 다시 시도하세요.',
      playbookTag: 'terminal_device_connection_wait',
    );
  }

  if (failureLogLooksLikeCocoaPodsMissingOnHost(logText) ||
      logText.contains('pod install') && logText.contains('error')) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.cocoapods,
      headlineKo: 'CocoaPods / pod install',
      detailKo: 'ios 폴더에서 pod install 이 필요하거나 Podfile 오류일 수 있어요.',
      playbookTag: 'terminal_cocoapods',
    );
  }

  if (logText.contains('xcodebuild') &&
      (logText.contains('error:') || logText.contains('** BUILD FAILED **'))) {
    return const TerminalBuildLogDiagnosis(
      kind: TerminalBuildLogKind.xcodeBuild,
      headlineKo: 'Xcode 빌드 실패',
      detailKo: 'Terminal 로그에서 error: 줄을 찾아 Xcode에서 같은 타깃을 열어 확인하세요.',
      playbookTag: 'terminal_xcode',
    );
  }

  return const TerminalBuildLogDiagnosis(
    kind: TerminalBuildLogKind.unknown,
    headlineKo: 'Terminal 빌드 실패',
    detailKo: 'Terminal 창 전체 로그를 복사해 작업 로그·AI 프롬프트에 붙여 주세요.',
    playbookTag: 'terminal_unknown',
  );
}

/// Last non-empty line suitable for the purple status chip (trimmed).
String? terminalLogStatusLine(String logText) {
  final List<String> lines = logText
      .split('\n')
      .map((String s) => s.trim())
      .where((String s) => s.isNotEmpty)
      .toList();
  if (lines.isEmpty) return null;
  for (int i = lines.length - 1; i >= 0; i--) {
    final String line = lines[i];
    if (line.startsWith('▌')) continue;
    if (line == '[Process completed]') continue;
    if (line.length > 120) return '${line.substring(0, 117)}…';
    return line;
  }
  return lines.last;
}
