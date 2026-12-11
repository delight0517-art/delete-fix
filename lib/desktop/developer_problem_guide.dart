import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'developer_problem_report.dart';
import 'failure_patterns.dart';
import 'ios_entitlement_provisioning_fix.dart';
import 'jobs.dart';

/// Classifies build/signing failures and attaches friendly UI guidance to [Job].
abstract final class DeveloperProblemGuide {
  DeveloperProblemGuide._();

  static void attachToJob(Job job, String logText) {
    final String? projectRoot = inferProjectRootFromJobLogLines(job.log);
    final DeveloperProblemReport? report = classify(
      logText: logText,
      projectRoot: projectRoot,
    );
    if (report == null) return;

    job.setDeveloperProblemReport(report);

    if (job.failureGuide == null) {
      final FailureGuide? guide = _failureGuideFor(report, projectRoot);
      if (guide != null) job.setFailureGuide(guide);
    }

    _ensureActions(job, report, projectRoot);
  }

  static DeveloperProblemReport? classify({
    required String logText,
    String? projectRoot,
    bool? appleApiReady,
  }) {
    // A missing GUI account can accompany a stale profile even when API access works.
    if (failureLogLooksLikeIosProfileCertificateMismatch(logText)) {
      return DeveloperProblemReport(
        kind: DeveloperProblemKind.profileCertificateMismatch,
        headlineKo: '프로파일과 개발 인증서가 맞지 않아요',
        summaryKo:
            '이 앱의 프로비저닝 프로파일에 현재 서명 인증서가 포함되지 않아 설치용 빌드가 멈췄어요. '
            '${appleApiReady == true
                ? '저장된 Apple API 연결은 정상입니다.'
                : appleApiReady == false
                ? '저장된 Apple API 연결 확인에 성공하지 못했어요.'
                : '먼저 아래 「Apple 연결 확인」을 눌러 기존 연결을 확인하세요.'}',
        isCodeBug: false,
        steps: <DeveloperProblemManualStep>[
          DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.mustDo,
            titleKo: appleApiReady == true
                ? '기존 연결로 프로파일 갱신'
                : 'Apple 서명 연결 확인',
            bodyKo: appleApiReady == true
                ? '현재 앱·iPhone·개발 인증서를 포함한 프로파일로 갱신하고 API 인증 빌드 경로로 다시 빌드하세요.'
                : '저장된 API 연결을 먼저 확인하세요. 사용할 수 없다면 Xcode → Settings → Accounts에서 기존 Apple 계정에 로그인하세요.',
          ),
          const DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.mustDo,
            titleKo: '서명 검증 후 업데이트 설치',
            bodyKo:
                '다시 빌드한 앱의 서명과 버전을 확인한 뒤 설치하세요. 기존 인증서를 폐기하거나 앱을 삭제할 필요는 없어요.',
          ),
          if (failureLogLooksLikeNativeEntitlementProvisioningBlock(logText))
            const DeveloperProblemManualStep(
              kind: DeveloperProblemStepKind.mustDo,
              titleKo: 'HealthKit 프로파일 권한 확인',
              bodyKo:
                  'Xcode에서 iOS 앱과 관련 확장 타깃의 Signing & Capabilities를 확인하세요. '
                  'HealthKit이 필요한 앱이면 Apple Developer의 해당 App ID에 권한을 켜고 '
                  'Automatically manage signing으로 프로파일을 다시 만들어요. '
                  '기능에 필요하지 않은 권한인지 확인되기 전에는 entitlements를 지우지 마세요.',
            ),
          if (logText.contains('Multiple commands produce') &&
              logText.contains('Release-watchos/.app'))
            const DeveloperProblemManualStep(
              kind: DeveloperProblemStepKind.mustDo,
              titleKo: '중복 watchOS 산출물 오류도 해결',
              bodyKo:
                  '서명과 별개로 여러 Xcode 타깃이 `Release-watchos/.app`을 같은 경로에 만들고 있어요. '
                  'Xcode Report Navigator에서 첫 `Multiple commands produce` 항목을 열어 '
                  '중복 타깃 출력을 확인한 뒤 다시 빌드하세요.',
            ),
        ],
        noteAfterKo: failureLogLooksLikeIosNoXcodeAccount(logText)
            ? 'Xcode 계정이 없어 대체 빌드 경로 자동 반복을 중단했습니다. 계정, HealthKit 프로파일, 중복 산출물 문제를 해결한 뒤 실패 작업에서 다시 시도하세요.'
            : '연결 확인은 프로파일 복구 완료를 뜻하지 않아요. 서명된 빌드와 설치 결과를 확인할 때까지 이 문제는 미해결입니다.',
      );
    }

    if (failureLogLooksLikeIosNoXcodeAccount(logText)) {
      return DeveloperProblemReport(
        kind: DeveloperProblemKind.xcodeNoAccount,
        headlineKo: 'Xcode에 Apple ID가 없어요',
        summaryKo:
            'Xcode GUI 계정이 연결되지 않았어요. 저장된 Apple API 연결이 유효하면 '
            '그 연결로 서명할 수 있으니 아래 「Apple 연결 확인」을 먼저 누르세요. '
            '${appleApiReady == true
                ? '저장된 API 연결은 정상입니다.'
                : appleApiReady == false
                ? '기존 API 연결을 확인하지 못했어요.'
                : ''}',
        isCodeBug: false,
        steps: <DeveloperProblemManualStep>[
          const DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.mustDo,
            titleKo: '기존 Apple 연결 또는 Xcode 계정 사용',
            bodyKo:
                'API 연결이 정상이면 해당 인증 빌드 경로로 재시도하세요. 사용할 수 없다면 Xcode → Settings → Accounts에서 기존 계정에 로그인하세요.',
          ),
          const DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.mustDo,
            titleKo: 'Signing & Capabilities',
            bodyKo: '프로젝트 열기 → 각 타깃 → **Automatically manage signing** 체크',
          ),
        ],
        noteAfterKo: '계정 추가 후 iPhone 탭에서 「Terminal에서 빌드」 또는 「재설치」를 다시 누르세요.',
      );
    }

    if (failureLogLooksLikeAlarmKitEntitlementMismatch(logText)) {
      return DeveloperProblemReport(
        kind: DeveloperProblemKind.entitlementAlarmKit,
        headlineKo: 'AlarmKit — Developer 포털에 없는 권한',
        summaryKo:
            '**코드 버그가 아닙니다.** entitlements에 AlarmKit이 켜져 있는데 '
            'App ID에 capability가 없으면 Xcode가 **매번** 서명 단계에서 실패합니다.',
        isCodeBug: false,
        steps: <DeveloperProblemManualStep>[
          const DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.autoHealed,
            titleKo: 'Delete Fix · AlarmKit 임시 OFF',
            bodyKo:
                'dev 빌드용으로 `com.apple.developer.alarmkit` 을 entitlements에서 '
                '제거했습니다 (백업 `.deletefixbak` 유지). **로컬 알림**으로 알람은 동작합니다.',
          ),
          const DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.mustDo,
            titleKo: '지금: 다시 빌드',
            bodyKo: 'iPhone 탭 → 「Terminal에서 빌드」 또는 「재설치」',
          ),
          const DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.optionalLater,
            titleKo: '나중에 AlarmKit 켜기',
            bodyKo:
                'developer.apple.com → App ID → AlarmKit 활성화 → entitlements 주석 해제 → Clean 빌드',
          ),
        ],
        noteAfterKo: 'HealthKit · HomeKit도 포털에 없으면 같은 패턴으로 실패할 수 있어요.',
      );
    }

    if (failureLogLooksLikePlaUpdateRequired(logText) ||
        failureLogLooksLikeHomeKitProvisioningMismatch(logText) ||
        failureLogLooksLikeTimeSensitiveProvisioningMismatch(logText)) {
      return DeveloperProblemReport(
        kind: DeveloperProblemKind.entitlementPla,
        headlineKo: 'Apple 계약(PLA) 또는 미승인 capability',
        summaryKo: '프로비저닝 프로파일을 만들 수 없어 빌드가 막혔습니다. PLA 동의가 최우선입니다.',
        isCodeBug: false,
        steps: <DeveloperProblemManualStep>[
          const DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.autoHealed,
            titleKo: 'Delete Fix · 차단 entitlement 임시 제거',
            bodyKo: 'HomeKit · Time Sensitive 등 PLA 미동의 시 막히는 키를 제거했을 수 있어요.',
          ),
          const DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.mustDo,
            titleKo: 'developer.apple.com → Account',
            bodyKo: 'Program License Agreement **동의** 후 Delete Fix 재빌드',
          ),
        ],
      );
    }

    if (failureLogLooksLikeIosEntitlementProvisioningMismatch(logText)) {
      return DeveloperProblemReport(
        kind: DeveloperProblemKind.entitlementPortal,
        headlineKo: 'Entitlement / 프로비저닝 불일치',
        summaryKo:
            'Apple Developer 포털·Xcode 서명 설정과 프로젝트 entitlements가 맞지 않습니다.',
        isCodeBug: false,
        steps: <DeveloperProblemManualStep>[
          const DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.autoHealed,
            titleKo: 'Delete Fix 자동 수리 시도',
            bodyKo: '미승인 web-browser 제거 · stale 프로비저닝 제거 · appex Team 주입 등',
          ),
          ...IosEntitlementProvisioningFix.koreanManualGuidanceLines
              .where((String l) => l.startsWith('▌ 【'))
              .map(
                (String l) => DeveloperProblemManualStep(
                  kind: DeveloperProblemStepKind.mustDo,
                  titleKo: l.replaceFirst('▌ ', ''),
                  bodyKo: '위 항목을 Xcode 또는 developer.apple.com에서 직접 설정하세요.',
                ),
              ),
        ],
      );
    }

    if (failureLogLooksLikeXcodeDevelopmentTeamMissing(logText)) {
      return DeveloperProblemReport(
        kind: DeveloperProblemKind.signingGeneral,
        headlineKo: 'Development Team / 서명 누락',
        summaryKo: 'Xcode 타깃에 Team이 없거나 자동 서명이 꺼져 있습니다.',
        isCodeBug: false,
        steps: <DeveloperProblemManualStep>[
          const DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.autoHealed,
            titleKo: 'Delete Fix · Team 자동 주입',
            bodyKo: 'pbxproj에 DEVELOPMENT_TEAM · Automatic signing 을 시도했습니다.',
          ),
          const DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.mustDo,
            titleKo: 'Xcode에서 Team 확인',
            bodyKo: 'Runner + Extension 각 타깃 → Signing & Capabilities',
          ),
        ],
      );
    }

    return null;
  }

  static Future<void> _checkAppleAccess(Job job, String logText) async {
    final String? helperPath =
        Platform.environment['DELETE_FIX_APPLE_PREFLIGHT'];
    bool ready = false;
    try {
      if (helperPath != null && await File(helperPath).exists()) {
        final ProcessResult result = await Process.run(helperPath, <String>[
          'apple',
        ]).timeout(const Duration(seconds: 20));
        if (result.exitCode == 0) {
          final Object? value = jsonDecode(result.stdout.toString());
          ready = value is Map && value['state'] == 'ready';
        }
      }
    } catch (_) {
      // Provider output can contain account details; show only the readiness result.
    }
    final String? root = inferProjectRootFromJobLogLines(job.log);
    final DeveloperProblemReport? report = classify(
      logText: logText,
      projectRoot: root,
      appleApiReady: ready,
    );
    if (report == null) return;
    job.setDeveloperProblemReport(report);
    final FailureGuide? guide = _failureGuideFor(report, root);
    if (guide != null) job.setFailureGuide(guide);
    job.appendLine(
      ready
          ? '▌ Apple 연결 확인 완료 · 기존 API 사용 가능 · 프로파일 갱신/서명 빌드 확인 필요'
          : '▌ Apple 연결 확인 실패 · Xcode 계정 연결 또는 기존 API 연결 재확인 필요',
    );
  }

  static FailureGuide? _failureGuideFor(
    DeveloperProblemReport report,
    String? projectRoot,
  ) {
    switch (report.kind) {
      case DeveloperProblemKind.xcodeNoAccount:
      case DeveloperProblemKind.profileCertificateMismatch:
        return FailureGuide(
          emoji: '🍎',
          headline: report.headlineKo,
          subheadline: report.summaryKo,
          steps: <FailureGuideStep>[
            for (final (index, step) in report.manualSteps.indexed)
              FailureGuideStep(
                number: index + 1,
                emoji: '✍️',
                title: step.titleKo,
                body: step.bodyKo,
              ),
          ],
        );
      case DeveloperProblemKind.entitlementAlarmKit:
        return FailureGuide(
          emoji: '⏰',
          headline: 'AlarmKit을 잠깐 껐어요 — 이제 빌드될 거예요',
          subheadline: '포털에 없는 entitlement는 dev 빌드를 막습니다',
          steps: <FailureGuideStep>[
            const FailureGuideStep(
              number: 1,
              emoji: '✅',
              title: 'Delete Fix가 AlarmKit entitlement 제거',
              body: '로컬 알림(버스트)으로 알람은 그대로 쓸 수 있어요.',
            ),
            const FailureGuideStep(
              number: 2,
              emoji: '🔁',
              title: '다시 빌드',
              body: 'iPhone 탭에서 같은 프로젝트로 재시도',
            ),
            FailureGuideStep(
              number: 3,
              emoji: '🌐',
              title: '(나중에) AlarmKit 켜기',
              body: 'developer.apple.com → App ID → AlarmKit → entitlements 복구',
              actionLabel: 'Identifiers 열기',
              actionTag: 'guide_open_identifiers',
              actionRun: () => Process.run('open', <String>[
                'https://developer.apple.com/account/resources/identifiers/list',
              ]),
            ),
          ],
          noteAfter: report.noteAfterKo,
        );
      default:
        return null;
    }
  }

  static void _ensureActions(
    Job job,
    DeveloperProblemReport report,
    String? projectRoot,
  ) {
    final List<JobAction> extra = <JobAction>[];
    switch (report.kind) {
      case DeveloperProblemKind.xcodeNoAccount:
      case DeveloperProblemKind.profileCertificateMismatch:
        extra.add(
          JobAction(
            label: 'Apple 연결 확인',
            tag: 'devguide_apple_access',
            run: () => _checkAppleAccess(job, job.log.join('\n')),
          ),
        );
        extra.add(
          JobAction(
            label: 'Xcode 열기',
            tag: 'devguide_xcode',
            run: () => Process.run('open', <String>['-a', 'Xcode']),
          ),
        );
      case DeveloperProblemKind.entitlementAlarmKit:
        extra.add(
          JobAction(
            label: 'Developer Identifiers',
            tag: 'devguide_identifiers',
            run: () => Process.run('open', <String>[
              'https://developer.apple.com/account/resources/identifiers/list',
            ]),
          ),
        );
      default:
        break;
    }
    if (projectRoot != null) {
      extra.add(
        JobAction(
          label: '프로젝트 폴더',
          tag: 'devguide_project',
          run: () => Process.run('open', <String>[projectRoot]),
        ),
      );
    }
    if (extra.isEmpty) return;
    job.setFailureActions(<JobAction>[...extra, ...job.failureActions]);
  }
}
