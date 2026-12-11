import 'apple_build_platform_probe.dart';
import 'apple_signing_requirements.dart';
import 'native_apple_build.dart';
import 'native_terminal_build_destination.dart';

/// Resolved `xcodebuild` flags for a native Apple project (Terminal + in-app).
class AppleXcodebuildPlan {
  const AppleXcodebuildPlan({
    required this.destinationArg,
    required this.useAdHocSigning,
    required this.signing,
    required this.platform,
    required this.terminalEchoLines,
    required this.preflightSeverity,
    required this.buildDestination,
  });

  /// e.g. `platform=macOS` or `generic/platform=iOS`
  final String destinationArg;

  /// When false, omit `CODE_SIGN_IDENTITY=-` and use Xcode automatic signing.
  final bool useAdHocSigning;

  final AppleSigningRequirementsReport signing;
  final AppleBuildPlatformReport platform;
  final List<String> terminalEchoLines;
  final AppleXcodebuildPreflightSeverity preflightSeverity;
  final NativeTerminalBuildDestination buildDestination;

  bool get hasBlockingIssue =>
      preflightSeverity == AppleXcodebuildPreflightSeverity.blocking;

  bool get targetsIosDevice =>
      buildDestination == NativeTerminalBuildDestination.iosDevice ||
      destinationArg.contains('iOS');
}

enum AppleXcodebuildPreflightSeverity { ok, warn, blocking }

abstract final class AppleXcodebuildPolicy {
  AppleXcodebuildPolicy._();

  static Future<AppleXcodebuildPlan> planForNativeProject({
    required String projectRoot,
    required NativeXcodeLayout layout,
    NativeTerminalBuildDestination destination =
        NativeTerminalBuildDestination.iosDevice,
  }) async {
    final AppleSigningRequirementsReport signing =
        await AppleSigningRequirementsProbe.probe(projectRoot);
    final AppleBuildPlatformReport platform =
        await AppleBuildPlatformProbe.probe(
      projectRoot: projectRoot,
      layout: layout,
    );

    final bool forceMac =
        destination == NativeTerminalBuildDestination.macHost;
    final bool forceIos =
        destination == NativeTerminalBuildDestination.iosDevice;

    final bool iosOnlyProject = platform.macDestinationLikelyWrong;

    final bool preferIos = !forceMac &&
        (platform.shouldPreferIosDeviceDestination ||
            (signing.blocksAdHocSigning &&
                platform.primary != ApplePrimaryPlatform.macos));

    // Mac tab on an iOS-only tree must not pass `platform=macOS` — Xcode still
    // emits Release-iphoneos and `open` fails with "incorrect executable format".
    final bool useIosDestination = forceIos ||
        (forceMac && iosOnlyProject) ||
        (!forceMac && preferIos);

    final String destinationArg = useIosDestination
        ? 'generic/platform=iOS'
        : 'platform=macOS';

    final bool useAdHoc =
        !useIosDestination && !signing.blocksAdHocSigning && !forceIos;

    final List<String> echoes = <String>[];
    var severity = AppleXcodebuildPreflightSeverity.ok;

    // Self-healing: when the Mac tab is firing on an iOS-only project (VPN /
    // Network Extension), users have repeatedly mis-read the result as
    // "downloaded a Mac app to my iPhone." The redirect was buried in a
    // stream of dim `▌` diagnostics. Hoist it into a top headline block so
    // the FIRST thing they see makes the iPhone install explicit.
    if (forceMac &&
        layout.projectPath != null &&
        !layout.hasWorkspace &&
        platform.primary == ApplePrimaryPlatform.macos) {
      final String name = layout.projectPath!.split('/').last;
      echoes.add(
        '▌ **Mac 타깃** — `$name` (같은 폴더의 iOS 워크스페이스 대신 macOS 전용 프로젝트를 빌드합니다).',
      );
    }

    if (forceMac && iosOnlyProject) {
      echoes.add('');
      echoes.add('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
      echoes.add(
        '⚠️  Mac 탭이지만 이 프로젝트는 **iOS 전용** (VPN / Network Extension)',
      );
      echoes.add(
        '    → Mac `.app` 으로는 실행 불가 · **iPhone 에 설치** 합니다.',
      );
      echoes.add(
        '    → USB iPhone 미연결 시 빌드만 하고 설치는 건너뜁니다.',
      );
      echoes.add('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
      echoes.add('');
    }

    echoes.add(
      'Delete Fix · 서명/플랫폼 자동 진단: ${signing.koSummaryOneLine()}',
    );

    if (forceMac) {
      if (iosOnlyProject) {
        // The dim hint stream still echoes the redirect for log scraping,
        // but the user already saw the headline block above.
        echoes.add(
          '▌ **iOS 전용** — Mac 탭이지만 `generic/platform=iOS` 로 빌드합니다 '
          '(Mac `.app` 실행 불가).',
        );
        echoes.add(
          '▌ USB iPhone 연결 시 빌드 후 **자동 설치·실행**을 시도합니다. '
          '폰이 없으면 **iPhone 탭 → 재설치** 를 사용하세요.',
        );
        if (severity == AppleXcodebuildPreflightSeverity.ok) {
          severity = AppleXcodebuildPreflightSeverity.warn;
        }
      } else {
        echoes.add(
          '▌ **Mac 탭** — `platform=macOS` (iPhone 자동 설치·iOS destination 전환 없음).',
        );
      }
      if (!iosOnlyProject &&
          signing.blocksAdHocSigning &&
          platform.primary == ApplePrimaryPlatform.ios) {
        echoes.add(
          '▌ VPN/DNS 확장이 있어요 — Xcode Team 서명·유료 Developer Program 을 '
          '확인하세요.',
        );
        if (severity == AppleXcodebuildPreflightSeverity.ok) {
          severity = AppleXcodebuildPreflightSeverity.warn;
        }
      }
    } else {
      echoes.add('▌ ${platform.koDestinationHint()}');
    }

    if (signing.blocksAdHocSigning) {
      if (!forceMac) {
        severity = AppleXcodebuildPreflightSeverity.blocking;
      }
      echoes.add(
        '▌ VPN/DNS/Network Extension — CODE_SIGN_IDENTITY=- 를 쓰지 않습니다. '
        'Xcode → 각 타깃 → Signing & Capabilities → Team · 자동 서명.',
      );
      if (signing.needsPaidDeveloperProgram) {
        echoes.add(
          '▌ Personal Team(무료)으로는 Network Extension 프로비저닝이 거절될 수 '
          '있어요 — Apple Developer Program(연 \$99) 확인.',
        );
      }
      for (final AppleSigningRestrictionFinding f
          in signing.networkExtensionFindings.take(3)) {
        final String base = f.sourcePath.replaceFirst('$projectRoot/', '');
        echoes.add('▌   · $base');
      }
    }

    if (platform.macDestinationLikelyWrong && !preferIos && !forceMac) {
      severity = AppleXcodebuildPreflightSeverity.blocking;
      echoes.add(
        '▌ iOS 전용 프로젝트인데 macOS destination 을 쓰면 '
        'iPhoneOS SDK 로 섞여 빌드가 실패할 수 있어요.',
      );
    }

    if (forceIos && preferIos && platform.macDestinationLikelyWrong) {
      echoes.add(
        '▌ → iOS 기기용 destination (`generic/platform=iOS`) 으로 빌드합니다.',
      );
      if (severity == AppleXcodebuildPreflightSeverity.ok) {
        severity = AppleXcodebuildPreflightSeverity.warn;
      }
    }

    return AppleXcodebuildPlan(
      destinationArg: destinationArg,
      useAdHocSigning: useAdHoc,
      signing: signing,
      platform: platform,
      terminalEchoLines: echoes,
      preflightSeverity: severity,
      buildDestination: destination,
    );
  }

  /// Tail of `xcodebuild` args after scheme/configuration/destination/dd.
  static List<String> xcodebuildSigningAndBuildTail(AppleXcodebuildPlan plan) {
    return <String>[
      '-allowProvisioningUpdates',
      '-allowProvisioningDeviceRegistration',
      if (plan.useAdHocSigning) 'CODE_SIGN_IDENTITY=-',
      'build',
    ];
  }

  static List<String> fullNativeReleaseArgs({
    required NativeXcodeLayout layout,
    required String scheme,
    required String derivedDataPath,
    required AppleXcodebuildPlan plan,
  }) {
    return <String>[
      if (layout.hasWorkspace) ...<String>['-workspace', layout.workspacePath!],
      if (!layout.hasWorkspace && layout.projectPath != null)
        ...<String>['-project', layout.projectPath!],
      '-scheme',
      scheme,
      '-configuration',
      'Release',
      '-destination',
      plan.destinationArg,
      '-derivedDataPath',
      derivedDataPath,
      ...xcodebuildSigningAndBuildTail(plan),
    ];
  }
}
