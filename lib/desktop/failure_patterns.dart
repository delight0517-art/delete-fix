/// Shared string matching for Xcode / Flutter failure logs (no Flutter UI).
library;

import 'dart:io';

import 'native_ios_build_speed_self_heal.dart';

/// A same-version candidate is a policy stop, not an installer failure.
/// Retrying another route cannot make this candidate newer.
bool failureLogLooksLikeIosCandidateAlreadyInstalled(String logText) {
  final String lower = logText.toLowerCase();
  return lower.contains('delete fix version guard') &&
      (lower.contains('같아 업데이트가 아님') ||
          lower.contains('candidate is not newer than the installed version'));
}

/// Device preparation timeouts require device readiness, not another install
/// route. Retrying the same phone through a different script only waits again.
bool failureLogLooksLikeIosDevicePreparationTimeout(String logText) {
  final String lower = logText.toLowerCase();
  return lower.contains('기기 준비 시간초과') ||
      lower.contains('device preparation timed out') ||
      lower.contains('device preparation timeout');
}

String? iosInstallAutomaticRetryStopReason(String logText) {
  if (failureLogLooksLikeIosCandidateAlreadyInstalled(logText)) {
    return '빌드는 성공했지만 후보 버전이 이미 설치된 버전과 같아요. 새 업데이트라면 앱 소스의 빌드 번호를 올린 뒤 다시 빌드하세요. 같은 버전 재설치는 명시적으로 선택해야 합니다.';
  }
  if (failureLogLooksLikeIosDevicePreparationTimeout(logText)) {
    return 'iPhone이 설치 준비 상태가 아니어서 중단했어요. 기기 연결·잠금 해제·신뢰 상태를 확인한 다음 재시도하세요. 다른 설치 스크립트는 자동으로 실행하지 않았습니다.';
  }
  return null;
}

/// The install guard reports a successful no-op when the requested build is
/// exactly the verified version already on the device. Match both versions so
/// an older build remains a real failure.
bool failureLogLooksLikeIosVersionAlreadyInstalled(String logText) {
  final RegExp guard = RegExp(
    r'Refusing MOA ([^:\s]+): it is not newer than verified installed-version floor in source ([^\s.]+)(?:\.|\s|$)',
  );
  return guard
      .allMatches(logText)
      .any((RegExpMatch match) => match.group(1) == match.group(2));
}

/// True when in-app `build_release.sh` failed due to minimal GUI PATH (no git/dirname).
bool failureLogLooksLikeSelfBuildMinimalPath(String logText) {
  final String t = logText;
  if (t.contains('dirname: command not found')) return true;
  if (t.contains('Unable to locate the executable `git`')) return true;
  if (t.contains('Unable to locate the executable git')) return true;
  if (t.contains('//tools/generate_macos_app_icons.sh')) return true;
  if (t.contains('command not found') &&
      (t.contains('build_release.sh') || t.contains('Delete Fix 최신 빌드'))) {
    return true;
  }
  if (t.contains('종료 코드 127') && t.contains('build_release.sh')) {
    return true;
  }
  return false;
}

/// Sibling install: extension bundle id not under patched parent (Xcode).
bool failureLogLooksLikeEmbeddedBinaryBundlePrefix(String logText) {
  final String t = logText.toLowerCase();
  return t.contains('embedded binary') &&
      t.contains('bundle identifier') &&
      (t.contains('not prefixed') || t.contains('is not prefixed'));
}

/// Xcode finished but job log still says "빌드 진행 중" during devicectl install.
bool failureLogLooksLikeStuckDeviceInstallAfterBuild(String logText) {
  if (!logText.contains('Built build/ios/iphoneos/Runner.app') &&
      !logText.contains('Xcode build done')) {
    return false;
  }
  if (!logText.contains('devicectl device install')) return false;
  if (logText.contains('폰에 설치 성공') || logText.contains('✓ 재설치')) {
    return false;
  }
  return logText.contains('빌드는 진행 중') || logText.contains('빌드 진행 중');
}

/// Multiple `재설치` jobs running — Mac overload, installs stall.
bool failureLogLooksLikeParallelIosRebuildJobs(String logText) {
  final RegExp re = RegExp(
    r'status: JobStatus\.running.*\n.*title: 재설치',
    dotAll: true,
  );
  final int n = re.allMatches(logText).length;
  return n >= 2 || logText.contains('다른 재설치') && logText.contains('동시에');
}

/// Sibling install: `.suffix.suffix` on the bundle id (stale pbx / double patch).
bool failureLogLooksLikeDoubledSiblingBundleSuffix(String logText) {
  final RegExp re = RegExp(
    r'com\.[a-zA-Z0-9_.-]+\.([a-zA-Z][a-zA-Z0-9]{0,23})\.\1(?:\s|;|$)',
  );
  return re.hasMatch(logText) ||
      logText.contains('접미사') && logText.contains('두 번');
}

/// Old Delete Fix builds logged `Instance of 'SiblingBundleIdPatchPlan'…` (fixed).
bool failureLogLooksLikeSiblingBundlePlanLogBug(String logText) =>
    logText.contains("Instance of 'SiblingBundleIdPatchPlan'");

/// True when sibling bundle-id patch could not match `project.pbxproj`.
bool failureLogLooksLikeBundleIdPatchNoMatch(String logText) {
  final String t = logText;
  if (t.contains('bundle_id_patch_no_match')) return true;
  if (t.contains('Runner 번들 ID 패치 실패') && t.contains('bundle_id_patch')) {
    return true;
  }
  return false;
}

/// True when a login-shell / wrapper flutter launch could not find `bash`
/// (broken `PATH='$PATH'` or GUI env pollution).
bool failureLogLooksLikeShellEnvBashMissing(String logText) {
  final String t = logText;
  if (t.contains('env: bash: No such file or directory')) return true;
  if (t.contains('env: bash:') && t.contains('No such file')) return true;
  if (t.contains('exit 127') &&
      t.contains('zsh -l') &&
      t.contains('flutter build ios')) {
    return true;
  }
  return false;
}

/// True when Flutter reports CocoaPods missing / invalid (macOS or iOS build).
bool failureLogLooksLikeCocoaPodsMissingOnHost(String logText) {
  final String t = logText;
  if (t.contains('CocoaPods not installed or not in valid state')) return true;
  if (t.contains('CocoaPods not installed')) return true;
  if (t.contains('Skipping pod install') &&
      t.contains('CocoaPods') &&
      t.contains('not installed')) {
    return true;
  }
  return false;
}

/// True when Xcode cannot build for a connected device because the matching
/// iOS device platform support package is not installed on this Mac.
bool failureLogLooksLikeMissingIosDevicePlatform(String logText) {
  final String t = logText;
  if (t.contains('Ineligible destinations') &&
      t.contains('is not installed') &&
      t.contains('iOS')) {
    return true;
  }
  if (t.contains('Unable to find a destination matching') &&
      t.contains('is not installed') &&
      t.contains('iOS')) {
    return true;
  }
  return false;
}

/// Example: `26.5` from `error:iOS 26.5 is not installed`.
String? extractMissingIosPlatformVersion(String logText) {
  final RegExp re = RegExp(r'iOS\s+(\d+\.\d+)\s+is not installed');
  final RegExpMatch? m = re.firstMatch(logText);
  return m?.group(1);
}

/// CocoaPods / Flutter plugin needs a higher [IPHONEOS_DEPLOYMENT_TARGET]
/// (e.g. cloud_firestore vs default iOS 13.0 Podfile).
bool failureLogLooksLikeIosPodMinDeploymentFailure(String logText) {
  final String t = logText;
  if (!t.contains('Error running pod install')) return false;
  if (t.contains('requires a higher minimum deployment target')) return true;
  if (t.contains('requires a higher minimum iOS deployment version')) {
    return true;
  }
  if (t.contains('CocoaPods could not find compatible versions') &&
      t.contains('higher minimum deployment')) {
    return true;
  }
  return false;
}

/// Parses `to at least 15.0` from Flutter's pod / plugin error line.
String? extractRequiredIosDeploymentVersion(String logText) {
  final RegExp re = RegExp(
    r'(?:to at least|deployment target to at least)\s+(\d+\.\d+)',
    caseSensitive: false,
  );
  final RegExpMatch? m = re.firstMatch(logText);
  return m?.group(1);
}

/// Swift compile step: type / property used in AppDelegate (or elsewhere) is
/// not visible — usually missing source file in the Runner target or wrong
/// module import.
bool failureLogLooksLikeSwiftCannotFindInScope(String logText) {
  final String t = logText;
  final String lower = t.toLowerCase();
  if (!lower.contains('cannot find')) return false;
  if (!lower.contains('in scope')) return false;
  if (t.contains('Swift Compiler Error')) return true;
  // Native xcodebuild: `Foo.swift:12:34: error: cannot find 'X' in scope`
  return RegExp(
    r'\.swift:\d+:\d+:\s*error:.*cannot find',
    caseSensitive: false,
  ).hasMatch(t);
}

/// Native / Flutter Xcode log: `.swift:line:col: error:` in project sources
/// (not Pods/DerivedData) — syntax, static/instance misuse, wrong labels, etc.
bool failureLogLooksLikeSwiftXcodebuildProjectSourceError(String logText) {
  if (!failureLogLooksLikeSwiftCompilerStep(logText)) return false;
  final bool buildFailed =
      logText.contains('** BUILD FAILED **') ||
      logText.contains('The following build commands failed:') ||
      logText.contains('BUILD FAILED');
  if (!buildFailed) return false;
  return _swiftXcodebuildProjectSourceErrorPaths(logText).isNotEmpty;
}

/// Paths like `/…/RiseSync/Core/Foo.swift` from xcodebuild error lines.
List<String> extractSwiftXcodebuildProjectSourceErrorPaths(String logText) =>
    _swiftXcodebuildProjectSourceErrorPaths(logText);

List<String> _swiftXcodebuildProjectSourceErrorPaths(String logText) {
  final RegExp re = RegExp(r'(/[^\s:]+\.swift):\d+:\d+:\s*error:');
  final Set<String> paths = <String>{};
  for (final RegExpMatch m in re.allMatches(logText)) {
    final String path = m.group(1)!;
    if (path.contains('/Pods/')) continue;
    if (path.contains('/DerivedData/')) continue;
    if (path.contains('/.build/')) continue;
    paths.add(path);
  }
  return paths.toList();
}

/// Common Swift source mistakes (not signing / SDK drift).
bool failureLogLooksLikeSwiftProjectSourceSyntaxError(String logText) {
  if (!failureLogLooksLikeSwiftXcodebuildProjectSourceError(logText)) {
    return false;
  }
  final String t = logText;
  return (t.contains("static member '") &&
          t.contains('cannot be used on instance')) ||
      t.contains("extraneous argument label '") ||
      t.contains("missing argument label '") ||
      failureLogLooksLikeSwiftCannotFindInScope(logText);
}

/// Example: `ScreenTimeManager` from `Cannot find 'ScreenTimeManager' in scope`.
String? extractSwiftMissingSymbolName(String logText) {
  final RegExp re = RegExp(
    r"cannot find '(\w+)' in scope",
    caseSensitive: false,
  );
  return re.firstMatch(logText)?.group(1);
}

/// Known Apple Screen Time / iOS system framework symbols -> module name.
const Map<String, String> kAppleSwiftSymbolToFramework = <String, String>{
  'DeviceActivityCenter': 'DeviceActivity',
  'DeviceActivityName': 'DeviceActivity',
  'DeviceActivitySchedule': 'DeviceActivity',
  'DeviceActivityEvent': 'DeviceActivity',
  'DeviceActivityMonitor': 'DeviceActivity',
  'DeviceActivityReport': 'DeviceActivity',
  'DeviceActivityFilter': 'DeviceActivity',
  'DeviceActivityData': 'DeviceActivity',
  'DeviceActivityResults': 'DeviceActivity',
  'FamilyActivitySelection': 'FamilyControls',
  'FamilyActivityPicker': 'FamilyControls',
  'AuthorizationCenter': 'FamilyControls',
  'FamilyControlsError': 'FamilyControls',
  'ManagedSettingsStore': 'ManagedSettings',
  'ApplicationToken': 'ManagedSettings',
  'ActivityCategoryToken': 'ManagedSettings',
  'WebDomainToken': 'ManagedSettings',
  'WidgetCenter': 'WidgetKit',
  'TimelineProvider': 'WidgetKit',
  'BGTaskScheduler': 'BackgroundTasks',
  'BGAppRefreshTask': 'BackgroundTasks',
  'BGProcessingTask': 'BackgroundTasks',
  'UNUserNotificationCenter': 'UserNotifications',
  'UNMutableNotificationContent': 'UserNotifications',
  'SFSafariViewController': 'SafariServices',
  'SFContentBlockerManager': 'SafariServices',
  'WKWebView': 'WebKit',
  'WKWebViewConfiguration': 'WebKit',
  'CLLocationManager': 'CoreLocation',
  'UTType': 'UniformTypeIdentifiers',
  'LAContext': 'LocalAuthentication',
  'PHPhotoLibrary': 'Photos',
  'PHPickerViewController': 'PhotosUI',
  'AnyCancellable': 'Combine',
};

/// True when `Cannot find '<Symbol>' in scope` names a known Apple framework
/// type whose `import <Framework>` is missing in the referencing `.swift` file.
bool failureLogLooksLikeSwiftMissingAppleFrameworkImport(String logText) {
  if (!failureLogLooksLikeSwiftCannotFindInScope(logText)) return false;
  final RegExp re = RegExp(
    r"cannot find '(\w+)' in scope",
    caseSensitive: false,
  );
  for (final RegExpMatch m in re.allMatches(logText)) {
    final String? sym = m.group(1);
    if (sym != null && kAppleSwiftSymbolToFramework.containsKey(sym)) {
      return true;
    }
  }
  return false;
}

/// Newer iOS SDK: `CMTimeMultiplyByFloat64` requires `multiplier:` label.
bool failureLogLooksLikeCmTimeMultiplyMissingLabel(String logText) {
  final String t = logText;
  if (t.contains("Missing argument label 'multiplier:'")) return true;
  if (t.contains('CMTimeMultiplyByFloat64') &&
      t.toLowerCase().contains('multiplier')) {
    return t.contains('missing argument label');
  }
  return false;
}

/// `AVAudioUnitDelay.maximumDelayTime` is not on iOS (macOS-only / removed).
bool failureLogLooksLikeAvAudioMaximumDelayTime(String logText) {
  final String t = logText;
  return t.contains("no member 'maximumDelayTime'") ||
      (t.contains('maximumDelayTime') && t.contains('AVAudioUnitDelay'));
}

/// `AVAudioMixerNode.setInputVolume` is not on iOS — use extra mixers +
/// `outputVolume`.
bool failureLogLooksLikeAvAudioSetInputVolume(String logText) {
  final String t = logText;
  return t.contains("no member 'setInputVolume'") ||
      (t.contains('setInputVolume') && t.contains('AVAudioMixerNode'));
}

/// `ShieldSettings.webDomains` is `Set<WebDomainToken>?` — not `.specific` policy.
bool failureLogLooksLikeManagedSettingsWebDomainsSpecific(String logText) {
  final String t = logText;
  if (!t.contains('Swift Compiler Error') && !t.contains('.swift:')) {
    return false;
  }
  if (t.contains('WebDomainToken') &&
      (t.contains("no member 'specific'") ||
          t.contains('has no member \'specific\''))) {
    return true;
  }
  return t.contains('webDomains') &&
      t.contains('specific') &&
      (t.contains('WebDomain') || t.contains('ManagedSettings'));
}

/// `FamilyControlsError.passcodeRequired` was removed in iOS 18 SDK.
/// Detects orphaned `case .passcodeRequired:` causing
/// `Type 'FamilyControlsError' has no member 'passcodeRequired'`.
///
/// Tolerates the line-wrapped form that Flutter's build wrapper emits, where
/// the error string is broken across two lines between "member" and the
/// `'passcodeRequired'` quote.
bool failureLogLooksLikeFamilyControlsPasscodeRequiredRemoved(String logText) {
  final String t = logText;
  if (!t.contains("FamilyControlsError")) return false;
  if (!t.contains("passcodeRequired")) return false;
  // Single-line raw xcodebuild form.
  if (t.contains("no member 'passcodeRequired'")) return true;
  // Flutter-wrapped form: "...has no member\n'passcodeRequired'".
  final RegExp wrapped = RegExp(r"no member\s+'passcodeRequired'");
  return wrapped.hasMatch(t);
}

/// `SecTaskCreateFromSelf` / `SecTaskCopyValueForEntitlement` are macOS-only
/// Security APIs. When used inside an iOS Runner the Swift compiler reports
/// `Cannot find 'SecTaskCreateFromSelf' in scope`.
bool failureLogLooksLikeMacOsOnlySecTaskOnIos(String logText) {
  final String t = logText;
  final bool secTaskMissing =
      t.contains("Cannot find 'SecTaskCreateFromSelf' in scope") ||
      t.contains("Cannot find 'SecTaskCopyValueForEntitlement' in scope");
  if (!secTaskMissing) return false;
  // Only fire when the error is in an iOS folder — these APIs are legitimately
  // available on macOS.
  return t.contains('/ios/') || t.contains('iphoneos');
}

/// Swift overload ambiguity for DeviceActivity init references, e.g.
/// `Ambiguous use of 'init'` around `map(DeviceActivityName.init)`.
bool failureLogLooksLikeSwiftAmbiguousDeviceActivityInit(String logText) {
  final String t = logText;
  if (!t.contains("Ambiguous use of 'init'")) return false;
  if (!(t.contains('/ios/') || t.contains('iphoneos'))) return false;
  return t.contains('DeviceActivity') ||
      t.contains('IsleAppLimitBridge.swift') ||
      t.contains('.swift:');
}

/// Xcode Swift compile failed on iOS SDK API drift (not Flutter/Dart/Pods).
bool failureLogLooksLikeIosSwiftSdkApiMismatch(String logText) {
  if (!failureLogLooksLikeSwiftCompilerStep(logText)) return false;
  return failureLogLooksLikeCmTimeMultiplyMissingLabel(logText) ||
      failureLogLooksLikeAvAudioMaximumDelayTime(logText) ||
      failureLogLooksLikeAvAudioSetInputVolume(logText) ||
      failureLogLooksLikeManagedSettingsWebDomainsSpecific(logText) ||
      failureLogLooksLikeFamilyControlsPasscodeRequiredRemoved(logText) ||
      failureLogLooksLikeMacOsOnlySecTaskOnIos(logText) ||
      failureLogLooksLikeSwiftAmbiguousDeviceActivityInit(logText);
}

bool failureLogLooksLikeSwiftCompilerStep(String logText) {
  final String t = logText;
  return t.contains('Swift Compiler Error') ||
      t.contains('CompileSwift') ||
      (t.contains('error:') && t.contains('.swift:'));
}

/// Delete Fix app watch budget expired but Terminal log was still updating.
bool failureLogLooksLikeTerminalAppWaitBudgetExpired(String logText) {
  if (logText.contains('✓ Terminal 빌드·설치 완료')) return false;
  return logText.contains('긴 빌드 진행 중') &&
      logText.contains('앱 대기') &&
      logText.contains('연장');
}

/// Terminal script watchdog killed a stuck build (output idle + no compile CPU,
/// or hard silence with active CPU — compiler hang).
bool failureLogLooksLikeTerminalBuildWatchdogHang(String logText) {
  return logText.contains('Delete Fix watchdog · hang 감지') ||
      logText.contains('Delete Fix watchdog · 컴파일러 hang 의심');
}

/// Log stopped after `CompileSwift` with no success line — often **quiet WMO**,
/// not a freeze. Distinguish scripts **without** watchdog heartbeats (stale `.sh`).
bool failureLogLooksLikeTerminalQuietSwiftCompile(String logText) {
  if (failureLogLooksLikeTerminalBuildWatchdogHang(logText)) return false;
  if (logText.contains('BUILD SUCCEEDED') ||
      logText.contains('** BUILD SUCCEEDED **')) {
    return false;
  }
  if (!failureLogLooksLikeSwiftCompilerStep(logText)) return false;
  return logText.contains('CompileSwift normal arm64') ||
      logText.contains('SwiftCompile normal arm64');
}

/// Native Xcode Terminal used a **fresh `run_*` DerivedData** every launch
/// (cold PCM + WMO). Stale scripts; newer generators reuse `…/active`.
/// On-disk cached Terminal script still uses per-run DerivedData (pre-active).
bool failureLogLooksLikeStaleNativeTerminalScriptOnDisk(String scriptBody) =>
    NativeIosBuildSpeedSelfHeal.cachedTerminalScriptBodyLooksStale(scriptBody);

bool failureLogLooksLikeNativePerRunColdDerivedData(String logText) {
  if (!logText.contains('네이티브 Xcode Terminal')) return false;
  if (!logText.contains('DerivedData run :')) return false;
  if (!logText.contains('run_20')) return false;
  return logText.contains('SwiftExplicitDependencyGeneratePcm') ||
      logText.contains('SwiftCompile normal arm64');
}

/// Stale Terminal script predates [TerminalBuildWatchdog] (no heartbeat lines).
bool failureLogLooksLikeTerminalScriptMissingWatchdog(String logText) {
  if (!failureLogLooksLikeTerminalQuietSwiftCompile(logText)) return false;
  return !logText.contains('Delete Fix watchdog ·');
}

/// Any Swift compiler error that is NOT already covered by a known rule-based
/// pattern (no member, type mismatch, missing argument label, etc.) and for
/// which we want to try AI-assisted repair.
///
/// Requires a parseable `path/to/Foo.swift:LINE:COL: error:` line **inside
/// the project** (Pods / DerivedData paths are excluded) to avoid false
/// positives on vague "error:" strings.
bool failureLogLooksLikeSwiftUnknownCompilerError(String logText) {
  if (!failureLogLooksLikeSwiftCompilerStep(logText)) return false;

  // Already handled by rule-based patterns — do not escalate to AI.
  if (failureLogLooksLikeIosSwiftSdkApiMismatch(logText)) return false;
  if (failureLogLooksLikeSwiftMissingAppleFrameworkImport(logText)) return false;

  // Must have at least one parseable Swift error at a known source location
  // that is not inside Pods or DerivedData (those we can't patch).
  final RegExp inlineRe = RegExp(r'(/[^\s:]+\.swift):(\d+):\d+:\s*error:');
  final RegExp flutterLocRe = RegExp(r'^(/[^\s:]+\.swift):(\d+):\d+\s*$', multiLine: true);
  final Iterable<RegExpMatch> matches = <RegExpMatch>[
    ...inlineRe.allMatches(logText),
    if (logText.contains('Swift Compiler Error (Xcode):'))
      ...flutterLocRe.allMatches(logText),
  ];
  for (final RegExpMatch m in matches) {
    final String path = m.group(1)!;
    if (path.contains('/Pods/')) continue;
    if (path.contains('/DerivedData/')) continue;
    if (path.contains('/.build/')) continue;
    final int line = int.tryParse(m.group(2)!) ?? 0;
    if (line > 0) return true;
  }
  return false;
}

/// Swift source paths mentioned in xcodebuild log (e.g. `AppDelegate.swift:731`).
List<String> extractIosSwiftErrorFileNames(String logText) {
  final RegExp re = RegExp(r'([\w./-]+\.swift):\d+');
  final Set<String> names = <String>{};
  for (final RegExpMatch m in re.allMatches(logText)) {
    final String raw = m.group(1)!;
    names.add(raw.split('/').last);
  }
  return names.toList();
}

/// Xcode: duplicate build rule outputs (Info.plist or .appex products).
bool failureLogLooksLikeDuplicateInfoPlistOutputs(String logText) {
  final String t = logText;
  if (!t.contains('Multiple commands produce')) return false;
  if (t.contains('Info.plist')) return true;
  if (t.contains('.appex')) return true;
  return false;
}

/// Xcode: "Multiple commands produce .appex" — two extension targets both
/// output to bare `.appex` because `PRODUCT_NAME` is missing from their
/// build configurations.  Auto-fixable by inserting the setting.
bool failureLogLooksLikeAppexProductNameCollision(String logText) {
  if (!logText.contains('Multiple commands produce')) return false;
  return RegExp(
    r"Multiple commands produce '.*[/\\]\.appex'",
  ).hasMatch(logText);
}

/// Flutter/Dart compile failure during `flutter build` (e.g. self-update job).
bool failureLogLooksLikeFlutterDartCompileError(String logText) {
  final String t = logText;
  if (t.contains('Target kernel_snapshot_program failed')) return true;
  if (t.contains('Failed to package') && t.contains('Error:')) return true;
  if (RegExp(r'\.dart:\d+:\d+:\s*Error:').hasMatch(t)) return true;
  if (RegExp(r'Error:\s*.+\.dart:\d+:\d+:').hasMatch(t)) return true;
  if (t.contains("'await' can only be used in 'async'")) return true;
  return false;
}

/// `Icons.foo` missing in current Flutter SDK (`Member not found: 'foo'`).
bool failureLogLooksLikeDartMissingMaterialIcon(String logText) {
  if (!logText.contains('Member not found:')) return false;
  return RegExp(
    r"\.dart:\d+:\d+:\s*Error:\s*Member not found: '[^']+'",
  ).hasMatch(logText);
}

/// `String?` assigned to `String` (and similar) — [DartCompileAutofix] can widen.
bool failureLogLooksLikeDartNullableTypeMismatch(String logText) {
  return RegExp(
    r"A value of type '[^']+\?' can't be assigned to a variable of type '[^']+'\.",
  ).hasMatch(logText);
}

/// Shell `$(…)` pasted inside a Dart string without `\$` — [DartCompileAutofix].
bool failureLogLooksLikeDartStringDollarEscape(String logText) {
  return logText.contains(r"A '$' has special meaning inside a string") ||
      (logText.contains('has special meaning inside a string') &&
          logText.contains(r"Try adding a backslash (\) to escape the '\$'"));
}

/// `context.push` / `go` / `pop` without `go_router` extension import.
bool failureLogLooksLikeDartGoRouterContextExtension(String logText) {
  return RegExp(
    r"The method '(push|go|pop)' isn't defined for the type 'BuildContext'",
  ).hasMatch(logText);
}

/// Missing `import` target file on disk (`Error when reading '…dart'`).
bool failureLogLooksLikeDartMissingImportFile(String logText) {
  return RegExp(
    r"Error when reading '[^']+\.dart': No such file or directory",
  ).hasMatch(logText);
}

/// Comma/space **mirror** build: canonical `lib/` was edited but mirror rsync
/// was skipped because only `pubspec.lock` matched the freshness stamp.
bool failureLogLooksLikeStaleSpaceSafeMirrorDart(
  String logText, {
  String? canonicalRoot,
  String? buildRoot,
}) {
  if (!failureLogLooksLikeFlutterDartCompileError(logText)) return false;
  final String? canon = canonicalRoot?.trim();
  final String? build = buildRoot?.trim();
  if (canon == null ||
      build == null ||
      canon.isEmpty ||
      build.isEmpty ||
      canon == build) {
    return false;
  }
  if (logText.contains('flutter_space_safe_paths') ||
      logText.contains('빌드 루트(미러)') ||
      logText.contains('rsync **미러')) {
    return true;
  }
  if (failureLogLooksLikeDartMissingImportFile(logText)) return true;
  return RegExp(r'\.dart:\d+:\d+: ?Error:').hasMatch(logText);
}

/// `devicectl … process launch` refused because the iPhone was locked.
bool failureLogLooksLikePhoneLockedAtLaunch(String logText) {
  if (logText.contains('could not be, unlocked')) return true;
  if (logText.contains('was not, or could not be, unlocked')) return true;
  if (logText.contains('BSErrorCodeDescription = Locked')) return true;
  if (logText.contains('FBSOpenApplicationErrorDomain error 7')) return true;
  if (logText.contains('SBMainWorkspace') && logText.contains('Locked')) {
    return true;
  }
  return false;
}

/// User tried iPhone install on a project with no iOS target (UI guard message).
bool failureLogLooksLikeIphoneTabBlockedNoIosTarget(String logText) {
  return logText.contains('iPhone용 앱이 없어요') &&
      logText.contains('Mac `.app` 은 iPhone에서 실행되지 않습니다');
}

/// Mac tab used `platform=macOS` but output is `Release-iphoneos` while a
/// sibling macOS `.xcodeproj` exists in the repo (Veli + VeliMac pattern).
bool failureLogLooksLikeMacTabBuiltIosDespiteSiblingMacProject(String logText) {
  if (!logText.contains('platform=macOS')) return false;
  if (!logText.contains('Release-iphoneos')) return false;
  if (!logText.contains('Mac release build')) return false;
  return logText.contains('Mac에서는 실행 불가') ||
      logText.contains('incorrect executable format') ||
      logText.contains('iOS 빌드 산출물');
}

/// Build + devicectl install succeeded; only auto-launch failed (phone locked).
bool failureLogLooksLikeIosInstallSucceededLaunchLocked(String logText) {
  if (!failureLogLooksLikePhoneLockedAtLaunch(logText)) return false;
  final bool installed =
      logText.contains('App installed:') ||
      logText.contains('installed bundle id (per devicectl)') ||
      logText.contains('>> installed bundle id');
  final bool built =
      logText.contains('Built build/ios/iphoneos/Runner.app') ||
      logText.contains('✓ Built build/ios/iphoneos/Runner.app');
  return installed && built;
}

/// Build + install + launch command succeeded, but the app process exits
/// immediately and does not stay alive on-device.
bool failureLogLooksLikeIosLaunchImmediateExitAfterSuccess(String logText) {
  final String t = logText;
  final bool installed =
      t.contains('App installed:') &&
      t.contains('installed bundle id (per devicectl)');
  final bool launchCalled =
      t.contains('Launched application with') &&
      t.contains('OK: app launched on device');
  final bool immediateExit =
      t.contains(
        'WARN: launch command succeeded but process is not running now',
      ) ||
      t.contains('WARN: app still exits immediately after launch retry');
  return installed && launchCalled && immediateExit;
}

/// Xcode DerivedData `build.db` locked or corrupted (overlapping builds,
/// killed compile, disk I/O on the build database).
bool failureLogLooksLikeXcodeBuildDatabaseLocked(String logText) {
  return failureLogLooksLikeXcodeDerivedDataCorruption(logText);
}

/// Stale Delete Fix passed `-parallelizeTargets YES` — Xcode treats `YES` as action.
bool failureLogLooksLikeXcodebuildUnknownBuildActionYes(String logText) {
  final String t = logText;
  return t.contains('Unknown build action') &&
      (t.contains("'YES'") || t.contains('YES'));
}

/// Native install-only fast path selected a cached `.app` for another target.
bool failureLogLooksLikeIosInstallBundleIdMismatch(String logText) {
  final String t = logText.toLowerCase();
  return t.contains('delete fix version guard') &&
      t.contains('빌드 번들 id가 대상과 다름') &&
      t.contains('install-only');
}

/// DerivedData / XCBuildData corruption during `flutter build ios`.
bool failureLogLooksLikeXcodeDerivedDataCorruption(String logText) {
  final String t = logText;
  final String low = t.toLowerCase();
  if (low.contains('build.db') &&
      (low.contains('locked') || low.contains('lock'))) {
    return true;
  }
  if (low.contains('database is locked')) return true;
  if (low.contains('unable to attach db')) return true;
  if (low.contains('error: accessing build database')) return true;
  if (low.contains('disk i/o error') && low.contains('build.db')) return true;
  if (low.contains('deriveddata') &&
      low.contains('mkdtemp') &&
      low.contains('no such file or directory') &&
      !low.contains('no space left on device')) {
    return true;
  }
  if (t.contains('const_extract_protocols.json') &&
      (low.contains('cannot open') ||
          low.contains('no such file or directory'))) {
    return true;
  }
  if (low.contains('disk i/o error') && low.contains('deriveddata')) {
    return true;
  }
  return false;
}

/// External Terminal `flutter build ios --release` failed or never completed.
bool failureLogLooksLikeTerminalIosReleaseBuildFailed(String logText) {
  final String t = logText;
  if (t.contains('Built build/ios/iphoneos') ||
      t.contains('✓ Built build/ios') ||
      t.contains('BUILD SUCCEEDED')) {
    return false;
  }
  if (t.contains('flutter build ios --release') &&
      (t.contains('Failed to build iOS app') ||
          t.contains('Encountered error while building') ||
          t.contains('Xcode build done') && t.contains('Failed'))) {
    return true;
  }
  if (failureLogLooksLikeXcodeDerivedDataCorruption(t)) return true;
  if (t.contains('term_build_') &&
      t.contains('빌드 실패 자동 진단') &&
      !t.contains('flutter build ios --profile')) {
    if (t.contains('flutter build ios --release') ||
        !t.contains('Built build/ios')) {
      return true;
    }
  }
  return false;
}

/// `set -o pipefail` + `pgrep | wc` in preamble peer-wait killed the script
/// before `flutter build ios` (no DerivedData signature in log).
bool failureLogLooksLikeTerminalBuildExitedBeforeFlutterBuild(String logText) {
  final String t = logText;
  if (t.contains('flutter build ios --release')) return false;
  if (!t.contains('pod install (Terminal)') && !t.contains('pod install')) {
    return false;
  }
  return t.contains('빌드 실패 자동 진단') || t.contains('자동 수리할 수 있는 패턴을 찾지 못했어요');
}

/// External Terminal already used `tool/install_iphone.sh` but failed before
/// `flutter pub get` — usually device ID was not passed as argv[1] (stale
/// Delete Fix script) or `flutter devices` awk picked `(mobile)` instead of UDID.
bool failureLogLooksLikeProjectInstallScriptEarlyFail(String logText) {
  final String t = logText;
  if (failureLogLooksLikeProjectInstallBlockedByDirtySource(t)) return false;
  if (!t.contains('프로젝트 설치 스크립트')) return false;
  if (t.contains('flutter build ios') || t.contains('flutter pub get')) {
    return false;
  }
  if (t.contains('Isle iPhone 설치') ||
      t.contains('OK: Isle') ||
      t.contains('devicectl install')) {
    return false;
  }
  return t.contains('exit 255') ||
      t.contains('빌드 실패 자동 진단') ||
      t.contains('profile 우회');
}

bool failureLogLooksLikeProjectInstallBlockedByDirtySource(String logText) {
  return logText.contains('프로젝트 설치 스크립트') &&
      logText.contains(
        'Release source must be committed; untracked/modified source found:',
      );
}

/// Xcode / Flutter log when two iOS builds overlap.
bool failureLogLooksLikeXcodeConcurrentBuilds(String logText) {
  final String t = logText;
  if (t.contains('concurrent builds')) return true;
  if (t.contains('Xcode build failed due to concurrent builds')) return true;
  return false;
}

/// Xcode build graph cycle in Runner target (often Thin Binary + Pods + appex).
bool failureLogLooksLikeXcodeRunnerDependencyCycle(String logText) {
  final String t = logText;
  if (!t.contains('Cycle inside Runner')) return false;
  final bool hasThin = t.contains('Thin Binary');
  final bool hasPodsPhase =
      t.contains('[CP] Embed Pods Frameworks') ||
      t.contains('[CP] Copy Pods Resources');
  if (!hasThin || !hasPodsPhase) return false;
  return t.contains('Raw dependency cycle trace') ||
      t.contains('could produce unreliable results');
}

/// Flutter was pointed at a `.app` bundle (often a Desktop copy) as the
/// project root: `flutter build` then cannot read `.dart_tool/…`.
bool failureLogLooksLikeFlutterIosProjectRootIsAppBundle(String logText) {
  final String t = logText;
  if (!t.contains('.dart_tool/package_config.json')) return false;
  if (!t.contains('No such file or directory') &&
      !t.contains('PathNotFoundException')) {
    return false;
  }
  const String needle = '(cwd: ';
  for (final String line in t.split('\n')) {
    final int i = line.indexOf(needle);
    if (i < 0) continue;
    final int start = i + needle.length;
    final int end = line.indexOf(')', start);
    if (end <= start) continue;
    final String cwd = line.substring(start, end).trim();
    if (cwd.toLowerCase().endsWith('.app')) return true;
    if (cwd.contains('.app/')) return true;
  }
  return false;
}

/// Log shows Delete Fix detected pubspec vs app_version.dart mismatch.
bool failureLogLooksLikeFlutterVersionMismatch(String logText) {
  return logText.contains('버전 MISMATCH') ||
      (logText.contains('pubspec.yaml=') &&
          logText.contains('app_version') &&
          logText.contains('MISMATCH'));
}

/// Parses `(cwd: /path)` from Flutter / shell job log lines, falling back to
/// terminal project markers or verified on-disk source paths in compiler logs.
String? inferProjectRootFromJobLogLines(List<String> log) {
  for (final String line in log) {
    const String needle = '(cwd: ';
    final int i = line.indexOf(needle);
    if (i < 0) continue;
    final int start = i + needle.length;
    final int end = line.indexOf(')', start);
    if (end <= start) continue;
    final String path = line.substring(start, end).trim();
    if (path.isNotEmpty) return path;
  }
  final String? terminalCanon = inferCanonicalProjectRootFromJobLogLines(log);
  if (terminalCanon != null) return terminalCanon;
  final RegExp sourcePathRe = RegExp(
    r'(/[^\s:]+?)/(?:ios|macos|android|lib|test)/[^\s:]+\.(?:swift|dart|kt|m|mm|h)\b',
  );
  for (final String line in log) {
    final RegExpMatch? m = sourcePathRe.firstMatch(line);
    if (m == null) continue;
    final String candidate = m.group(1)!.trim();
    if (!_looksLikeAbsoluteProjectPath(candidate)) continue;
    if (candidate.contains('/Pods') || candidate.contains('/DerivedData')) {
      continue;
    }
    try {
      if (File('$candidate/pubspec.yaml').existsSync() ||
          Directory('$candidate/ios').existsSync()) {
        return candidate;
      }
    } catch (_) {}
  }
  return null;
}

/// Terminal iOS build: canonical folder (`▌ 프로젝트:` / `▌ 원본:`).
String? inferCanonicalProjectRootFromJobLogLines(List<String> log) {
  for (final String line in log) {
    for (final String needle in <String>['▌ 프로젝트: ', '▌ 원본: ']) {
      if (!line.contains(needle)) continue;
      if (line.contains('성공 기억')) continue;
      final String path = _stripLogPathSuffix(line.split(needle).last.trim());
      if (_looksLikeAbsoluteProjectPath(path)) return path;
    }
  }
  return null;
}

/// Terminal comma/space mirror build root (`flutter_space_safe_paths/…/mirror`).
String? inferMirrorBuildRootFromJobLogLines(List<String> log) {
  for (final String line in log) {
    for (final String needle in <String>['▌ 빌드 루트(미러): ', '▌ 빌드 루트: ']) {
      if (!line.contains(needle)) continue;
      final String path = _stripLogPathSuffix(line.split(needle).last.trim());
      if (path.contains('flutter_space_safe_paths') &&
          path.endsWith('/mirror')) {
        return path;
      }
    }
    final RegExpMatch? m = RegExp(
      r'(/[^\s`]*flutter_space_safe_paths/[0-9a-f]+/mirror)',
    ).firstMatch(line);
    if (m != null) return m.group(1);
  }
  return null;
}

String _stripLogPathSuffix(String raw) {
  return raw.replaceAll('`', '').trim();
}

bool _looksLikeAbsoluteProjectPath(String path) {
  if (!path.startsWith('/')) return false;
  if (path.contains('com.')) return false;
  return true;
}

/// Xcode / Flutter packaging when the project path contains spaces or commas
/// (`Improperly formatted define flag: …/ios` — path was split on a space).
bool failureLogLooksLikeImproperlyFormattedDefineFlag(String logText) {
  final String t = logText;
  if (t.contains('Improperly formatted define flag')) return true;
  if (t.contains('Improperly formatted DEFINE flag')) return true;
  return false;
}

/// Fragment after `define flag:` when present (often the tail of a broken path).
String? extractImproperDefineFlagFragment(String logText) {
  final RegExp re = RegExp(
    r'Improperly formatted define flag:\s*(.+)',
    caseSensitive: false,
  );
  for (final String line in logText.split('\n')) {
    final RegExpMatch? m = re.firstMatch(line.trim());
    if (m != null) return m.group(1)?.trim();
  }
  return null;
}

/// Xcode / clang / SwiftPM failed because the boot volume has no free space.
bool failureLogLooksLikeDiskFull(String logText) {
  final String t = logText.toLowerCase();
  if (t.contains('no space left on device')) return true;
  if (t.contains('out of space')) return true;
  if (t.contains('volume') && t.contains('out of space')) return true;
  if (t.contains('enospc')) return true;
  if (RegExp(r'error:\s*28\b').hasMatch(t) &&
      (t.contains('mkdtemp') || t.contains('no space'))) {
    return true;
  }
  if (t.contains('nsposixerrordomain') &&
      t.contains('code=28') &&
      t.contains('space')) {
    return true;
  }
  if (t.contains('errno = 28') || t.contains('errno: 28')) return true;
  if (t.contains('invalid `podfile`') && t.contains('no space left')) {
    return true;
  }
  if (t.contains('pbxproj') &&
      t.contains('deletefixbak') &&
      t.contains('no space left')) {
    return true;
  }
  return false;
}

/// Xcode / Swift logs flooded with `unable to resolve module dependency` for
/// UIKit, Foundation, Darwin, etc. — usually **disk full** (ModuleCache / PCM
/// cannot be written), not a broken Xcode SDK.
bool failureLogLooksLikeSwiftModuleDependencyCascade(String logText) {
  final String t = logText;
  final int resolveHits = 'unable to resolve module dependency'
      .allMatches(t.toLowerCase())
      .length;
  if (resolveHits < 2) return false;
  final bool appleModuleNotes =
      t.contains('prebuilt-modules') ||
      t.contains('ModuleCache.noindex') ||
      t.contains('dependency scanning failure');
  if (!appleModuleNotes) return false;
  final bool systemModule =
      t.contains('UIKit') ||
      t.contains('Foundation') ||
      t.contains('SwiftUICore') ||
      t.contains('Darwin') ||
      t.contains('CoreFoundation');
  return systemModule;
}

/// Disk-full log lines **or** Swift module cascade (typical when ENOSPC was
/// truncated from the job log tail).
bool failureLogLikelyShowsDiskPressureFailure(String logText) {
  if (failureLogLooksLikeDiskFull(logText)) return true;
  return failureLogLooksLikeSwiftModuleDependencyCascade(logText);
}

/// Physical device install failed because **installd** rejected the .app
/// bundle's code signature (often stale `build/ios` or embedded frameworks).
///
/// Typical log: `0xe8008014`, `ApplicationVerificationFailed`,
/// `Failed to verify code signature`, `objective_c.framework`.
bool failureLogLooksLikeIosDeviceInstallCodeSignature(String logText) {
  final String t = logText;
  final bool installContext =
      t.contains('설치 실패') ||
      t.contains('Failed to install') ||
      t.contains('devicectl') && t.contains('install') ||
      t.contains('CoreDeviceError');
  if (!installContext) return false;
  if (t.contains('0xe8008014')) return true;
  if (t.contains('e8008014')) return true;
  if (t.contains('Failed to verify code signature')) return true;
  if (t.contains('ApplicationVerificationFailed')) return true;
  if (t.contains('invalid signature')) return true;
  if (t.contains('integrity could not be verified')) return true;
  if (t.contains('DuplicateIdentifier')) return false;
  if (t.contains('same identifier') && t.contains('.appex')) return false;
  if (t.contains('MIInstallerErrorDomain error 57')) return false;
  if (t.contains('MIInstallerErrorDomain')) return true;
  return false;
}

/// Install rejected because two+ app extensions share the main app's bundle id.
bool failureLogLooksLikeIosAppexDuplicateBundleId(String logText) {
  final String t = logText;
  final bool installContext =
      t.contains('설치 실패') ||
      t.contains('Failed to install') ||
      t.contains('devicectl') && t.contains('install') ||
      t.contains('CoreDeviceError');
  if (!installContext) return false;
  if (t.contains('DuplicateIdentifier')) return true;
  if (t.contains('MIInstallerErrorDomain error 57') &&
      t.contains('same identifier')) {
    return true;
  }
  if (t.contains('same identifier') &&
      (t.contains('PlugIns') || t.contains('.appex'))) {
    return true;
  }
  return false;
}

/// [ExpansionTile] + [PageStorageKey] inside a scroll view stores **bool**;
/// scroll restore expects **double?** → app crash loop.
/// Unclean exit during `ios_rebuild` with no Dart stack — usually macOS jetsam.
/// Project folder path contains `,` — breaks Xcode defines unless mirrored.
bool failureLogLooksLikeCommaPathIosProject(String? projectPath) {
  if (projectPath == null || projectPath.trim().isEmpty) return false;
  return projectPath.contains(',');
}

bool failureLogLooksLikeMacKilledDuringIosRebuildSession(
  Map<String, dynamic> session,
) {
  final String phase = (session['phase'] as String?) ?? '';
  final String? jobTitle = session['activeJobTitle'] as String?;
  final bool heavyPhase =
      phase == 'ios_rebuild' ||
      phase == 'ios_build' ||
      phase == 'ios_terminal' ||
      phase == 'ios_install' ||
      phase == 'android_apk' ||
      phase == 'android_terminal' ||
      phase == 'job_running';
  final bool heavyJob =
      jobTitle != null &&
      (jobTitle.contains('재설치') ||
          jobTitle.contains('Terminal') ||
          jobTitle.contains('배포'));
  if (!heavyPhase && !heavyJob) return false;
  final String? err = session['lastUncaughtError'] as String?;
  if (err != null && err.trim().isNotEmpty) {
    if (failureLogLooksLikeScrollRestoreBoolDoubleCast(err)) return false;
    return false;
  }
  return true;
}

bool failureLogLooksLikeScrollRestoreBoolDoubleCast(String logText) {
  final String t = logText;
  if (!t.contains("type 'bool' is not a subtype of type 'double?'")) {
    return false;
  }
  return t.contains('ScrollPosition.restoreScrollOffset') ||
      t.contains('scroll_position.dart');
}

/// Mac (or iOS) build failed because `xcodebuild` couldn't find a
/// provisioning profile and the script wasn't invoked with
/// `-allowProvisioningUpdates`. Xcode itself spells out the fix in the
/// error message, but our auto-generated Terminal scripts historically
/// didn't pass the flag for Mac builds — leaving the user stuck.
bool failureLogLooksLikeProvisioningProfileMissing(String logText) {
  final String t = logText;
  if (!t.contains('No profiles for ')) return false;
  // Be confident: Xcode prints "pass -allowProvisioningUpdates" right next
  // to the "No profiles" line. Match the pair to avoid false positives
  // from unrelated provisioning errors.
  return t.contains('-allowProvisioningUpdates') ||
      t.contains('allowProvisioningUpdates');
}

/// Xcode references a manual `.mobileprovision` file path that no longer exists
/// on disk (common after bundle-id churn or profile rotation).
bool failureLogLooksLikeStaleProvisioningProfileFile(String logText) {
  final String t = logText;
  return t.contains('Build input file cannot be found') &&
      t.contains('.mobileprovision');
}

/// Terminal script swept Runner to a widget/extension bundle id (e.g. `.widget`).
bool failureLogLooksLikeWidgetBundleIdMisalignedAsMain(String logText) {
  final String t = logText;
  if (!t.contains('aligning pbxproj') || !t.contains('patching:')) {
    return false;
  }
  return RegExp(
        r'patching:\s*com\.[A-Za-z0-9_.-]+\s*->\s*com\.[A-Za-z0-9_.-]+\.widget',
      ).hasMatch(t) ||
      (t.contains('fully aligned to') && t.contains('.widget')) ||
      RegExp(
        r'patching:\s*com\.[A-Za-z0-9_.-]+\s*->\s*com\.[A-Za-z0-9_.-]+\.'
        r'[A-Z][A-Za-z0-9]*(Monitor|Blocker|Extension|Service|Widget)',
      ).hasMatch(t) ||
      RegExp(
        r'target\s+bundle id\s*:\s*com\.[A-Za-z0-9_.-]+\.[A-Z][A-Za-z0-9]*(Monitor|Blocker|Extension)',
      ).hasMatch(t);
}

/// `xcode_backend` embed: manifest lists `objective_c` but `build/native_assets/ios` missing.
bool failureLogLooksLikeIosNativeAssetsObjectiveCMissing(String logText) {
  final String t = logText;
  return t.contains('NativeAssetsManifest.json references objective_c') &&
      t.contains('build/native_assets/ios');
}

/// Concurrent `flutter` / Delete Fix jobs contending on the tool lockfile.
bool failureLogLooksLikeFlutterStartupLock(String logText) {
  return logText.contains(
    'Waiting for another flutter command to release the startup lock',
  );
}

/// Install failed because an appex bundle id is already on device (wrong target build).
bool failureLogLooksLikeIosExtensionBundleIdInstallConflict(String logText) {
  final String t = logText;
  return t.contains('BundleIDConflictWithOtherIdentifier') ||
      (t.contains('App Extension with identifier') &&
          t.contains("can't install user app with that same identifier"));
}

/// Build failed at the **next** automatic-signing step after
/// `-allowProvisioningUpdates` already passed: the Mac (or iPhone) itself
/// isn't yet registered as a development device in the Apple Developer
/// account. Xcode needs `-allowProvisioningDeviceRegistration` to register
/// it automatically, otherwise this step is a hard stop.
///
/// Distinguishing signature: literal `isn't registered in your developer
/// account` — only appears in this specific xcodebuild failure mode.
bool failureLogLooksLikeDeviceNotRegisteredInDeveloperAccount(String logText) {
  final String t = logText;
  return t.contains("isn't registered in your developer account") ||
      t.contains('is not registered in your developer account');
}

/// Xcode has a development certificate but this Mac lacks its private key.
bool failureLogLooksLikeMissingDevelopmentCertificatePrivateKey(
  String logText,
) {
  final String t = logText.toLowerCase();
  return t.contains('private key is not installed in your keychain') ||
      (t.contains('no signing certificate "ios development" found') &&
          t.contains('with a private key was found'));
}

/// The Mac sees the iPhone as physically connected but CoreDevice / Flutter
/// can't actually reach it. Symptoms in the log:
///   - `flutter install` exits 1 with `No supported devices found with name
///     or id matching '[UDID]'`
///   - `xcrun devicectl device install` stalls past our 60s SIGTERM and exits
///     with `-15`
///   - `xcrun devicectl device info apps` hangs without any output
///
/// Cause: the iPhone is locked, untrusted, in Developer-Mode-off, or the USB
/// pairing tunnel dropped after a previous interrupted build. The fix needs a
/// human at the phone — retrying the same install methods just burns time.
/// Delete Fix showed **연결 끊김** while Finder/USB still sees the phone —
/// CoreDevice tunnel flake, not a unplugged cable.
bool failureLogLooksLikeFalseDeviceLinkDisconnect(String logText) {
  final String t = logText;
  return t.contains('device_link_self_heal') ||
      t.contains('device_link_lost') &&
          (t.contains('USB 레이어') ||
              t.contains('usbmuxd') ||
              t.contains('CoreDevice 터널') ||
              t.contains('Finder 에서 보이지만 CoreDevice'));
}

bool failureLogLooksLikeDeviceTunnelLost(String logText) {
  final String t = logText;
  final bool flutterNoDevices =
      t.contains('No supported devices found') ||
      t.contains('No target device found');
  final bool devicectlSigtermStall =
      t.contains('xcrun devicectl device install') &&
      (t.contains('exit -15') || t.contains('(exit -15)'));
  final bool devicectlInfoStall =
      t.contains('xcrun devicectl device info apps') &&
      (t.contains('⏳') || t.contains('무응답'));
  final bool installStuck = t.contains('자동 파일럿') && t.contains('무응답');
  return flutterNoDevices ||
      devicectlSigtermStall ||
      devicectlInfoStall ||
      installStuck;
}

/// `devicectl install` stuck at **Enabling developer disk image services** or
/// hit install timeout after a successful native/Xcode build — common when
/// CoreDevice DDI tunnel is cold (native Terminal scripts lacked ios-deploy
/// fallback before generator fix).
bool failureLogLooksLikeDevicectlDdiInstallStall(String logText) {
  final String t = logText;
  final bool built = t.contains('BUILD SUCCEEDED') || t.contains('빌드 결과:');
  final bool installAttempt =
      t.contains('devicectl 설치') ||
      t.contains('xcrun devicectl device install');
  final bool ddiHang = t.contains('Enabling developer disk image services');
  final bool timedOut = t.contains('설치 시간 초과') && installAttempt;
  final bool installed =
      t.contains('InstallComplete') ||
      t.contains('installed bundle id (per devicectl):') ||
      t.contains('ios-deploy InstallComplete');
  return built && installAttempt && (ddiHang || timedOut) && !installed;
}

/// Native/Xcode build succeeded but Terminal script never reached install — stuck
/// at unbounded `devicectl device info details` or DDI sync during tunnel warmup.
bool failureLogLooksLikeCoredeviceWarmupInstallPrepStall(String logText) {
  final String t = logText;
  final bool built = t.contains('BUILD SUCCEEDED') || t.contains('빌드 결과:');
  final bool warmupStarted =
      t.contains('CoreDevice 터널 워밍업 (list + device info details)') ||
      t.contains('host Developer Disk Images 동기화');
  final bool installPhase =
      t.contains('devicectl 설치') ||
      t.contains('iPhone 설치 시작') ||
      t.contains('터널 준비됨') ||
      t.contains('터널 이미 connected') ||
      t.contains('ios-deploy(lockdownd)');
  final bool installed =
      t.contains('InstallComplete') ||
      t.contains('installed bundle id (per devicectl):') ||
      t.contains('App installed:') ||
      t.contains('ios-deploy InstallComplete');
  return built && warmupStarted && !installPhase && !installed;
}

/// Xcode's `ModuleCache.noindex` has at least one truncated/corrupted `.pcm`
/// (precompiled module). Distinctive signature:
///   - "AST Deserialization Issue" + "file doesn't start with precompiled
///     file magic" + a path under `ModuleCache.noindex/.../*.pcm`
///   - Cascading "Could not build module 'CoreFoundation' / 'Foundation' /
///     'UIKit' / 'Darwin'" errors from SDK system headers
///
/// Cause: usually a previous build was killed mid-write (jetsam, force quit,
/// laptop sleep). Cure: `rm -rf ~/Library/Developer/Xcode/DerivedData/
/// ModuleCache.noindex` — Xcode rebuilds it on the next build.
bool failureLogLooksLikeXcodeModuleCacheCorruption(String logText) {
  final String t = logText;
  // Classic: truncated .pcm from a killed-build (jetsam / force-quit).
  final bool astIssue =
      t.contains('AST Deserialization Issue') &&
      t.contains('precompiled file magic');
  final bool pcmHit = t.contains('ModuleCache.noindex') && t.contains('.pcm');
  if (astIssue && pcmHit) return true;

  // Variant: PCM hash mismatch after SDK/Xcode update — the module cache has
  // a file with a different hash than the one the current toolchain expects.
  // Signature: "module file '…ModuleCache.noindex/…BLT4D5….pcm' not found"
  // This fires on `failed to emit precompiled module` from ExtensionFoundation,
  // _DarwinFoundation1, os/availability etc. — all SDK system headers.
  if (pcmHit &&
      (t.contains('module file not found') ||
          t.contains('failed to emit precompiled module') ||
          t.contains('not found: module file not found') ||
          t.contains('SwiftExplicitDependencyGeneratePcm'))) {
    return true;
  }

  // Fallback: dense cascade of SDK-system "Could not build module" errors
  // (≥4 distinct system frameworks) is almost always module cache rot.
  int sdkCascades = 0;
  for (final String f in const <String>[
    'CoreFoundation',
    'Foundation',
    'UIKit',
    'Darwin',
    '_DarwinFoundation1',
    '_DarwinFoundation2',
    '_DarwinFoundation3',
    'CoreGraphics',
    'os_object',
    'ExtensionFoundation',
  ]) {
    if (t.contains("Could not build module '$f'")) sdkCascades++;
  }
  return sdkCascades >= 3;
}

/// iPhone tab inventory refresh, or bounded `devicectl` calls that timed out
/// **outside** `device install` (install stalls use separate hints).
bool failureLogLooksLikeIosCoredeviceTunnelOrInventoryFailure(String logText) {
  final String t = logText;
  if (t.contains('앱 목록을 불러오지 못했어요')) return true;
  if (t.contains('기기 목록을 불러오지 못했어요')) return true;
  if (t.contains('Finder에 보여도 CoreDevice')) return true;
  if (t.contains('devicectl_apps_list_stall')) return true;
  if (t.contains('Flutter 기기 ID 조회 실패')) return true;
  if (t.contains('flutter devices 에 이 iPhone 이 안 보입니다')) return true;
  if (t.contains('device info apps') &&
      (t.contains('시간 초과') || t.contains('exit -15'))) {
    return true;
  }
  if (t.contains('devicectl 시간 초과') && !t.contains('device install')) {
    return true;
  }
  return false;
}

/// `devicectl install` used wrong device id (e.g. model `(iPhone15,2)` not UUID).
bool failureLogLooksLikeCoreDeviceInstallDeviceNotFound(String logText) {
  final String t = logText;
  if (!t.contains('CoreDeviceError')) return false;
  if (!t.contains('device was not found') &&
      !t.contains('error 1000') &&
      !t.contains('error 1011') &&
      !t.contains('requested device identifier') &&
      !t.contains('unable to locate a device matching')) {
    return false;
  }
  return t.contains('devicectl') ||
      t.contains('DeviceName') ||
      t.contains('iPhone15,') ||
      t.contains('DeviceIdentifier') ||
      t.contains('ecid_');
}

/// Delete Fix JVM block touched `compileOptions` after AGP finalized them.
bool failureLogLooksLikeGradleSourceCompatibilityFinalized(String logText) {
  final String t = logText;
  return t.contains('sourceCompatibility has been finalized') ||
      (t.contains('sourceCompatibility') && t.contains('has been finalized'));
}

/// `evaluationDependsOn` + Delete Fix / hand-written `afterEvaluate` on
/// `android/build.gradle.kts` (Gradle: project already evaluated).
bool failureLogLooksLikeGradleAfterEvaluateAlreadyEvaluated(String logText) {
  final String t = logText;
  return t.contains('Cannot run Project.afterEvaluate') &&
      t.contains('already evaluated');
}

/// Gradle OK but Flutter exits ≠0 because only `app-<flavor>-release.apk` exists.
bool failureLogLooksLikeFlutterApkFlavorBuiltButToolFailed(String logText) {
  final String t = logText.toLowerCase();
  return t.contains('gradle build failed to produce an .apk') ||
      t.contains('failed to produce an .apk');
}

/// Root `build.gradle.kts` used `compileSdk` on `BaseExtension` (invalid DSL).
bool failureLogLooksLikeAndroidCompileSdkKtsScriptError(String logText) {
  final String t = logText;
  return t.contains('Unresolved reference: compileSdk') &&
      t.contains('build.gradle.kts');
}

/// `verifyReleaseResources` / AppCompat theme missing (plugin compileSdk too low).
bool failureLogLooksLikeAndroidResourceLinkingAppCompat(String logText) {
  final String t = logText;
  if (!t.contains('Android resource linking failed') &&
      !t.contains('verifyReleaseResources')) {
    return false;
  }
  return t.contains('Base.V22.Theme.AppCompat') ||
      t.contains('flutter_inappwebview') ||
      t.contains('resource style/Base');
}

/// Java compile 1.8 vs Kotlin jvmTarget 21 (common plugin mismatch).
bool failureLogLooksLikeAndroidJvmTargetMismatch(String logText) {
  final String t = logText.toLowerCase();
  return t.contains('inconsistent jvm-target compatibility') ||
      t.contains('inconsistent jvm target compatibility') ||
      (t.contains('compileReleaseJavaWithJavac') &&
          t.contains('compileReleaseKotlin'));
}

/// AGP / Gradle plugin version skew (Flutter may suggest skip validation).
bool failureLogLooksLikeAndroidGradleDependencyValidation(String logText) {
  final String t = logText.toLowerCase();
  return t.contains('android-skip-build-dependency-validation') ||
      t.contains('gradle plugin version') ||
      t.contains('requires android gradle plugin') ||
      t.contains('minimum supported gradle version');
}

/// minSdk / compileSdk mismatch between plugins.
bool failureLogLooksLikeAndroidMinSdkConflict(String logText) {
  final String t = logText.toLowerCase();
  return t.contains('minsdkversion') ||
      t.contains('min_sdk_version') ||
      t.contains('uses-sdk:minsdkversion');
}

/// Generic Gradle plugin / dependency resolution failure.
bool failureLogLooksLikeAndroidGradlePluginConflict(String logText) {
  final String t = logText.toLowerCase();
  return t.contains('execution failed for task') ||
      t.contains('could not resolve') ||
      t.contains('gradle task assemblerelease failed');
}

/// Flutter finished but no release APK on disk (Gradle/config issue).
bool failureLogLooksLikeAndroidApkGradleNotProduced(String logText) {
  final String t = logText.toLowerCase();
  return t.contains('gradle build failed to produce an .apk') ||
      t.contains("failed to produce an .apk") ||
      t.contains('release apk not found') ||
      t.contains('apk 파일을 찾지 못했어요');
}

/// `flutter build appbundle` did not leave a release `.aab`.
bool failureLogLooksLikeAndroidAabGradleNotProduced(String logText) {
  final String t = logText.toLowerCase();
  return t.contains('release aab not found') ||
      t.contains('aab 파일을 찾지 못했어요') ||
      t.contains('failed to produce an .aab') ||
      t.contains('appbundle exit') ||
      (t.contains('app-release.aab') && t.contains('not found'));
}

/// `flutter build apk` without Android SDK / licenses on the Mac.
bool failureLogLooksLikeAndroidSdkMissing(String logText) {
  final String t = logText.toLowerCase();
  if (t.contains('android sdk') && t.contains('not found')) return true;
  if (t.contains('sdkmanager') || t.contains('cmdline-tools')) return true;
  if (t.contains('android licenses') || t.contains('license status unknown')) {
    return true;
  }
  if (t.contains('accept?') && t.contains('android-sdk')) return true;
  return t.contains('no installed build tools') ||
      t.contains('failed to find target with hash string');
}

/// One Kotlin compiler `Unresolved reference` diagnostic, with its location.
///
/// Parsed from lines like:
/// `e: file:///…/BlockingPlugin.kt:114:57 Unresolved reference 'REQUEST_VPN'.`
class KotlinUnresolvedRef {
  const KotlinUnresolvedRef({
    required this.symbol,
    required this.filePath,
    required this.line,
    required this.column,
  });

  final String symbol;
  final String filePath;
  final int line;
  final int column;

  /// `BlockingPlugin.kt` from the full path (for compact hints).
  String get fileName {
    final int slash = filePath.lastIndexOf('/');
    return slash >= 0 ? filePath.substring(slash + 1) : filePath;
  }

  /// `BlockingPlugin.kt:114` — clickable-ish location.
  String get location => '$fileName:$line';
}

/// Kotlin source failed to compile because it names a symbol that does not
/// exist (`Unresolved reference 'X'`), failing a Gradle `compileXxxKotlin`
/// task. This is target-app source, NOT a Delete Fix / toolchain problem — so
/// the only safe remedy is to surface the exact file:line:symbol and refuse to
/// install the stale APK (which the generator already does).
bool failureLogLooksLikeKotlinUnresolvedReference(String logText) {
  final String t = logText;
  if (!t.contains('Unresolved reference')) return false;
  final String lower = t.toLowerCase();
  // A Kotlin compiler diagnostic line, or the Gradle Kotlin task it fails.
  final bool kotlinDiag = RegExp(
    r'(?:^|\n)\s*e:\s+file://\S+\.kt:',
  ).hasMatch(t);
  final bool gradleKotlinTask =
      lower.contains('compilekotlin') ||
      RegExp(r'compile\w*kotlin').hasMatch(lower);
  return kotlinDiag || gradleKotlinTask;
}

/// Every `Unresolved reference 'X'` diagnostic in the log, in order, with the
/// `.kt` file path / line / column when present. May be empty even when
/// [failureLogLooksLikeKotlinUnresolvedReference] is true (e.g. the compiler
/// truncated locations) — callers must handle the empty case.
List<KotlinUnresolvedRef> extractKotlinUnresolvedReferences(String logText) {
  final RegExp re = RegExp(
    r"file://(\S+\.kt):(\d+):(\d+)\s+Unresolved reference '([^']+)'",
  );
  final List<KotlinUnresolvedRef> out = <KotlinUnresolvedRef>[];
  final Set<String> seen = <String>{};
  for (final RegExpMatch m in re.allMatches(logText)) {
    final String path = m.group(1)!;
    final int line = int.tryParse(m.group(2)!) ?? 0;
    final int col = int.tryParse(m.group(3)!) ?? 0;
    final String symbol = m.group(4)!;
    final String key = '$path:$line:$col:$symbol';
    if (!seen.add(key)) continue;
    out.add(
      KotlinUnresolvedRef(
        symbol: symbol,
        filePath: path,
        line: line,
        column: col,
      ),
    );
  }
  return out;
}

/// Heuristic: the unresolved Kotlin symbol is an Android activity-result
/// request code (e.g. `REQUEST_VPN`, `REQUEST_PICK`) that is used by
/// `startActivityForResult` / `onActivityResult` but never declared as a
/// `const val` in the class `companion object`. The most common, mechanical
/// cause of this failure class — worth calling out specifically.
bool kotlinUnresolvedRefLooksLikeMissingRequestCode(
  String logText,
  List<KotlinUnresolvedRef> refs,
) {
  if (refs.isEmpty) return false;
  final bool usesActivityResult =
      logText.contains('startActivityForResult') ||
      logText.contains('onActivityResult') ||
      logText.contains('requestCode');
  final bool requestNamed = refs.any(
    (KotlinUnresolvedRef r) => RegExp(
      r'^REQUEST_|_REQUEST$|_REQUEST_CODE$',
      caseSensitive: false,
    ).hasMatch(r.symbol),
  );
  return requestNamed && usesActivityResult;
}

/// Terminal sibling script: broken BSD `sed` on `project.pbxproj` (legacy scripts).
bool failureLogLooksLikeTerminalScriptSedBroken(String logText) {
  final String t = logText;
  return t.contains('bad flag in substitute command') &&
      (t.contains('sed:') || t.contains('PRODUCT_BUNDLE_IDENTIFIER'));
}

/// Cached iPhone build script generated before the `.trimRight()` fix had
/// an orphan `|| DELETEFIX_STATUS=$?` on its own line, which bash rejects
/// with `syntax error near unexpected token '||'`. The install/launch run
/// to completion first — this only surfaces *after* the app is already on
/// the phone, which makes users think the build failed.
bool failureLogLooksLikeOrphanOrSyntaxInCachedScript(String logText) {
  final String t = logText;
  final bool cacheCtx =
      t.contains('dev.rogan.deletefix') ||
      t.contains('iphone_build_') ||
      t.contains('term_build_') ||
      t.contains('mac_build_');
  return cacheCtx &&
      (t.contains("syntax error near unexpected token `||'") ||
          t.contains("syntax error near unexpected token `fi'") ||
          t.contains("syntax error near unexpected token `}'") ||
          t.contains('pub getfi') ||
          RegExp(r'^fifi$', multiLine: true).hasMatch(t));
}

/// [ProjectBuildFastPath.wrapPubGetLine] glued `fi` onto `pub get` (`pub getfi`)
/// because Dart multiline raw strings drop the first newline after `'''`.
bool failureLogLooksLikeFastPathFiGlueSyntax(String logText) {
  final String t = logText;
  return t.contains('pub getfi') ||
      RegExp(r'^fifi$', multiLine: true).hasMatch(t) ||
      (t.contains('DF_FP_SKIP_PUB_GET') &&
          t.contains("syntax error near unexpected token `}'")) ||
      (t.contains('fast-path fi 줄바꿈 복구') &&
          t.contains('EOL while scanning string literal')) ||
      (t.contains('preamble self-heal 실패') && t.contains('fast-path fi 복구 실패'));
}

/// Unified preamble self-heal reported it could not fix a stale cached script.
bool failureLogLooksLikePreambleSelfHealFailed(String logText) {
  final String t = logText;
  return t.contains('preamble self-heal 실패') ||
      t.contains('fast-path fi 복구 실패');
}

/// Stale script stamp-only path re-exec'd before banner moved after heal hub —
/// `▶ Delete Fix` startup lines appear twice at the top of the log.
bool failureLogLooksLikeDuplicateTerminalPreambleBanner(String logText) {
  const String needle = '▶ Delete Fix ·';
  final String head = logText.length > 2048
      ? logText.substring(0, 2048)
      : logText;
  if (!head.contains(needle)) return false;
  return head.split(needle).length > 2;
}

/// Stale preamble self-heal retried forever when embedded Python had a broken
/// literal newline instead of `chr(10)`.
bool failureLogLooksLikeFastPathFiSelfHealPythonLoop(String logText) {
  final String t = logText;
  return t.contains('fast-path fi 줄바꿈 복구') &&
      (t.contains('EOL while scanning string literal') ||
          t.split('fast-path fi 줄바꿈 복구').length > 3);
}

/// Xcode finished (`BUILD SUCCEEDED`) but the Delete Fix watchdog wrapper
/// called `/bin/wait` — not a real binary on macOS (`wait` is a builtin).
/// The user's app often built fine; only install/launch was skipped.
/// Stale Delete Fix waited for RAM before opening Terminal (pre immediate-launch).
bool failureLogLooksLikeTerminalRamWaitBeforeOpen(String logText) {
  final String t = logText;
  return t.contains('Terminal을 열기 전') && t.contains('메모리가 나올 때까지 대기');
}

bool failureLogLooksLikeBinWaitAfterBuildSucceeded(String logText) {
  final String t = logText;
  final bool built =
      t.contains('BUILD SUCCEEDED') || t.contains('** BUILD SUCCEEDED **');
  if (!built) return false;
  return t.contains('/bin/wait: No such file or directory') ||
      (t.contains('/bin/wait') &&
          (t.contains('No such file or directory') ||
              t.contains('command not found')));
}

/// Native Terminal script called `_df_progress_emit` during install but the
/// generator omitted [TerminalPhaseProgress] when preserve backup was off.
bool failureLogLooksLikeMissingProgressEmitHelper(String logText) {
  final String t = logText;
  if (!t.contains('_df_progress_emit')) return false;
  return t.contains('_df_progress_emit: command not found') ||
      (t.contains('command not found') &&
          t.contains('exit 127') &&
          (t.contains('term_build_') ||
              t.contains('_df_install_route_execute') ||
              t.contains('install-route')));
}

/// Native/Flutter Xcode build finished but devicectl install timed out or stalled.
bool failureLogLooksLikeInstallFailedAfterBuildSucceeded(String logText) {
  final String t = logText;
  final bool built =
      t.contains('BUILD SUCCEEDED') ||
      t.contains('** BUILD SUCCEEDED **') ||
      (t.contains('빌드 결과:') && t.contains('.app'));
  if (!built) return false;
  if (t.contains('폰에 설치 성공') ||
      t.contains('>> installed bundle id') ||
      t.contains('App installed:') ||
      t.contains('ios-deploy InstallComplete')) {
    return false;
  }
  return t.contains('iPhone 설치 실패') ||
      t.contains('설치 시간 초과') ||
      t.contains('install-route: devicectl 진행 없음');
}

/// Post-build verifier in the generated iPhone script aborted because the
/// built .app's CFBundleIdentifier didn't match the target — typically one
/// Runner config (Release vs Debug/Profile) drifted. The new sweep-all
/// alignment block handles this automatically; legacy cached scripts that
/// only checked the first config still hit it.
bool failureLogLooksLikeBuiltBundleMismatch(String logText) {
  final String t = logText;
  if (failureLogLooksLikeBuiltBundleQuoteArtifactMismatch(logText)) {
    return false;
  }
  return t.contains('FAIL: built bundle (') &&
      t.contains(') != target (') &&
      t.contains('Aborting install/launch');
}

/// False positive: built CFBundleIdentifier matched target but the verifier
/// kept literal shell quotes in `DF_TARGET_BUNDLE` (external Terminal path
/// used `"${DF_TARGET_BUNDLE:-'…'}"` inside double quotes).
bool failureLogLooksLikeBuiltBundleQuoteArtifactMismatch(String logText) {
  final String t = logText;
  if (!t.contains('FAIL: built bundle (') || !t.contains(') != target (')) {
    return false;
  }
  if (t.contains("!= target ('") || t.contains('>> target bundle id: \'')) {
    return true;
  }
  final RegExp failLine = RegExp(
    r'FAIL: built bundle \(([^)]+)\) != target \(([^)]+)\)',
  );
  final RegExpMatch? m = failLine.firstMatch(t);
  if (m == null) return false;
  final String built = m.group(1) ?? '';
  final String target = m.group(2) ?? '';
  final String stripped = target.startsWith("'") && target.endsWith("'")
      ? target.substring(1, target.length - 1)
      : target;
  return built.isNotEmpty && built == stripped && target != built;
}

/// Build + bundle verify passed but devicectl never ran — usually
/// `codesign | awk … exit` SIGPIPE under `set -o pipefail` right after
/// preserve-backup (Frameworks resign helper returned non-zero).

/// Legacy cached script had a broken quote-patch sed line in the preamble,
/// causing bash parse errors before real build steps start.
bool failureLogLooksLikeBrokenQuotedBundlePreamblePatch(String logText) {
  final String t = logText;
  return t.contains('syntax error near unexpected token `(') &&
      t.contains('cached script had quoted DF_TARGET_BUNDLE default');
}

/// [IosCoredeviceTunnelWarmup.bashHelperSnippet] is a Dart raw string — mistaken
/// `\$` escaping emitted literal `\$((_elapsed` into bash (arithmetic syntax error).
bool failureLogLooksLikeBashArithmeticDollarOverescape(String logText) {
  final String t = logText;
  final bool syntax =
      t.contains('syntax error near unexpected token `(`') ||
      t.contains('생성된 빌드 스크립트에 bash 문법 오류');
  final bool signature =
      t.contains(r'_elapsed=\$((_elapsed') ||
      (t.contains('_elapsed=') && t.contains(r'\$((_elapsed')) ||
      (t.contains('_df_devicectl_launch_bounded') &&
          t.contains(r'\$((_elapsed'));
  return syntax && signature;
}

/// `_df_progress_within_phase` divide-by-zero when `_max` is empty (stale guard).
bool failureLogLooksLikeProgressWithinPhaseDivisionByZero(String logText) {
  final String t = logText;
  return t.contains('division by 0') &&
      (t.contains('_start + (_elapsed * _span) / _max') ||
          t.contains('_df_progress_within_phase') ||
          t.contains('_df_progress_emit 정의 누락'));
}

/// ios-deploy got devicectl's human table mixed into `--id` (stdout leak).
bool failureLogLooksLikeIosDeployUdidTablePollution(String logText) {
  final String t = logText;
  if (t.contains('ios-deploy UDID 정리')) return true;
  if (!t.contains('ios-deploy') || !t.contains('Waiting for iOS device')) {
    return false;
  }
  return t.contains('ios-deploy:') &&
      t.contains('UDID:') &&
      t.contains('Identifier') &&
      t.contains('Hostname');
}

bool failureLogLooksLikeInstallSkippedAfterPreserveBackup(String logText) {
  final String t = logText;
  if (!t.contains('OK: built bundle matches target')) return false;
  if (!t.contains('설치 B: devicectl') &&
      !t.contains('--- 설치 B: devicectl ---')) {
    return false;
  }
  if (t.contains('installed bundle id (per devicectl)')) return false;
  if (t.contains('FAIL: devicectl install')) return false;
  if (t.contains('App installed:')) return false;
  return t.contains('앱 데이터 백업 시도') ||
      t.contains('devicectl device install app →');
}

/// Legacy cached script aborted because cwd had a comma or space and the
/// older guard could not self-heal (no `DELETEFIX_MIRROR_ROOT` env var and
/// no on-the-fly mirror creation). The new guard in
/// [IosTerminalRecipeGuard.bashPathGuardAfterCd] auto-creates a symlink
/// mirror; old scripts won't.
bool failureLogLooksLikeUnsafePathLegacyGuard(String logText) {
  final String t = logText;
  return t.contains('FAIL: 프로젝트 경로에 쉼표 또는 공백') ||
      (t.contains('경로 검사 실패') && !t.contains('Delete Fix 미러 자동 생성'));
}

/// "Mac" tab script ran but the project is a VPN / Network Extension that
/// can only build for iOS, so Delete Fix transparently redirected the build
/// to `generic/platform=iOS` and installed on the connected iPhone. This
/// looks like a *success* (exit 0), but users frequently misread it as
/// "downloaded a Mac app to my iPhone." Pattern is true when both signals
/// are present: the Mac script header and the iPhone install marker.
bool successLogLooksLikeMacTabHijackedToIos(String logText) {
  final String t = logText;
  final bool macTab =
      t.contains('Mac release build (Terminal)') || t.contains('Mac 빌드 스크립트');
  final bool iosRedirect =
      t.contains('iOS 전용') && t.contains('generic/platform=iOS');
  final bool installed =
      t.contains('App installed:') || t.contains('Launched application with');
  return macTab && iosRedirect && installed;
}

/// Native iPhone flow fully succeeded, but users can misread the result as
/// "nothing happened" when the app exits quickly or does not stay foreground.
bool successLogLooksLikeIosInstallAndLaunchSucceeded(String logText) {
  final String t = logText;
  final bool nativePath =
      t.contains('iPhone build & install (Terminal)') &&
      t.contains('네이티브 Xcode Terminal');
  final bool built = t.contains('** BUILD SUCCEEDED **');
  final bool installed =
      t.contains('App installed:') &&
      t.contains('installed bundle id (per devicectl)');
  final bool launched =
      t.contains('Launched application with') &&
      t.contains('OK: app launched on device');
  return nativePath && built && installed && launched;
}

/// zsh broke on pasted Android recipe (paths with `()` or bad quotes).
bool failureLogLooksLikeZshAndroidRecipePasteFailure(String logText) {
  final String t = logText;
  if (t.contains('zsh: no matches found') &&
      (t.contains('카톡용') ||
          t.contains('Delete Fix Android') ||
          t.contains('.apk'))) {
    return true;
  }
  if (t.contains('zsh: missing end of string')) {
    return t.contains('flutter') ||
        t.contains('build apk') ||
        t.contains('Delete Fix Android');
  }
  if (t.contains('command not found: #') &&
      (t.contains('build apk') || t.contains('카톡용'))) {
    return true;
  }
  if (t.contains('unknown file attribute') &&
      (t.contains('Android APK') || t.contains('flutter'))) {
    return true;
  }
  return false;
}

/// Terminal closed before a normal Flutter iOS build line appeared.
bool failureLogLooksLikeTerminalBuildExitedEarly(String logText) {
  if (!logText.contains('[Process completed]') &&
      !logText.contains('Process completed')) {
    return false;
  }
  if (logText.contains('Built build/ios/iphoneos') ||
      logText.contains('Xcode build done') ||
      logText.contains('✓ 빌드·설치가 완료')) {
    return false;
  }
  return !logText.contains('flutter build ios') &&
      !logText.contains('xcodebuild');
}

/// Install succeeded (`bundleID` parsed) but script ended with exit 141.
/// Typical cause: legacy `grep | head` parsing under `set -euo pipefail`
/// where `grep` receives SIGPIPE after `head` exits.
bool failureLogLooksLikeInstallParseSigpipe141(String logText) {
  final String t = logText;
  final bool installed =
      t.contains('installed bundle id (per devicectl):') ||
      t.contains('App installed:');
  if (!installed) return false;
  return t.contains('종료 (exit 141)') ||
      t.contains('exit 141') ||
      t.contains('SIGPIPE');
}

/// User reports schedules/settings wiped after rebuild — common causes in log.
bool failureLogLooksLikeIosAppDataWipeRisk(String logText) {
  final String t = logText;
  if (t.contains('Survival backup: fresh install → restore')) return true;
  if (t.contains('Checkpoint restore:')) return true;
  if (t.contains('DELETEFIX_USE_FLUTTER_INSTALL=1')) return true;
  if (t.contains('flutter install') && t.contains('uninstall')) return true;
  if (t.contains('기존 설치 제거') || t.contains('uninstall app')) {
    return t.contains('Delete Fix self-heal');
  }
  if (t.contains('신규 설치로 진행') && t.contains('백업 불가')) return true;
  if (failureLogLooksLikeFalseInstalledBuildPollution(t)) return true;
  return false;
}

/// devicectl `device info apps` table leaked into build probe → false mismatch
/// uninstall wiped user data even though built==installed (e.g. 204).
bool failureLogLooksLikeFalseInstalledBuildPollution(String logText) {
  final String t = logText;
  if (!t.contains('설치 후 빌드 버전 불일치 감지')) return false;
  return t.contains('Acquired tunnel connection to device') ||
      t.contains('Apps installed:') ||
      t.contains('installed(raw)=');
}

/// Terminal / xcodebuild used ad-hoc `CODE_SIGN_IDENTITY=-` on a target that
/// needs Network Extension / VPN / DNS Proxy entitlements (VeilDNSProxy 등).
bool failureLogLooksLikeAdHocSigningConflictsWithEntitlements(String logText) {
  final String t = logText.toLowerCase();
  final bool adHoc =
      t.contains('code_sign_identity=-') ||
      t.contains('code sign identity: -') ||
      t.contains('codesigningidentity = "-"');
  if (!adHoc) {
    if (!failureLogLooksLikeNetworkExtensionSigningFailure(logText)) {
      return false;
    }
  }
  return failureLogLooksLikeNetworkExtensionSigningFailure(logText) ||
      (adHoc &&
          (t.contains('provisioning profile') ||
              t.contains('entitlement') ||
              t.contains('requires a development team') ||
              t.contains('signing certificate') ||
              t.contains('not entitled') ||
              t.contains('network extension')));
}

/// VPN / DNS Proxy / packet-tunnel extension signing errors (with or without
/// explicit ad-hoc identity in the log).
bool failureLogLooksLikeNetworkExtensionSigningFailure(String logText) {
  final String t = logText.toLowerCase();
  if (t.contains('network extension') &&
      (t.contains('provisioning') ||
          t.contains('entitlement') ||
          t.contains('signing') ||
          t.contains('profile'))) {
    return true;
  }
  if (t.contains('packet-tunnel') || t.contains('dns proxy')) {
    return t.contains('error') ||
        t.contains('failed') ||
        t.contains('requires');
  }
  if (t.contains('veildns') || t.contains('dnsproxy')) {
    return t.contains('codesign') ||
        t.contains('signing') ||
        t.contains('provisioning');
  }
  return false;
}

/// `xcodebuild -destination platform=macOS` but compile log shows iPhoneOS SDK
/// / Release-iphoneos (iOS-only Xcode project).
bool failureLogLooksLikeMacDestinationButIosSdk(String logText) {
  final String t = logText.toLowerCase();
  final bool macDest =
      logText.contains('platform=macOS') ||
      logText.contains('platform=macos') ||
      logText.contains('-destination "platform=macOS"') ||
      logText.contains('Mac release build');
  if (!macDest) return false;
  final bool iosArtifact =
      logText.contains('iPhoneOS.platform') ||
      logText.contains('Release-iphoneos') ||
      logText.contains('Debug-iphoneos') ||
      (logText.contains('iphoneos') && logText.contains('** BUILD FAILED **'));
  if (iosArtifact) return true;
  return t.contains('incorrect executable format') &&
      (logText.contains('Release-iphoneos') || logText.contains('Mac 실행:'));
}

/// Xcode: no Development Team on target (native Swift or Runner).
bool failureLogLooksLikeXcodeDevelopmentTeamMissing(String logText) {
  final String t = logText.toLowerCase();
  return t.contains('requires a development team') ||
      t.contains('requires signing with a development certificate') ||
      (t.contains('signing for') && t.contains('development team')) ||
      logText.contains('No Accounts: Add a new account');
}

/// Xcode account not signed in (Settings → Accounts).
bool failureLogLooksLikeIosNoXcodeAccount(String logText) =>
    logText.contains('No Accounts: Add a new account');

bool failureLogLooksLikeIosProfileCertificateMismatch(String logText) => RegExp(
  r'Provisioning profile[^\r\n]+(?:doesn.t include|does not include) signing certificate',
  caseSensitive: false,
).hasMatch(logText);

/// Default Web Browser entitlement blocked until Apple approves the capability.
bool failureLogLooksLikeIosDefaultWebBrowserEntitlementBlock(String logText) {
  if (logText.contains('Default Web Browser capability')) return true;
  if (logText.contains('com.apple.developer.web-browser')) return true;
  return logText.contains('requires approval from Apple') &&
      logText.contains('web-browser');
}

/// Wildcard or stale profile missing App Groups for extension entitlements.
bool failureLogLooksLikeIosAppGroupsProvisioningMismatch(String logText) {
  if (logText.contains("doesn't include the App Groups capability")) {
    return true;
  }
  if (logText.contains('com.apple.security.application-groups entitlement')) {
    return true;
  }
  return logText.contains('App Group') &&
      logText.contains('Provisioning profile');
}

/// Apple Developer Program License Agreement not yet accepted — blocks automatic
/// profile regeneration. Must be accepted at developer.apple.com before Xcode
/// can update provisioning profiles for any capability.
bool failureLogLooksLikePlaUpdateRequired(String logText) {
  if (logText.contains('PLA Update available')) return true;
  if (logText.contains('agree to the latest Program License Agreement')) {
    return true;
  }
  return logText.contains(
    'Program License Agreement in your developer account',
  );
}

/// Provisioning profile missing HomeKit capability — typically PLA not accepted
/// (blocks profile regeneration) or the App ID lacks the HomeKit entitlement.
bool failureLogLooksLikeHomeKitProvisioningMismatch(String logText) {
  if (logText.contains("doesn't include the HomeKit capability")) return true;
  return logText.contains('com.apple.developer.homekit') &&
      logText.contains("doesn't include");
}

/// Provisioning profile missing Time Sensitive Notifications capability.
bool failureLogLooksLikeTimeSensitiveProvisioningMismatch(String logText) {
  if (logText.contains(
    "doesn't include the Time Sensitive Notifications capability",
  )) {
    return true;
  }
  return logText.contains(
        'com.apple.developer.usernotifications.time-sensitive',
      ) &&
      logText.contains("doesn't include");
}

/// AlarmKit entitlement present locally but missing on Developer portal App ID.
bool failureLogLooksLikeAlarmKitEntitlementMismatch(String logText) {
  if (logText.contains('com.apple.developer.alarmkit')) return true;
  final String lower = logText.toLowerCase();
  return lower.contains('alarmkit') &&
      (lower.contains('not found') ||
          lower.contains('not a valid entitlement') ||
          lower.contains("doesn't include"));
}

/// `receive_sharing_intent` + Share Extension: `addApplicationDelegate` forbidden.
bool failureLogLooksLikeReceiveSharingIntentExtensionPlugin(String logText) {
  final String t = logText;
  if (!t.contains('addApplicationDelegate')) return false;
  if (!t.contains('application extensions')) return false;
  if (t.contains('SwiftReceiveSharingIntentPlugin')) return true;
  if (t.contains('receive_sharing_intent')) return true;
  return t.contains('Swift Compiler Error') &&
      t.contains('Disallowed in plugins');
}

/// Umbrella: entitlement/capability vs provisioning profile signing failures.
bool failureLogLooksLikeIosEntitlementProvisioningMismatch(String logText) {
  if (failureLogLooksLikeIosNoXcodeAccount(logText)) return true;
  if (failureLogLooksLikeIosDefaultWebBrowserEntitlementBlock(logText)) {
    return true;
  }
  if (failureLogLooksLikeIosAppGroupsProvisioningMismatch(logText)) return true;
  if (failureLogLooksLikePlaUpdateRequired(logText)) return true;
  if (failureLogLooksLikeHomeKitProvisioningMismatch(logText)) return true;
  if (failureLogLooksLikeTimeSensitiveProvisioningMismatch(logText))
    return true;
  if (failureLogLooksLikeAlarmKitEntitlementMismatch(logText)) return true;
  if (logText.contains('problem signing your application')) return true;
  return logText.contains('Entitlement') &&
      logText.contains('requires approval from Apple');
}

/// Legacy Delete Fix native Terminal script used `YOUR.app` placeholder path.
bool failureLogLooksLikeTerminalNativeYourAppPlaceholder(String logText) {
  return logText.contains('YOUR.app') ||
      logText.contains('Release-iphoneos/YOUR.app');
}

/// Install failed because `.app` never existed (build failed or wrong path).
bool failureLogLooksLikeCoreDeviceMissingBuiltApp(String logText) {
  if (!logText.contains('CoreDeviceError')) return false;
  return logText.contains("couldn't be opened because it doesn't exist") ||
      logText.contains('doesn\'t exist') &&
          logText.contains('NSCocoaErrorDomain');
}

/// `flutter install -d …` could not resolve a physical device (ID mismatch).
bool failureLogLooksLikeFlutterInstallNoMatchingIosDevice(String logText) {
  final String t = logText.toLowerCase();
  final bool noDev =
      t.contains('no supported devices found') ||
      t.contains('no target device found');
  if (!noDev) return false;
  return t.contains('flutter') &&
      (t.contains('ios') ||
          t.contains('iphone') ||
          (!t.contains('android') && !t.contains('arm64')));
}

/// Android: adb sees device but `flutter install` / `flutter devices` mismatch.
bool failureLogLooksLikeFlutterInstallNoMatchingAndroidDevice(String logText) {
  final String t = logText.toLowerCase();
  final bool noDev =
      t.contains('no supported devices found') ||
      t.contains('no target device found');
  if (!noDev) return false;
  return t.contains('flutter') &&
      (t.contains('android') || t.contains('arm64') || t.contains('adb'));
}

/// Android alarm app: POST_NOTIFICATIONS denied on device after install.
bool failureLogLooksLikeAndroidAlarmPostNotificationsDenied(String logText) {
  final String t = logText;
  if (!t.contains('POST_NOTIFICATIONS')) return false;
  return t.contains('미허용') ||
      t.contains('granted=false') ||
      t.contains('알람이 안 울릴') ||
      (t.contains('WARN') && t.contains('POST_NOTIFICATIONS'));
}

/// Terminal emitted `[SOP 5]` alarm reliability audit block.
bool failureLogLooksLikeAndroidAlarmReliabilityAudit(String logText) {
  return logText.contains('Android 알람 신뢰도 점검') || logText.contains('[SOP 5]');
}

/// Terminal stuck in `30s 대기 (is-build-busy)` loop (self-match or stale jobStatus).
bool failureLogLooksLikeAndroidBuildBusyWaitStuck(String logText) {
  final String t = logText;
  if (t.contains('30s 대기 (is-build-busy)')) return true;
  if (t.contains('다른 빌드/설치 진행 중') &&
      t.contains('is-build-busy') &&
      !t.contains('90s')) {
    return true;
  }
  return false;
}

/// Concurrent Isle/iOS + Android Gradle on same Mac (is-build-busy / flutter build).
bool failureLogLooksLikeAndroidBuildBusyConflict(String logText) {
  final String t = logText;
  if (t.contains('busy: flutter build') ||
      t.contains('busy: xcodebuild') ||
      t.contains('busy: other term_build_') ||
      t.contains('busy: other term_apk_') ||
      t.contains('busy: Delete Fix Terminal')) {
    return true;
  }
  if (t.contains('is-build-busy') && t.contains('30s 대기')) return true;
  if (t.contains('Gradle task assembleRelease failed') && t.contains('busy:')) {
    return true;
  }
  return false;
}

/// Android Terminal exited during SOP busy-wait (user closed tab or stale iOS shell).
bool failureLogLooksLikeAndroidBuildBusyWaitAborted(String logText) {
  final String t = logText;
  if (!t.contains('15s 대기') || !t.contains('/90s')) return false;
  if (t.contains('[SOP 1]') ||
      t.contains('flutter build apk') ||
      t.contains('adb guaranteed install')) {
    return false;
  }
  return t.contains('busy: other term_build_') ||
      t.contains('busy: other term_apk_') ||
      t.contains('busy: xcodebuild') ||
      t.contains('busy: flutter build');
}

/// Mac Terminal: xcodebuild succeeded but `open` targeted wrong `.app` name
/// (`pubspec` name vs Xcode `PRODUCT_NAME`, or DerivedData vs `build/macos`).
bool failureLogLooksLikeMacAppBundlePathMismatch(String logText) {
  if (!logText.contains('does not exist')) return false;
  if (!logText.contains('.app')) return false;
  final bool macCtx =
      logText.contains('build/macos') ||
      logText.contains('Mac release build') ||
      logText.contains('mac_build_') ||
      logText.contains('CutSync') ||
      logText.contains('** BUILD SUCCEEDED **');
  if (!macCtx) return false;
  return logText.contains('Build/Products/Release') ||
      logText.contains('term_build_');
}

/// Mac deploy: `/Applications/` copy finished but installed build ≠ new artifact.
bool failureLogLooksLikeMacDeployBuildNumberMismatch(String logText) {
  if (!logText.contains('Mac release build')) return false;
  if (!logText.contains('설치된 빌드 번호가 새 산출물과 다릅니다')) return false;
  return logText.contains('자동 배포') || logText.contains('자동 설치 파이프라인');
}

/// Delete Fix UI lag / freeze episode captured in-app.
bool failureLogLooksLikeUiLagEpisode(String logText) {
  final String t = logText;
  if (t.contains('lag_events.jsonl')) return true;
  if (t.contains('lag_report_latest.json')) return true;
  if (t.contains('=== Delete Fix — 렉 / UI 응답 지연 리포트 ===')) return true;
  if (t.contains('unexpected_jank') && t.contains('peakFrameMs')) return true;
  if (t.contains('ui_lag') && t.contains('episode=')) return true;
  return false;
}

/// xcodebuild waited for a physical device and timed out (`Device is busy`).
/// Blueprint fix: `generic/platform=iOS` build + separate `devicectl install`.
bool failureLogLooksLikeXcodebuildDeviceBusyConnecting(String logText) {
  final String t = logText;
  if (t.contains('Device is busy') &&
      (t.contains('Connecting') || t.contains('(Connecting)'))) {
    return true;
  }
  if (t.contains('Timed out waiting for') &&
      t.contains('device') &&
      t.contains('xcodebuild')) {
    return true;
  }
  return t.contains('Unable to find a destination matching') &&
      t.contains('platform:iOS') &&
      t.contains('arch:arm64');
}

/// User must trust the developer certificate on the iPhone.
bool failureLogLooksLikeUntrustedDeveloperOnDevice(String logText) {
  final String t = logText.toLowerCase();
  return t.contains('untrusted developer') ||
      t.contains('developer app 신뢰') ||
      (t.contains('integrity could not be verified') && t.contains('install'));
}

/// Native XcodeGen project (RiseSync 등) — blueprint guidance applies.
bool failureLogLooksLikeNativeXcodegenProject(String logText) {
  final String t = logText;
  return t.contains('project.yml') ||
      t.contains('xcodegen generate') ||
      t.contains('blueprint · generic/platform=iOS') ||
      t.contains('RiseSync') ||
      t.contains('com.rogan.risesync');
}

/// Standalone-launch (home-screen tap, no Xcode/debugger attached) of a
/// **debug**-mode Flutter `.app` fails: iOS blocks the ptrace-based ancestry
/// check Flutter's engine needs, so it dies right after splash with
/// `Cannot create a FlutterEngine instance in debug mode without Flutter
/// tooling or Xcode` (+ `launchd(1) deny(1) system-debug children`).
/// Not a code bug — the installed build is the wrong mode for standalone
/// use. Fix: rebuild/install **release** (or `flutter run --profile` while
/// attached) instead of a bare `flutter build ios --debug` artifact.
bool failureLogLooksLikeStandaloneDebugFlutterEngineLaunchFail(String logText) {
  // Device log transports may wrap one diagnostic across multiple lines or
  // vary capitalization. Normalize only whitespace/case; keep the complete
  // diagnostic phrases so unrelated Flutter crashes do not trigger reinstall.
  final String t = logText.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final bool engineDebugRefusal = t.contains(
    'cannot create a flutterengine instance in debug mode without flutter '
    'tooling or xcode',
  );
  final bool sandboxDebugDeny = t.contains(
    'system policy: launchd(1) deny(1) system-debug children',
  );
  return engineDebugRefusal || sandboxDebugDeny;
}

/// `flutter build ios` tool crash: flutter_tools tries to delete a stale
/// build-output directory (e.g. `build/ios/iphoneos/Runner.app`) right
/// before re-populating it, and — if a previous run (or `rm -rf`/Finder)
/// already removed it — `Directory.deleteSync()` throws ENOENT instead of
/// treating "already gone" as success, crashing the whole `flutter build`
/// invocation with a GitHub `tool_crash` report link. Purely transient /
/// non-deterministic (TOCTOU race in `buildXcodeProject`, `mac.dart:327`);
/// there is nothing to repair — a bare retry almost always succeeds.
bool failureLogLooksLikeFlutterToolCrashDeletionRace(String logText) {
  final String t = logText;
  if (!t.contains('FileSystemException')) return false;
  if (!(t.contains('Deletion failed') || t.contains('deleteSync'))) {
    return false;
  }
  return t.contains('errno = 2') ||
      t.contains('No such file or directory') ||
      t.contains('buildXcodeProject');
}

/// HealthKit/HomeKit provisioning on a dev cert — suggest test entitlements.
bool failureLogLooksLikeNativeEntitlementProvisioningBlock(String logText) {
  final String t = logText;
  if (!t.contains('Provisioning profile') &&
      !t.contains('provisioning profile')) {
    return false;
  }
  return t.contains('HealthKit') ||
      t.contains('HomeKit') ||
      t.contains('Time Sensitive') ||
      t.contains('com.apple.developer.healthkit');
}
