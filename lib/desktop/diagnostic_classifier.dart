import 'app_build_identity.dart';
import 'failure_patterns.dart';
import 'ios_project_path_risk.dart';
import 'ios_rebuild_survival.dart';

/// Automatic problem typing for logs, clipboard bundles, and the app console.
class DiagnosticClassifier {
  DiagnosticClassifier._();

  static DiagnosticReport analyze(DiagnosticInputs input) {
    final String corpus = input.combinedCorpus;
    final String currentBuild =
        input.currentAppBuild ?? AppBuildIdentity.instance.versionPlusBuild;
    final List<DiagnosticFinding> findings = <DiagnosticFinding>[];

    void add(DiagnosticFinding f) {
      if (findings.any((DiagnosticFinding x) => x.id == f.id)) return;
      findings.add(f);
    }

    if (failureLogLooksLikeMissingDevelopmentCertificatePrivateKey(corpus)) {
      add(
        DiagnosticFinding(
          id: 'ios_development_certificate_private_key_missing',
          priority: 99,
          severity: DiagnosticSeverity.critical,
          titleKo: 'iPhone 빌드 서명 키가 이 Mac에 없음',
          bodyKo:
              '▌ 빌드가 기기 설치 전에 중단됐습니다. Apple 계정 인증서에 해당하는 '
              '개인 키가 이 Mac 키체인에 없어 `devicectl` 설치까지 진행되지 않았어요. '
              '프로필 빌드도 같은 기기 서명 키가 필요합니다.',
          actionsKo: <String>[
            '인증서를 만든 Mac의 키체인에서 Apple Development 인증서와 개인 키를 함께 내보내 이 Mac에 가져오기',
            '원본 키가 없으면 Xcode → Settings → Accounts → 팀 인증서에서 새 인증서 생성 (기존 인증서 폐기 영향 확인)',
            '키 설치 후 Delete Fix에서 다시 빌드·설치',
          ],
        ),
      );
    }

    if (failureLogLooksLikeAdHocSigningConflictsWithEntitlements(corpus) ||
        failureLogLooksLikeNetworkExtensionSigningFailure(corpus)) {
      add(
        DiagnosticFinding(
          id: 'native_network_extension_signing',
          priority: 96,
          severity: DiagnosticSeverity.critical,
          titleKo: 'VPN/DNS 확장 · 임시 서명 충돌',
          bodyKo:
              '▌ Network Extension(VeilDNSProxy 등)은 **CODE_SIGN_IDENTITY=-** 로 '
              '빌드할 수 없습니다. Xcode에서 메인·확장 타깃 모두 Team 서명이 필요하고, '
              '유료 Apple Developer Program 이 없으면 프로비저닝이 거절될 수 있어요. '
              'Delete Fix 최신 빌드는 Terminal 스크립트에서 임시 서명을 빼고 '
              'iOS destination 으로 자동 교정합니다.',
          actionsKo: <String>[
            'Mac 탭 → 같은 프로젝트 「Mac 빌드 (Terminal)」 다시 (새 스크립트)',
            'Xcode → Veli·VeilDNSProxy → Signing & Capabilities → Team',
            'Cmd+B 로 Xcode에서 먼저 성공 확인',
          ],
        ),
      );
    }

    if (failureLogLooksLikeMacDestinationButIosSdk(corpus)) {
      add(
        DiagnosticFinding(
          id: 'native_mac_dest_ios_sdk',
          priority: 95,
          severity: DiagnosticSeverity.critical,
          titleKo: 'macOS destination · iOS SDK 혼선',
          bodyKo:
              '▌ iOS 전용 Xcode 프로젝트에 `platform=macOS` 를 쓰면 '
              'iPhoneOS SDK 로 컴파일되다 실패할 수 있어요. '
              'Delete Fix가 `generic/platform=iOS` 로 스크립트를 교정합니다.',
          actionsKo: <String>[
            'Terminal 빌드를 앱에서 다시 시작 (캐시 스크립트 덮어쓰기)',
            'Xcode 상단에서 실제 타깃(iOS 기기)으로 Cmd+B',
          ],
        ),
      );
    }

    if (failureLogLooksLikeEmbeddedBinaryBundlePrefix(corpus)) {
      add(
        DiagnosticFinding(
          id: 'ios_embedded_binary_family',
          priority: 97,
          severity: DiagnosticSeverity.critical,
          titleKo: '별도 앱 · 확장 번들 ID 불일치',
          bodyKo:
              '▌ Runner에만 접미사가 붙고 Share/VPN 확장은 원래 ID면 Xcode가 '
              '빌드를 거절합니다. Delete Fix가 **패밀리 패치**로 자동 고칩니다.',
          actionsKo: <String>[
            '재설치 한 번 더 (자동 파일럿)',
            '접미사를 짧게 유지 (예: dfbeta)',
            'Apple Developer에 새 확장 번들 등록이 필요할 수 있음',
          ],
        ),
      );
    }

    if (corpus.contains('flutter_space_safe_paths') &&
        corpus.contains('devicectl device install') &&
        (corpus.contains('문제 해결 AI') ||
            corpus.contains('미러') ||
            corpus.contains('짧은 경로'))) {
      add(
        DiagnosticFinding(
          id: 'ios_mirror_install_solver',
          priority: 99,
          severity: DiagnosticSeverity.critical,
          titleKo: '미러 경로 프로젝트 · 폰 설치 (문제 해결 AI)',
          bodyKo:
              '▌ isle 같이 **경로에 쉼표/공백**이 있으면 Mac에서만 미러로 빌드하고, '
              '폰 설치는 **짧은 경로·flutter install·devicectl** 등 '
              '서로 다른 방법을 앱이 자동 시도합니다. 같은 devicectl만 반복하지 않습니다.',
          actionsKo: <String>[
            '재설치 한 번 더 (문제 해결 AI 로그 확인)',
            '다른 재설치 취소 후 단독 실행',
            '성공 시 다음부터 기억된 방법이 먼저 실행됨',
          ],
        ),
      );
    }

    if (failureLogLooksLikeStuckDeviceInstallAfterBuild(corpus) ||
        (corpus.contains('Built build/ios/iphoneos/Runner.app') &&
            corpus.contains('설치가 비정상적으로 오래'))) {
      add(
        DiagnosticFinding(
          id: 'ios_install_stuck',
          priority: 98,
          severity: DiagnosticSeverity.critical,
          titleKo: 'iPhone 설치 멈춤 (빌드는 이미 끝남)',
          bodyKo:
              '▌ Xcode는 **수십 초~수 분** 안에 끝났는데, `devicectl` 폰 설치가 '
              '8분 넘게 걸리거나 로그가 「빌드 진행 중」으로 잘못 보였습니다. '
              '**빌드가 느린 게 아니라 설치·USB·동시 재설치** 문제일 가능성이 큽니다.',
          actionsKo: <String>[
            '다른 재설치 작업 취소 후 **한 프로젝트씩** 재설치',
            'iPhone 잠금 해제 · USB · 「이 Mac 신뢰」',
            'Delete Fix 최신 빌드(설치 단계 자동 감지·시간 초과)',
            '작업 로그에서 `폰에 설치 성공` 줄 확인',
          ],
        ),
      );
    }

    if (failureLogLooksLikeParallelIosRebuildJobs(corpus) ||
        _countRunningReinstallJobs(corpus) >= 2) {
      add(
        DiagnosticFinding(
          id: 'ios_parallel_rebuild',
          priority: 96,
          severity: DiagnosticSeverity.warning,
          titleKo: '재설치 여러 개 동시 실행',
          bodyKo:
              '▌ Mac에서 **재설치 작업이 2개 이상** 동시에 돌고 있었습니다. '
              'Xcode는 한 번에 하나만 직렬화되지만, 설치·메모리 부하는 겹쳐 '
              '8~10분 이상 걸릴 수 있어요.',
          actionsKo: <String>[
            '작업 창에서 불필요한 재설치 **취소**',
            '한 프로젝트 재설치가 끝난 뒤 다음 실행',
            'Firebase 프로젝트는 3~8분 컴파일은 정상 (설치와 구분)',
          ],
        ),
      );
    }

    if (corpus.contains('iPhone에 **복사·설치**') ||
        corpus.contains('phoneInstall') ||
        (corpus.contains('devicectl device install') &&
            corpus.contains('Xcode build done'))) {
      add(
        DiagnosticFinding(
          id: 'ios_install_phase',
          priority: 88,
          severity: DiagnosticSeverity.info,
          titleKo: 'iPhone 설치 단계 (빌드는 끝남)',
          bodyKo:
              '▌ Mac Xcode 컴파일이 끝난 뒤 **폰으로 앱을 복사**하는 구간입니다. '
              '로그가 조용해도 **10~20분이 아니라 보통 1~2분**이면 됩니다.',
          actionsKo: <String>[
            '작업 로그의 「폰에 설치 중」 메시지 확인',
            'USB·잠금 해제·「이 컴퓨터 신뢰」 확인',
          ],
        ),
      );
    }

    if (failureLogLooksLikeFlutterInstallNoMatchingIosDevice(corpus)) {
      add(
        DiagnosticFinding(
          id: 'ios_flutter_cli_no_physical_device',
          priority: 97,
          severity: DiagnosticSeverity.critical,
          titleKo: 'Flutter 가 물리 iPhone 을 찾지 못함',
          bodyKo:
              '▌ `flutter install` 또는 `flutter devices` 에서 **No supported devices** 가 나오면, '
              'CoreDevice UUID 와 Flutter 기기 ID 가 서로 다르거나 터널이 한쪽만 깨진 경우가 많습니다. '
              'Delete Fix가 ID 매핑·설치 순서를 바꿉니다.',
          actionsKo: <String>[
            'iPhone 탭 상단 새로 고침(⌘R) 후 같은 「재설치」 다시',
            'Xcode → Window → Devices and Simulators 로 폰 페어링 확인',
            '진단: 터미널에서 `flutter devices --machine` 과 '
                '`xcrun devicectl list devices` 비교',
            'USB 직결 · 폰 잠금 해제 · 다른 재설치 취소',
          ],
        ),
      );
    }

    if (failureLogLooksLikeIosCoredeviceTunnelOrInventoryFailure(corpus)) {
      add(
        DiagnosticFinding(
          id: 'ios_coredevice_tunnel_inventory',
          priority: 94,
          severity: DiagnosticSeverity.warning,
          titleKo: 'CoreDevice 터널 · 설치된 앱 목록 불안정',
          bodyKo:
              '▌ Finder 에 폰이 있어도 **`device info apps`** 나 목록 새로 고침이 실패·타임아웃할 수 있습니다 '
              '(Delete Fix는 호출마다 시간 제한을 둡니다). **`flutter`** 과 **`devicectl`** 이 같은 폰에 다른 문자열을 쓸 수 있어요.',
          actionsKo: <String>[
            '번개 케이블 재연결 · Xcode 한 번 실행 후 Delete Fix 새로 고침',
            '실패 기록·작업 로그의 플레이북 블록(명령만) 실행',
            '동시 설치·Xcode 클린 빌드가 돌고 있으면 끝난 뒤 재시도',
          ],
        ),
      );
    }

    if (failureLogLooksLikeSiblingBundlePlanLogBug(corpus)) {
      add(
        DiagnosticFinding(
          id: 'sibling_log_bug_old_build',
          priority: 75,
          severity: DiagnosticSeverity.warning,
          titleKo: '별도 앱 로그 표시 버그 (옛 빌드)',
          bodyKo:
              '▌ `Instance of SiblingBundleIdPatchPlan` 는 **표시 오류**였습니다 '
              '(최신 Delete Fix에서 수정). 번들 ID 자체는 `${_extractBuildBundleId(corpus)}` 로 빌드됐을 수 있어요.',
          actionsKo: <String>['더보기 → Delete Fix 자체 최신 빌드', '재설치 한 번 더'],
        ),
      );
    }

    if (failureLogLooksLikeDoubledSiblingBundleSuffix(corpus) ||
        corpus.contains('접미사') && corpus.contains('두 번')) {
      add(
        DiagnosticFinding(
          id: 'sibling_double_suffix',
          priority: 82,
          severity: DiagnosticSeverity.warning,
          titleKo: '별도 앱 · 번들 ID 접미사 이중',
          bodyKo:
              '▌ `.접미사.접미사` 형태면 서명·빌드가 꼬일 수 있어요. '
              'Delete Fix가 **한 번만** 붙이도록 자동 정리합니다.',
          actionsKo: <String>[
            '접미사를 짧게 (예: dfbeta)',
            '「덮어쓰기」로 같은 번들 ID에 설치',
            '재설치',
          ],
        ),
      );
    }

    if (corpus.contains('별도 앱 설치') &&
        (corpus.contains('cloud_firestore') ||
            corpus.contains('Firebase/gRPC'))) {
      add(
        DiagnosticFinding(
          id: 'sibling_firebase_build',
          priority: 55,
          severity: DiagnosticSeverity.info,
          titleKo: '별도 앱 + Firebase (빌드는 정상적으로 길 수 있음)',
          bodyKo:
              '▌ **이전 「설치만 느림」 문제와 다릅니다.** '
              'Mac에서 Firebase Pod C++ 컴파일 중이면 **3~8분**은 흔합니다. '
              'CPU 300%대·조용한 로그는 정상입니다.',
          actionsKo: <String>['직전 성공 시간(3분 전후)과 비교', '두 번째 빌드부터는 훨씬 빨라짐'],
        ),
      );
    }

    if (corpus.contains('rsync 미러') && corpus.contains('미러 **재사용**')) {
      add(
        DiagnosticFinding(
          id: 'ios_mirror_reused',
          priority: 50,
          severity: DiagnosticSeverity.info,
          titleKo: '경로 미러 재사용 (속도 최적화)',
          bodyKo: '▌ 공백·쉼표 경로 프로젝트에서 rsync 를 건너뛰었습니다. 정상입니다.',
          actionsKo: const <String>[],
        ),
      );
    }

    if (input.selfBuildLooksSuccessful) {
      add(
        DiagnosticFinding(
          id: 'self_build_ok',
          priority: 90,
          severity: DiagnosticSeverity.info,
          titleKo: '자체 빌드 성공 (정상)',
          bodyKo:
              '▌ `build_release.sh` 가 끝났고 `/Applications/Delete Fix.app` '
              '이 갱신됐어요. 「앱을 재시작합니다」는 **의도된 동작**입니다.',
          actionsKo: <String>[
            '코너 배지·푸터에서 빌드 번호가 최신인지 확인',
            'iPhone 재설치가 필요하면 iPhone 탭에서 다시 실행',
          ],
        ),
      );
    } else if (input.selfBuildLooksInterrupted) {
      add(
        DiagnosticFinding(
          id: 'self_build_interrupted',
          priority: 85,
          severity: DiagnosticSeverity.warning,
          titleKo: '자체 빌드가 중간에 끊김',
          bodyKo:
              '▌ `flutter build macos` 도중에 Delete Fix 프로세스가 사라진 것 같아요. '
              'Mac 메모리·디스크·Xcode 부하를 확인하세요.',
          actionsKo: <String>[
            '앱 콘솔 → 작업 파일 탭에서 active_job.log 확인',
            '더보기 → Delete Fix 자체 최신 빌드 (또는 터미널 ./scripts/build_release.sh --fast)',
            '용량 큰 항목 검사로 디스크 여유 확보',
          ],
        ),
      );
    }

    if (_scrollErrorsAreStale(corpus, currentBuild)) {
      add(
        DiagnosticFinding(
          id: 'scroll_bug_historical',
          priority: 70,
          severity: DiagnosticSeverity.info,
          titleKo: '과거 스크롤 버그 기록 (현재 빌드와 무관)',
          bodyKo:
              '▌ errors.log 에 **예전 빌드**의 `bool`/`double` 스크롤 크래시가 '
              '남아 있어요. 현재 빌드($currentBuild)에서는 **이미 구조 수정**됐습니다.',
          actionsKo: <String>[
            '미해결 실패 0건이면 지금 당장 조치할 크래시는 아님',
            '같은 오류가 **오늘·현재 빌드 번호**와 함께 다시 뜨면 앱 콘솔 복사',
          ],
        ),
      );
    } else if (failureLogLooksLikeScrollRestoreBoolDoubleCast(corpus) &&
        corpus.contains(currentBuild)) {
      add(
        DiagnosticFinding(
          id: 'scroll_bug_active',
          priority: 100,
          severity: DiagnosticSeverity.critical,
          titleKo: '스크롤 상태 꼬임 (앱 반복 멈춤)',
          bodyKo:
              '▌ 「실패 기록」·바텀시트 스크롤 저장값이 깨져 Delete Fix가 '
              '연속으로 멈출 수 있어요.',
          actionsKo: <String>[
            '앱 완전 종료 후 최신 Delete Fix 다시 실행',
            '더보기 → Delete Fix 자체 최신 빌드',
            '실패 기록 시트를 자주 열었다면 한 번 닫고 앱 콘솔만 확인',
          ],
        ),
      );
    }

    if (failureLogLooksLikeUiLagEpisode(corpus)) {
      add(
        DiagnosticFinding(
          id: 'ui_lag_episode',
          priority: 88,
          severity: DiagnosticSeverity.warning,
          titleKo: 'UI 렉 / 응답 지연 기록',
          bodyKo:
              '▌ Delete Fix가 프레임 지연·CPU 급증을 감지해 `lag_events.jsonl` 에 '
              '저장했어요. **expected_heavy** 는 Xcode·빌드 등 정상 부하, '
              '**unexpected_jank** 는 UI 버그 후보입니다. '
              '앱 콘솔 → 렉 로그 탭에서 복사해 Cursor에 붙여넣으세요.',
          actionsKo: <String>[
            '앱 콘솔 → 렉 로그 → 복사',
            'iPhone·Android 실기 테스트면 Mac Delete Fix에서 복사',
            '무거운 빌드 중이면 잠시 대기 (정상 부하일 수 있음)',
          ],
        ),
      );
    }

    if (failureLogLikelyShowsDiskPressureFailure(corpus)) {
      add(
        DiagnosticFinding(
          id: 'disk_full',
          priority: 95,
          severity: DiagnosticSeverity.critical,
          titleKo: 'Mac 디스크 부족',
          bodyKo:
              '▌ `No space left on device` 또는 Swift 모듈 연쇄 오류가 보입니다. '
              'iOS/macOS 빌드·앱 저장이 실패합니다.',
          actionsKo: <String>[
            '더보기 → 용량 큰 항목 검사 (DerivedData·build/)',
            '시스템 설정 → 일반 → 저장 공간',
            '여유 확보 후 재설치·자체 빌드 다시 실행',
          ],
        ),
      );
    }

    if (input.pendingCrash != null) {
      final String? crashProject =
          input.pendingCrash!['activeProjectPath'] as String?;
      if (crashProject != null && IosProjectPathRisk.hasComma(crashProject)) {
        add(
          DiagnosticFinding(
            id: 'comma_path_crash',
            priority: 94,
            severity: DiagnosticSeverity.warning,
            titleKo: '쉼표(,) 경로 — 재설치 중 Delete Fix 종료',
            bodyKo:
                '▌ 프로젝트가 `$crashProject` 처럼 **쉼표가 들어간 폴더**에 있으면 '
                'Xcode·미러 rsync·CoreDevice가 겹칠 때 Mac이 Delete Fix를 끌 수 있어요. '
                '**Isle 소스는 수정하지 않고** Delete Fix가 미러·메모리 절약으로 보호합니다.',
            actionsKo: <String>[
              '크래시 시트 → 「자동 완화 적용 (경로·메모리)」',
              '다른 「재설치」 취소 후 이 프로젝트만 다시',
              '장기: 폴더를 쉼표 없는 경로로 옮기면 가장 안정적',
            ],
          ),
        );
      }
    }

    if (input.pendingCrash != null &&
        IosRebuildSurvival.looksLikeMacKilledDuringIosRebuild(
          input.pendingCrash!,
        )) {
      add(
        DiagnosticFinding(
          id: 'ios_rebuild_killed',
          priority: 92,
          severity: DiagnosticSeverity.warning,
          titleKo: 'iPhone 재설치 중 앱 강제 종료',
          bodyKo:
              '▌ Xcode·Flutter 빌드 부하로 Mac이 Delete Fix를 끈 것으로 보입니다. '
              '작업 로그는 active_job.log 에 남습니다.',
          actionsKo: <String>[
            '재시작 시 「재설치 다시 시작」버튼',
            '다른 앱 종료 후 Blocker 등 재설치 재시도',
          ],
        ),
      );
    } else if (corpus.contains('phase=ios_rebuild') ||
        corpus.contains('phase: ios_rebuild')) {
      final bool recentKill =
          corpus.contains('previous_run_unclean_exit') &&
          corpus.contains('재설치');
      final bool installStuckNow =
          failureLogLooksLikeStuckDeviceInstallAfterBuild(corpus);
      if (recentKill && !installStuckNow) {
        add(
          DiagnosticFinding(
            id: 'ios_rebuild_unclean',
            priority: 55,
            severity: DiagnosticSeverity.warning,
            titleKo: 'iPhone 재설치가 끝나기 전에 종료됨',
            bodyKo:
                '▌ 최근 세션에서 `ios_rebuild` / 재설치 중 비정상 종료가 '
                '기록됐어요. Xcode 가 **무선으로만** 기기를 찾는 중이거나 '
                '**Preparing …** 로 CoreDevice 가 바쁠 때, Mac **여유 RAM** 이 '
                '매우 적을 때 같은 증상이 잘 납니다.',
            actionsKo: <String>[
              'Xcode → Devices: **Disconnected** + **Browsing on the local network…** '
                  '이면 USB 직결·잠금 해제 후 다시 연결 (가능하면 Connect via network 끄기)',
              '노란 **Preparing …** 이 끝날 때까지 대기하거나 Xcode 종료 후 Delete Fix 새로 고침',
              '활동 모니터로 RAM 확보 · 재설치는 **한 번에 하나**만',
              'USB 아이콘 → **Mac↔iPhone 연결 환경 진단** → 전체 복사',
              'iPhone 탭 → 해당 프로젝트 → 재설치',
              '앱 콘솔 → 작업 파일 탭',
              '계속이면 Mac 재시작 후 USB부터 다시 (정상 복구 절차)',
            ],
          ),
        );
      }
    }

    if (corpus.contains('PathAccessException') &&
        corpus.contains('Operation not permitted') &&
        corpus.contains('Desktop')) {
      add(
        DiagnosticFinding(
          id: 'mac_full_disk_access',
          priority: 75,
          severity: DiagnosticSeverity.warning,
          titleKo: 'Mac 앱 스캔 권한 (바탕화면)',
          bodyKo:
              '▌ 바탕화면 폴더를 읽을 권한이 없어 Mac 앱 목록 스캔이 '
              '실패할 수 있어요.',
          actionsKo: <String>['더보기 → 전체 디스크 접근 안내', '시스템 설정에서 Delete Fix 허용'],
        ),
      );
    }

    if (corpus.contains('blocked no_api_key')) {
      add(
        DiagnosticFinding(
          id: 'ai_no_key',
          priority: 40,
          severity: DiagnosticSeverity.info,
          titleKo: 'AI API 키 없음 (빌드와 무관)',
          bodyKo: '▌ AI 채팅만 막혀 있어요. 설치·빌드 작업과는 별개입니다.',
          actionsKo: <String>['더보기 → AI API 키 · 예산'],
        ),
      );
    }

    if (failureLogLooksLikeCocoaPodsMissingOnHost(corpus)) {
      add(
        DiagnosticFinding(
          id: 'cocoapods_missing',
          priority: 88,
          severity: DiagnosticSeverity.warning,
          titleKo: 'CocoaPods 없음 / PATH',
          bodyKo: '▌ `pod install` 이 실패합니다. Homebrew pod 경로를 확인하세요.',
          actionsKo: <String>[
            '터미널: brew install cocoapods',
            'Delete Fix 자체 빌드로 PATH 보강된 빌드 사용',
          ],
        ),
      );
    }

    if (failureLogLooksLikeSelfBuildMinimalPath(corpus)) {
      add(
        DiagnosticFinding(
          id: 'self_build_path',
          priority: 86,
          severity: DiagnosticSeverity.warning,
          titleKo: '자체 빌드 PATH (git/dirname)',
          bodyKo:
              '▌ GUI 앱에서 `git`·`dirname` 을 못 찾은 흔적이 있어요. '
              'Delete Fix가 PATH 를 보강해 재시도합니다.',
          actionsKo: <String>[
            '앱에서 Delete Fix 자체 최신 빌드 다시 실행',
            '실패 시 ./scripts/build_release.sh --full-clean',
          ],
        ),
      );
    }

    if (input.openFailureCount == 0 &&
        findings
            .where(
              (DiagnosticFinding f) =>
                  f.severity == DiagnosticSeverity.critical,
            )
            .isEmpty) {
      if (findings.isEmpty) {
        add(
          DiagnosticFinding(
            id: 'healthy_idle',
            priority: 10,
            severity: DiagnosticSeverity.info,
            titleKo: '지금은 특이 오류 없음',
            bodyKo:
                '▌ 미해결 실패 기록 0건 · 세션 idle. '
                'errors.log 꼬리는 **과거 기록**일 수 있으니 위 항목을 참고하세요.',
            actionsKo: <String>['작업 실행 시 앱 콘솔(터미널 아이콘)을 열어 두기'],
          ),
        );
      }
    }

    findings.sort(
      (DiagnosticFinding a, DiagnosticFinding b) =>
          b.priority.compareTo(a.priority),
    );

    return DiagnosticReport(
      appBuild: currentBuild,
      generatedAt: DateTime.now(),
      findings: findings,
      primary: findings.isEmpty ? null : findings.first,
    );
  }

  static String _extractBuildBundleId(String corpus) {
    final RegExp re = RegExp(r'Building ([a-zA-Z0-9._-]+) for device');
    return re.firstMatch(corpus)?.group(1) ?? '(확인 필요)';
  }

  static int _countRunningReinstallJobs(String corpus) {
    final RegExp block = RegExp(
      r'--- job \d+ ---[\s\S]*?title: 재설치[\s\S]*?status: JobStatus\.running',
    );
    return block.allMatches(corpus).length;
  }

  static bool _scrollErrorsAreStale(String corpus, String currentBuild) {
    if (!failureLogLooksLikeScrollRestoreBoolDoubleCast(corpus)) {
      return false;
    }
    bool sawScrollUncaught = false;
    for (final String line in corpus.split('\n')) {
      if (!line.contains("type 'bool' is not a subtype of type 'double?'")) {
        continue;
      }
      sawScrollUncaught = true;
      if (line.contains(currentBuild)) return false;
    }
    return sawScrollUncaught;
  }

  static String formatReportForClipboard(DiagnosticReport report) {
    final StringBuffer buf = StringBuffer();
    buf.writeln('=== Delete Fix · 자동 진단 (문제 유형) ===');
    buf.writeln(
      '생성: ${report.generatedAt.toIso8601String()} · 앱 ${report.appBuild}',
    );
    buf.writeln('▌ 아래는 로그·작업 기록을 분석한 **요약**입니다. 원문은 이어지는 번들을 보세요.');
    buf.writeln();
    if (report.findings.isEmpty) {
      buf.writeln('(분류할 만한 신호가 없어요 — 로그가 비어 있거나 아직 작업 전입니다.)');
      buf.writeln();
      return buf.toString();
    }
    for (var i = 0; i < report.findings.length; i++) {
      final DiagnosticFinding f = report.findings[i];
      buf.writeln('[${i + 1}] ${f.severity.labelKo} — ${f.titleKo}');
      buf.writeln(f.bodyKo);
      if (f.actionsKo.isNotEmpty) {
        buf.writeln('▌ 앱에서 할 일:');
        for (final String a in f.actionsKo) {
          buf.writeln('   · $a');
        }
      }
      buf.writeln();
    }
    if (report.primary != null) {
      buf.writeln(
        '▌ 한 줄 요약: ${report.primary!.titleKo} (${report.primary!.severity.labelKo})',
      );
      buf.writeln();
    }
    return buf.toString();
  }

  /// Gathers tails + session for [analyze].
  static Future<DiagnosticReport> analyzeFromLiveSources({
    required String errorsLogTail,
    required String activeJobLog,
    required String failuresBundle,
    required String recentJobsSection,
    String? aiLogTail,
    Map<String, dynamic>? sessionState,
    Map<String, dynamic>? pendingCrash,
    int openFailureCount = 0,
  }) async {
    await AppBuildIdentity.instance.ensureLoaded();
    final DiagnosticInputs input = DiagnosticInputs(
      errorsLogTail: errorsLogTail,
      activeJobLog: activeJobLog,
      failuresBundle: failuresBundle,
      recentJobsSection: recentJobsSection,
      aiLogTail: aiLogTail ?? '',
      sessionState: sessionState,
      pendingCrash: pendingCrash,
      openFailureCount: openFailureCount,
      currentAppBuild: AppBuildIdentity.instance.versionPlusBuild,
    );
    return analyze(input);
  }
}

class DiagnosticInputs {
  DiagnosticInputs({
    required this.errorsLogTail,
    required this.activeJobLog,
    required this.failuresBundle,
    required this.recentJobsSection,
    this.aiLogTail = '',
    this.sessionState,
    this.pendingCrash,
    this.openFailureCount = 0,
    this.currentAppBuild,
  });

  final String errorsLogTail;
  final String activeJobLog;
  final String failuresBundle;
  final String recentJobsSection;
  final String aiLogTail;
  final Map<String, dynamic>? sessionState;
  final Map<String, dynamic>? pendingCrash;
  final int openFailureCount;
  final String? currentAppBuild;

  String get combinedCorpus => <String>[
    errorsLogTail,
    activeJobLog,
    failuresBundle,
    recentJobsSection,
    aiLogTail,
    if (sessionState != null) sessionState.toString(),
    if (pendingCrash != null) pendingCrash.toString(),
  ].join('\n');

  bool get selfBuildLooksSuccessful =>
      activeJobLog.contains('✓ 빌드 완료') &&
      (activeJobLog.contains('opening Delete Fix') ||
          activeJobLog.contains('재시작'));

  bool get selfBuildLooksInterrupted =>
      activeJobLog.contains('build_release.sh') &&
      activeJobLog.contains('flutter build macos') &&
      !activeJobLog.contains('✓ 빌드 완료');
}

enum DiagnosticSeverity {
  info,
  notice,
  warning,
  critical;

  String get labelKo => switch (this) {
    DiagnosticSeverity.info => '정보',
    DiagnosticSeverity.notice => '참고',
    DiagnosticSeverity.warning => '주의',
    DiagnosticSeverity.critical => '긴급',
  };
}

class DiagnosticFinding {
  const DiagnosticFinding({
    required this.id,
    required this.priority,
    required this.severity,
    required this.titleKo,
    required this.bodyKo,
    this.actionsKo = const <String>[],
  });

  final String id;
  final int priority;
  final DiagnosticSeverity severity;
  final String titleKo;
  final String bodyKo;
  final List<String> actionsKo;
}

class DiagnosticReport {
  const DiagnosticReport({
    required this.appBuild,
    required this.generatedAt,
    required this.findings,
    this.primary,
  });

  final String appBuild;
  final DateTime generatedAt;
  final List<DiagnosticFinding> findings;
  final DiagnosticFinding? primary;
}
