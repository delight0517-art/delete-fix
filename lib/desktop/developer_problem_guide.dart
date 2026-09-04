import 'dart:async';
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
    final DeveloperProblemReport? report =
        classify(logText: logText, projectRoot: projectRoot);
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
  }) {
    if (failureLogLooksLikeIosNoXcodeAccount(logText)) {
      return DeveloperProblemReport(
        kind: DeveloperProblemKind.xcodeNoAccount,
        headlineKo: 'Xcode에 Apple ID가 없어요',
        summaryKo:
            '실기기 설치에는 **코드 서명**이 필요합니다. Delete Fix가 대신 로그인할 수 없어요 — '
            'Mac의 Xcode에 계정을 한 번만 추가하면 됩니다.',
        isCodeBug: false,
        steps: <DeveloperProblemManualStep>[
          const DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.mustDo,
            titleKo: 'Xcode → Settings → Accounts',
            bodyKo: '왼쪽 하단 **+** → **Apple ID** 추가 → 본인 팀 선택',
          ),
          const DeveloperProblemManualStep(
            kind: DeveloperProblemStepKind.mustDo,
            titleKo: 'Signing & Capabilities',
            bodyKo: '프로젝트 열기 → 각 타깃 → **Automatically manage signing** 체크',
          ),
        ],
        noteAfterKo:
            '계정 추가 후 iPhone 탭에서 「Terminal에서 빌드」 또는 「재설치」를 다시 누르세요.',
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
            bodyKo:
                '미승인 web-browser 제거 · stale 프로비저닝 제거 · appex Team 주입 등',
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

  static FailureGuide? _failureGuideFor(
    DeveloperProblemReport report,
    String? projectRoot,
  ) {
    switch (report.kind) {
      case DeveloperProblemKind.xcodeNoAccount:
        return FailureGuide(
          emoji: '🍎',
          headline: 'Xcode에 Apple ID를 추가해 주세요',
          subheadline: '실기기 설치에는 서명이 필수예요 — 2분이면 끝나요',
          steps: <FailureGuideStep>[
            FailureGuideStep(
              number: 1,
              emoji: '⚙️',
              title: 'Xcode → Settings → Accounts',
              body: '**+** 버튼 → Apple ID 로그인',
              actionLabel: 'Xcode 열기',
              actionTag: 'guide_open_xcode',
              actionRun: () => Process.run('open', <String>['-a', 'Xcode']),
            ),
            FailureGuideStep(
              number: 2,
              emoji: '✍️',
              title: 'Signing & Capabilities',
              body: projectRoot != null
                  ? '프로젝트를 연 뒤 각 타깃에서 Team · Automatically manage signing'
                  : '프로젝트 → 각 타깃 → Team 선택',
              actionLabel: projectRoot != null ? '프로젝트 폴더 열기' : null,
              actionTag: 'guide_open_project',
              actionRun: projectRoot != null
                  ? () => Process.run('open', <String>[projectRoot])
                  : null,
            ),
            const FailureGuideStep(
              number: 3,
              emoji: '🔁',
              title: 'Delete Fix에서 다시 빌드',
              body: 'iPhone 탭 → Terminal에서 빌드 또는 재설치',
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
              actionRun: () => Process.run(
                'open',
                <String>[
                  'https://developer.apple.com/account/resources/identifiers/list',
                ],
              ),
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
        extra.add(
          JobAction(
            label: 'Xcode Accounts 열기',
            tag: 'devguide_xcode',
            run: () => Process.run('open', <String>['-a', 'Xcode']),
          ),
        );
      case DeveloperProblemKind.entitlementAlarmKit:
        extra.add(
          JobAction(
            label: 'Developer Identifiers',
            tag: 'devguide_identifiers',
            run: () => Process.run(
              'open',
              <String>[
                'https://developer.apple.com/account/resources/identifiers/list',
              ],
            ),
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
