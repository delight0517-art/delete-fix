# Delete Fix — 프로젝트 TODO

> **쉬운 설명:** 이 파일은 “지금 뭘 해야 하지?”를 적어 두는 **할 일 노트**예요.  
> 체크 `[x]` = 끝난 일 · `[ ]` = 아직 할 일.  
> **당신이 직접 지운 항목은 AI가 다시 넣지 않아요** — 필요하면 말해 주세요.

**앱 버전 (코드):** `1.2.0+1` · 최근 릴리즈 빌드: `2607022117` · 실제 설치본은 앱 **우하단 배지**로 확인

---

## 🎯 1. NEXT ACTIONS (Immediate Focus)

- [x] **시스템 코드·로그 우선 경로 실제 점검** (2026-09-23) — `dfstatus.sh`가 화면 없이
  `50Errand_Radar`의 결과 파일·`agent_live_context.md`·빌드 로그를 읽고 종료 코드 0을 반환했고,
  관련 Flutter 테스트 12개가 모두 통과함. 실제 `xcrun devicectl list devices --json-output -`는
  현재 Mac의 `CoreDeviceService` 초기화 타임아웃으로 실패하여 실기기 설치·실행 증거는 아직 미검증.

- [x] ~~**iPhone Terminal 설치 무한 오류 방지** (2026-09-15) — `50Errand_Radar`와
  `40Evrytime_Reminder` Terminal 설치가 동시에 여러 개 떠서 CoreDevice가
  `tunnelState: unavailable` / `ddiServices: False` 상태로 고착되는 문제 확인.
  직접 누른 iOS Terminal 설치도 큐가 바쁘면 대기열에 넣고, 즉시 실행한 작업도
  `_active`로 표시해 다른 앱 설치가 겹치지 않도록 수정. 테스트:
  `external_terminal_install_queue_test.dart`. 대상 빌드: Delete Fix `1.2.0+2609131517`.~~

- [x] ~~**iPhone Terminal 스크립트 내부 중복 설치 경로 제거** (2026-09-15) —
  붙여준 `50Errand_Radar` 로그에서 `_df_install_route_execute` 이후 예전 raw
  `devicectl install | tee "$DF_INSTALL_LOG"` 재시도가 남아, stall guard와
  ios-deploy fallback을 우회하는 문제 확인. `_df_run_install`을
  `_df_run_install_with_progress`로 연결해 모든 재시도에 300초 timeout,
  55~60초 무진행 감지, ios-deploy fallback이 적용되도록 수정. 테스트:
  `ios_terminal_build_orchestrator_test.dart`. 대상 앱 빌드: Errand Radar `1.0.0+15`.~~

- [ ] **Delete Fix 앱 다시 빌드** — `./scripts/build_release.sh` 실행 후 우하단 배지가 최신인지 확인  
  - *왜?* Terminal 스크립트·자동 설치 코드는 **앱을 새로 깔아야** 반영돼요.

- [ ] **4vpnBlocker · Mac 탭 「Mac 빌드 (Terminal)」 다시 실행** — 새 `mac_build_4vpnBlocker.sh` 생성되는지 확인  
  - *기대:* 스킴 **Veli**(메인 앱), iOS 빌드 후 **USB iPhone** 있으면 `devicectl install` + 실행 시도

- [ ] **터미널 로그 확인** — `▌ ✓ 폰에 설치됨` / `▌ 앱 실행 시도` 가 나오는지, 실패 시 Xcode **Signing & Capabilities → Team** (유료 Developer Program)

- [x] ~~**Android flavor APK** (`app-editor-release.apk`) — Flutter “APK 없음” 오탐 시에도 adb 설치 계속 + `--flavor` 자동~~

- [x] ~~**여러 프로젝트 폴더 스캔 + 드래그&드롭 추가** (2026-09-09) — 확인해보니 이미 구현돼 있었음
  (`lib/desktop/source_roots.dart`의 `SourceRoots` + `desktop_home.dart`의 `DropTarget`/`SourceRootsPanel`,
  기본 검색 경로에 `~/appDev`·`~/Desktop/appDev`도 이미 포함). 다만 실제 스캔을 돌려보니 진짜 버그를
  하나 발견: `~/Desktop/appDev`가 `~/appDev`의 심볼릭 링크인데 `project_store.dart`의 `rescan()`이
  두 후보를 심볼릭 링크 해석 없이 그대로(문자열 기준) dedup해서, 그 아래 모든 프로젝트(RiseSync 포함)가
  두 번씩 중복으로 잡히고 있었음(실측: 132개→중복제거 후 66개, RiseSync 6매치→3매치). `resolveSymbolicLinksSync()`로
  루트를 정규화한 뒤 dedup하도록 고침 — 새 폴더를 추가할 때도 물리적으로 같은 폴더를 다른 경로로
  또 등록하면 같은 문제가 재발할 수 있으니, 폴더 추가 시엔 이미 `SourceRoots.normalizeDroppedPath`가
  심볼릭 링크를 해석해주지만 `defaultSearchRoots()` 쪽 후보는 그렇지 않았다는 게 원인이었음.~~

- [x] ~~**"발견된 프로젝트" 목록 혼란 방지** (2026-09-13) — `_backup_harugirok_lib_...` 같은 백업 폴더가
  "알 수 없음" 프로젝트로 새는 버그(`ProjectStore.rescan`의 안전망 폴백이 `_shouldSkip` 필터를 안 탔음)를
  `ProjectScanner.isSkippableFolderPath`로 공유 함수화해서 고침. `HarugirokApp`(폐기된 구버전)과
  `harugirok`(진짜 Flutter 앱)이 둘 다 "사계기록"으로 표시돼 구분 안 되던 문제는 `groupNameCollisions`
  (`duplicate_project_groups.dart`)로 항상 켜진(토글 없는) 경고 배지를 추가해 해결. 겸사겸사 오늘
  HarugirokApp에서 확정된 "Debug 빌드가 stub-dylib로 링크돼 디버거 없인 ~4초 만에 자체종료" 문제도
  `native_ios_terminal_orchestrator.dart`의 Debug xcodebuild에 `ENABLE_DEBUG_DYLIB=NO`를 기본
  주입해서 모든 Xcode 프로젝트에 일반화. 테스트: `project_scanner_skip_test.dart`(신규),
  `duplicate_project_groups_test.dart`/`native_ios_terminal_orchestrator_test.dart` 추가 케이스,
  전부 통과 확인 + `--fast` 재빌드·재설치까지 완료. 남은 것: "프로젝트 숨기기" 기능 자체는 아직 없음
  (지금은 이름충돌 경고로 대체) — 필요해지면 다음에 추가.~~

- [ ] **Android 탭 UI 확인** — 프로젝트 카드에 **보내기(카톡)** · **내 기기(adb)** 만 보이고 **iPhone 줄이 없는지** 확인

- [ ] **Android/Mac 탭 UI 편성 확인** — iPhone 섹션처럼 **왼쪽 상태 패널 + 오른쪽 프로젝트 폴더 패널**로 보이는지 확인

- [ ] **스크린샷 재검증** — 2607022117 설치본에서 Computer Use 접근성 수집이 RAM/AX timeout 없이 다시 되는지 확인

---

## 📝 2. USER FEEDBACK & BACKLOG

### 완료된 요청 (참고용)

- [x] ~~Android 탭: **보내기** vs **내 기기**로 나누기 (카톡 APK / USB Terminal 설치)~~
- [x] ~~Android 탭에서는 **Android만** — iOS 빌드 버튼·코드 제거 (`AndroidDeliveryPanel`)~~
- [x] ~~iPhone 탭·Android 탭에 **플랫폼별 배포 패널** (더 보기에 명령 복사·폴더)~~
- [x] ~~Mac Terminal: VPN/Network Extension 프로젝트에서 `CODE_SIGN_IDENTITY=-` 제거 + iOS destination 자동 교정~~
- [x] ~~Mac Terminal 빌드 성공 후 **자동 실행/설치** — Mac은 `open`, iOS는 `devicectl` 시도~~
- [x] ~~Android Gradle **productFlavors** — `app-editor-release.apk` 등 flavor APK 자동 탐지·`--flavor` 전달~~
- [x] ~~xcodebuild 스킴: **VeilDNSProxy**(확장) 대신 **Veli**(메인 앱) 우선 선택~~
- [x] ~~iPhone 섹션 UI 전면 재기획 — 세로 2분할 작업대, 왼쪽 현재 설치/로그/진행률, 오른쪽 프로젝트 검색·Terminal 빌드 액션~~
- [x] ~~iPhone 섹션의 편성도(상태 패널 + 프로젝트 폴더 패널)를 Android/Mac 탭에도 동일 적용~~
- [x] ~~실제 스크린샷 기준: Android/Mac 탭 첫 화면에서 RAM 스낵바가 액션을 가리는 문제 보완~~

### 백로그 (아이디어·나중에)

- [ ] **디버그 실행 중 ui_lag_overlay_host Tooltip 예외 점검** — hot reload/종료 시 `No Overlay widget found`가 찍힘
- [ ] **배포 대기열 시트**에 Android도 iPhone처럼 「Terminal 재설치」 버튼 정리 (지금은 러너만 Android 경로 있음)
- [ ] **4vpnBlocker** — 진짜 **macOS VPN 앱**이 목표면 Xcode에 Mac 타깃 추가 + Mac destination 빌드 경로 (지금은 iOS VPN 구조)
- [ ] `devicectl list devices` 파싱이 macOS/Xcode 버전마다 다르면 **기기 UUID 추출** 로직 보강
- [ ] Android **Play 내부 테스트** 안내 시트 (카톡 APK와 구분) — 필요 시
- [ ] iOS profile 빌드 경고 확인 — `flutter build ios --profile` 에서 `flutter_secure_storage` 가 Swift Package Manager 미지원 경고를 냄. 향후 Flutter 버전에서 에러로 바뀔 수 있으니 플러그인 SPM 지원 여부 점검

---

## 🏗️ 3. CORE DEV CHECKPOINTS (Never Miss These)

- [ ] **State Management:** `ProjectStore` / `JobController` / Terminal 대기열 리스너가 탭 dispose 후에도 안전한지, `busyRoots`·RAM 게이트가 중복 빌드를 막는지  
  - *쉬운 말:* 버튼 여러 번 눌러도 빌드가 꼬이지 않게

- [ ] **Error Handling & Edge Cases:** iOS VPN 서명 실패, adb 미연결, Terminal 조기 종료, jetsam(RAM 부족) 시 스낵바·작업 로그·자동 복구 레지스트리 메시지가 맞는지  
  - [x] 2026-11-05: install-only가 다른 번들 ID의 캐시 `.app`을 고르는 경우 전체 Xcode 빌드로 자동 복구하고, 실패 로그도 해당 원인으로 분류하도록 소스 수정. 사용자 빌드와 기기 설치 확인은 대기.
  - [x] 2026-11-05: `ScreenTime` 확장 접미사를 메인 앱으로 오인하던 번들 분류를 수정하고 host/extension 조합 회귀 테스트 7개 통과. 설치는 새 Delete Fix 빌드와 iPhone readback 전까지 미확인.
  - *쉬운 말:* 실패해도 “왜?”가 보이게

- [ ] **UI/UX Aesthetics:** Android/iPhone 탭 **배포 2버튼** 레이아웃이 좁은 창에서도 깨지지 않는지, “더 보기”로 고급 옵션 숨김 유지  
  - *쉬운 말:* 버튼이 너무 많아 보이지 않게

- [ ] **Performance:** Terminal 로그 tail·job log 600줄 cap·`build_pressure_gate` 로 무거운 in-app 빌드 차단 유지  
  - *쉬운 말:* Delete Fix 본체가 빌드하다가 죽지 않게

---

## 📌 한 줄 요약 (지금 당장)

| 하고 싶은 것 | 어디서 |
|-------------|--------|
| 친구에게 APK 보내기 | **Android 탭** → 보내기(카톡) |
| 내 Android 폰에 바로 깔기 | **Android 탭** → 내 기기 (USB·adb) |
| 내 iPhone에 빌드·설치 | **iPhone 탭** → 내 기기 / 재설치 |
| 4vpnBlocker VPN 앱 테스트 | Mac 탭 Terminal **또는** Xcode ▶ (iPhone 연결) |

*마지막 업데이트: 2026-07-02 · Codex agent (iPhone식 편성도를 Android/Mac 탭으로 확장하는 피드백 반영)*

### 2026-11-03 — canonical source consolidation readback

- [x] The former mixed source state was consolidated in commit `77f3fe1` on `main`; that task recorded the full Flutter suite at 430 passed / 2 skipped. The iPhone install caller and candidate-selection flow are now present in `lib/ai/ai_chat_screen.dart` and `lib/desktop/launcher_ipc.dart`.
- [x] The license text was committed separately as `d4a0f16`. Current canonical checkout is clean with one local `main` branch and one worktree; the former signed-candidate worktree path and PID 33239 are absent.
- [ ] Physical iPhone installation journey and installed runtime remain unverified. No build, install, restart, or device operation was performed for this consolidation checkpoint.

### 2026-11-02 — Per-workload scan timing diagnostics

- [x] Integrated fixed-label aggregate scan/fingerprint timing into the bounded local runtime activity sample. Labels exclude paths, names, and account data.
- [x] `flutter test test/runtime_activity_monitor_test.dart` 통과(7/7). 설치 앱 `1.2.0+2611041843`의 `/Users/rogan/Library/Logs/Delete Fix/runtime-activity-2026-11-04.jsonl`에서 `project-scan`, `mac-app-scan`, `scan-fingerprint`의 고정 라벨별 count/total/max 누적 기록을 readback했다. 설치 런타임 계측 확인 완료.

### 2026-09-25 — 무선 연결 상태 오표시 수정

- [x] `devicectl` 텍스트의 `unavailable`을 `available`로 오인하던 파싱과, 페어링 UUID만으로 연결 처리하던 우회 판정을 제거. 구조화 JSON의 선택 기기 CoreDevice 터널 상태로 판정하도록 수정.
- [x] 활성 터널 + USB 미감지일 때만 진단/상태바에 **무선 연결됨** 표시. 페어링만 된 기기는 연결 끊김으로 남김.
- [x] Delete Fix `1.2.0+2609250930` 재빌드·설치·실행 확인. 화면은 현재 `Device disconnected`로 표시되어, 실제 연결이 회복됐다고 오인하지 않음.


### 2026-10-27 — Bonjour 감시 프로세스 종료 정리 (진행 중)

- [x] `DesktopHome.dispose()`에서 기존 `disposeMonitor()`를 호출하도록 연결했고, 대상 Dart 파일 분석과 diff 공백 검사를 통과했다.
- [x] `Process.start`와 `disposeMonitor()`가 경합해 늦게 뜬 `dns-sd` 자식이 남던 경로를 generation 무효화로 수정했다. 지연된 자식 프로세스 종료 회귀 테스트, scoped analyzer가 통과했고 commit `e0c9a8a`에 반영했다.
- [ ] 설치된 macOS 앱 종료 뒤 실제 `dns-sd` 종료 여부는 격리 UI/runtime 경로에서 확인해야 한다. 현재 SpaceO `host_health_unknown (colorsync_service_transition)`으로 화면을 열지 않았다.

### 2026-10-27 — Delete Fix AI 채팅 Google Drive 전송 (보류)

- [ ] Delete Fix AI 채팅에서 실제 Google OAuth 연결과 파일 전송·Drive 부모 폴더 readback 검증. 전용 프로젝트 `ninth-moment-512909-u1`은 만들었고 Drive API는 Enabled로 확인했지만, Google API Services User Data Policy 동의 단계에서 중지해 OAuth Client ID·로그인·파일 이동은 미완료다. 사용자가 Drive 작업 재개를 요청할 때 이어서 진행한다.

### 2026-11-04 — AI 채팅으로 프로젝트 검색·앱 연결 문제 복구

- [x] 소스 경로: 명시적 프로젝트 검색 복구 질문에 AI 채팅이 읽기 전용 스냅샷을 붙인다. 현재 스캔 상태/시각/개수, 검색 루트 존재 여부, Mac 앱 매칭을 보고하고, 메인 창 경로는 선택된 iPhone 연결 및 설치 앱 매칭도 덧붙인다. AI 지침은 미실행·진행 중을 “매칭 없음”으로 단정하지 않으며, 완료된 스캔에서 0개일 때만 프로젝트 다시 스캔을 안내하고 빌드·설치를 시작하지 않는다. `ProjectDiscoverySnapshot.read`와 `ai_chat_screen.dart`, `desktop_home.dart`를 대조했고 기존 focused snapshot test는 스캔을 시작·변경하지 않는 계약을 확인한다. 2026-11-05 `0e9217c`에서는 “앱이 안 보여요” 같은 일반 앱 문의에 경로가 첨부되지 않도록 분류를 좁혔고 “앱 매칭이 안 돼요”를 감지하는 회귀 검사 2개와 scoped analyze를 통과했다. 과거 `appDev` 루트에서 재스캔 후 67개 프로젝트와 RiseSync 네이티브 소스가 나타난 운영 사례는 별도 runtime evidence다.
- [ ] 읽기 전용 검색/선택 동작이 빌드·설치 작업을 시작하지 않도록 보장한다. 실제 기기 설치는 최신 기기 인벤토리 확인 후 사용자가 명시적으로 요청한 경우에만 별도 단계로 진행하고, Xcode 서명·프로비저닝 실패와 기기 연결 대기 등을 AI 채팅에 구분해 설명한다.
  - [x] 2026-11-05 source: 설치 확인창에 대상 iPhone을 표시하고 기기 ID를 IPC로 전달한다. 확인 뒤 실제 기기에서 앱 목록을 다시 읽고, 기기 선택·연결·인벤토리가 바뀌거나 조회에 실패하면 설치 전 중단한다. AI 작업 프롬프트에는 읽기 전용 조회·선택과 설치 단계를 구분하고, Xcode 연결 대기/대상 오류를 서명·프로비저닝 오류와 별도 진단하는 규칙 기반 설명을 추가했다. 변경 파일 분석은 새 오류 없이 끝났으며 기존 `parseMissingRelativePath` 테스트 전용 API 경고가 남았다. 새 테스트는 추가·실행하지 않았다. 실제 앱 UI·iPhone 설치 여정은 아직 확인하지 않았다.
- [x] 프로젝트 탐색 같은 일반 대화에서는 별도의 iOS 설치 의도 분류 API를 호출하지 않고, 설치·업데이트·영구 설치 설정 및 대기 중인 설치 확인/제외 응답만 분류한다. `test/ai_ios_candidate_references_test.dart`와 `test/project_discovery_snapshot_test.dart`로 분기와 검색 스냅샷의 읽기 전용 동작을 검증했다.
- [ ] 설치된 앱에서 해당 AI 검색 복구 질문을 보내 실제 응답에 스캔 상태·루트·앱 매칭·안전한 재검색 안내가 반영되는지 확인한다. 유료 모델 요청은 사용하지 않는다. 이 런타임 여정은 아직 실행하지 않았다.

### 2026-11-04 — Space Keeper uninstall contract

- [x] macOS Release 번들 리소스에 서명되는 `macos/Runner/SpaceKeeper/UninstallContract.json`을 추가하고 Xcode Resources phase에 연결했다. 앱 전용 Application Support 폴더와 bundle-ID Preferences plist는 최종 사용자 확인 뒤 휴지통으로 보낼 대상으로 선언하고, active 빌드 로그·래퍼·lock 파일이 섞인 Caches 폴더는 보존한다. 소스만 변경했으며 빌드·설치·제거는 아직 하지 않았다.
- [ ] Keychain 저장 로그인 정보와 선택 설치형 `dev.rogan.deletefix.install-queue` LaunchAgent를 완전히 제거하는 범위는 미완료다. 현재 소스 검색에서는 `flutter_secure_storage` 플러그인 등록만 있고 앱 코드 사용은 찾지 못했다. 선택형 LaunchAgent는 서명 계약에 `review-only`로 선언했다. Space Keeper는 정확한 plist와 launchd 상태가 모두 없을 때만 앱 제거를 허용하며, plist가 있거나 상태를 확인할 수 없으면 보존한다. 현재 Mac에서는 plist와 launchd 서비스가 없다. Keychain 소유 항목과 재설치/설치판 계약 readback은 별도 검증 전까지 완료로 표시하지 않는다.
- [ ] 같은 Xcode 서명 오류가 난 뒤 자동 대체 경로가 반복 실행되지 않게 하고, 작업이 실패·취소로 끝나면 연결된 Terminal 래퍼/스크립트 프로세스도 정상 종료되는지 검증한다. 2026-11-04 실제 RiseSync 작업에서 동일한 프로파일/계정 오류로 세 작업이 순차 실행됐고, UI가 실패/취소로 표시한 스크립트 세 개가 남아 있어 이번 작업에서 정상 종료 신호로 정리했다.
  - [x] 소스 반영: 실패·취소 시 해당 Terminal 작업 트리만 정리하고, Xcode 계정 누락 시 자동 수리 재시도·대체 경로·같은 배치 후속 설치를 멈춘다. 커밋 `647e1fc`, `0bee5c1`; Dart 분석 통과(기존 info 1건).
  - [x] 생성된 Terminal 셸을 실제로 실행하는 격리 테스트: Xcode 계정 누락 시 빌드 본문 1회만 실행하고 실패 sentinel 기록, 실행 중 취소 시 하위 프로세스를 종료하고 `cancelled` sentinel 기록. `flutter test test/terminal_build_watchdog_test.dart` 통과(30개).
  - [ ] 설치 앱 UI에서 실제 실패/취소 여정 및 queued job 차단을 확인한다. 현재 Xcode의 `No Accounts`는 소유자 로그인 조치가 필요한 상태이므로 실제 iPhone 빌드는 재시도하지 않는다.
- [ ] **Only Chat 기반 빌드·설치 복구 연결** — Delete Fix가 실패 로그와 현재 프로젝트·기기 상태를 최소화·비밀값 제거 후 Only Chat에 명시적인 Delete Fix 작업공간으로 전달한다. Only Chat이 현재 프로젝트/기기 상태를 읽어 원인을 분류하고, 허용된 안전 수정만 적용한 뒤 diff와 관련 검증 결과를 돌려주도록 연결한다. Apple 계정·팀 권한 등 소유자 조치가 필요한 경우 정확한 다음 행동을 안내하고 멈춘다. 같은 오류를 자동 반복하지 않으며, 원인 해결을 확인한 경우에만 제한된 재빌드 1회를 진행하고 빌드·설치·기기 readback을 각각 검증한다. 연결 오류·빈 응답·모델 오류는 자동 성공이나 재시도로 취급하지 않고 사용자가 볼 수 있는 원인과 복구 경로를 기록한다.
  - 2026-11-05: Delete Fix 저장소에서 Only Chat 로컬 API에 명시적 `workspaceDir`로 읽기 전용 요청을 보냈다. Qwen 2.5 3B 세션은 연결됐으나 유효한 진단 없이 빈/도구 찌꺼기 응답을 반환했다. GPT-6 Luna도 현재 별도 계정 인증이 필요한 상태로 확인되어 해당 모델 요청은 수행 가능한 연결로 보지 않는다. Only Chat이 새 요청을 받는 것과 실제로 쓸 수 있는 진단·안전 복구를 제공하는 것은 별도 단계다.
  - [x] 2026-11-05 Mac source slice: 실패 작업 로그 화면에 `Only Chat 진단` 버튼을 연결했다. 선택 작업의 제한된 로그만 비밀값·이메일을 가려 로컬 Only Chat으로 보내고, 프로젝트 작업공간·`file-read` 프로필·로컬 Qwen 2.5 3B를 고정한다. SSE 완료, 실제 모델 ID, 구조화 진단 형식을 확인하며 빈 응답·모델 오류·시간 초과는 성공이나 재시도로 처리하지 않는다. 결과는 읽기 전용 분석으로 표시하고 파일 수정·명령 실행·빌드·설치·재시도는 하지 않는다. 실행 UI 여정은 아직 확인하지 않았다.
  - [x] 2026-11-05 초록 `안전 복구 후 다시 빌드·설치` 버튼은 등록된 안전 수정이 성공한 경우에만 새 작업을 시작한다. 수정 규칙이 없으면 같은 빌드를 반복하지 않고 Only Chat 진단 또는 빨간 명시적 재시도를 안내한다. Only Chat 진단은 `/api/admin-manager/status`의 `chat.respond` 비가용 상태와 stale 모듈을 먼저 표시하며, AI Router가 원인이라고 단정하지 않는다.
  - 2026-11-05 당시 다음 단계: 설치 앱에서 사용자가 실패한 작업의 `Only Chat 진단`을 실행해 실제 로컬 추론·읽기 도구·응답 화면을 확인한다. 빈/오류 응답은 1회로 끝내며 같은 오류를 자동 재시도하지 않는다. 공유 실행 중인 Only Chat 서버는 이 작업에서 재시작하지 않는다. 2026-11-08 통합 수정 및 최신 검증은 아래 별도 항목에 기록한다.

### 2026-11-05 — 일반 휴대폰 앱 설치 요청 분류

- [x] `핸드폰에 안 깔려 있는 앱이 있으면 자동으로 깔아줄래?`처럼 iPhone이라고 직접 쓰지 않은 일반 요청도 읽기 전용 설치 후보 조회와 intent 분류로 연결되는 회귀 검사를 추가했다. 실제 구현은 `핸드폰`/`휴대폰`을 인식하며 Android 요청은 제외한다.
- [ ] 실제 선택 iPhone에서 설치 후보 조회와 제안 화면을 검증한다. 앱/기기 조작은 별도 사용자 설치 승인 뒤에만 한다.

### 2026-11-06 — 세 앱 연속 설치 실패와 AI 자동 복구 연결

- [x] 사용자가 세 앱 다운로드가 모두 실패했다고 보고했다. Delete Fix 설치 이력에서는 2026-11-06 현재 다섯 실패 이벤트(세 번 Isle/Detox 설치 스크립트, 두 번 Pomodoro extension bundle)가 확인되며, 기록상 서로 다른 프로젝트 루트는 두 곳이다. 세 번째로 사용자가 시도한 앱은 이 이력 구간에서 식별되지 않았다. Isle/Detox 프로젝트는 `tool/install_iphone.sh`가 `release_source_guard.py`에서 중단됐다. 현재 canonical 저장소에 여러 기능 파일의 미커밋 변경과 빌드 산출물이 있어 release source guard가 설치를 막는다. 이 가드는 의도된 보호 장치이며, Delete Fix가 이를 우회하거나 다른 작업의 파일을 자동 커밋하면 안 된다. 현재 기기의 Isle 앱은 `1.6.0+448`이고 소스는 `1.6.0+450`까지 올라와 있으므로, 소유자가 변경을 정본에 통합·커밋한 뒤 다시 설치해야 한다.
- [x] Auto Pomodoro native Xcode 경로에서 `com.rogan.pomodorocage.screentime`을 설치 대상 bundle로 받았지만 빌드 산출물은 호스트 앱 `com.rogan.pomodorocage`였다. Xcode 빌드는 성공했으나 버전 가드가 불일치로 중단했다. native Terminal 경로에 내장 확장 ID를 빌드된 호스트 앱 ID로 보정하는 처리를 추가했다. 실제 iPhone 재실행은 아직 검증하지 않았다.
- [ ] 실패 작업마다 프로젝트 루트, 선택한 product/target, host app 및 embedded extension 관계, bundle ID, source/build/installed 버전, 실제 중단 단계, 실패한 guard와 종료 코드를 한 건의 진단 카드로 모은다. “빌드 실패”, “버전 가드”, “서명·권한”, “기기 설치”, “앱 실행”을 분리해 표시하고, 실패 알림의 초록 버튼이 원인을 고친 작업인지 같은 명령 재시도인지 명확히 한다.
- [ ] Delete Fix ↔ Only Chat ↔ AI Router 연결을 하나의 상관 ID와 감사 기록으로 묶는다. 로그와 필요한 프로젝트 파일만 로컬에서 민감값 제거 후 Only Chat에 보내고, Router/provider 연결 상태·실제 선택 모델·응답 완료·구조화된 진단을 각각 확인한다. 버튼을 눌렀거나 API가 연결됐다는 사실만으로 AI 분석 성공이라고 표시하지 않는다. ChatGPT 경로도 같은 진단 요청/응답 계약을 구현하고 계정별 사용 가능 여부를 실제 응답으로 확인한다.
- [ ] 자동 수정은 AI가 지목한 파일·라인을 근거로 변경 제안 diff를 만들고, app-integration lease, 작업 소유권, canonical checkout, 기존 dirty hunk, bundle/version floor, signing entitlement를 적용 전에 확인한다. 기존 사용자·다른 작업의 dirty 파일은 수정·정리·스테이징·커밋하지 않는다. 승인된 안전 수정 allowlist에 없는 변경, 계정·프로비저닝·App Groups 권한 변경, 보안/OS 권한 조치는 자동 수행하지 않고 정확한 원인과 다음 조치를 안내한다.
- [ ] 원인 수정 후에만 Delete Fix의 guarded dispatcher를 한 번 실행한다. 빌드 산출물의 bundle/version/signature/entitlements, 기기의 기존 bundle/version, install 결과, installed version, launch/process readback을 서로 다른 단계로 검증한다. 실제 원인이 바뀌지 않은 동일 오류는 반복 빌드하지 않는다. 빌드 번호 후퇴·다른 프로젝트 산출물·Simulator `.app` 선택·빈 AI 응답·오래된 cached script는 차단한다.
- [ ] 회귀 시나리오에 이번 두 사례를 추가한다: (1) extension bundle이 선택되어도 host app을 설치·실행 대상으로 일관되게 정규화, (2) release source guard가 dirty canonical source를 거부하면 정확한 파일/guard/종료 코드와 안전한 다음 조치를 보여주고 우회 재시도하지 않음. 추가로 ChatGPT/Only Chat 응답 없음, Router 미연결, 서명 누락, 설치 성공 후 launch 실패를 각각 구별한다.
- [ ] 설치 앱 UI에서 세 앱 연속 실패를 한 번에 분석하는 실제 여정을 확인한다. 현재 로컬 source slice는 생성됐으나 앱 빌드·설치, iPhone 설치 readback, Only Chat/Router/ChatGPT 자동 수정 경로는 완료되지 않았다.

### 2026-11-06 — 전역 오류 디버거와 복구 화면 연결

- [x] 소스 연결 완료: `CrashSessionTracker.recordUncaught`가 개인정보를 노출하지 않는 배너 신호를 내고, `CrashRecoveryHost`가 기존 실패·오류 기록 화면으로 연결한다. 반복 동일 오류는 30초 내 배너를 억제한다. `e59a811`, `global_error_debugger_test.dart` 통과.
- [ ] 설치 앱의 실제 오류 발생 → 배너 표시 → 복구 화면 열기 여정은 UI 검증 대기. SpaceO 격리 화면 안전회로가 `host_health_unknown (colorsync_service_transition)`으로 막혀 있어 앱을 열지 않았다.

### 2026-11-08 — Delete Fix 복구 버튼을 Only Chat 대화형 흐름으로 통합

- [ ] 설치된 Delete Fix에서 실패 작업의 복구 버튼을 눌러 옆 Only Chat 미니 채팅이 열리고, 실패 로그·최신 프로젝트 경로가 전달되며, 사용자가 대화로 수정 요청을 이어갈 수 있는 실제 UI 여정을 검증한다. 이전 UI 조작은 `noWindowsAvailable`로 거부되어 클릭 여부를 확인하지 못했다.
- [x] 소스 연결: 기존 초록 안전 복구 버튼을 Only Chat 대화형 복구로 전환하고, 별도 Delete Fix AI 채팅 버튼은 같은 단일 흐름으로 통합한다. Only Chat의 `edit_file` 도구가 성공 완료된 경우에만 Delete Fix의 guarded 재빌드·설치를 한 번 요청한다. 원래 재시도, 최신 소스 재탐색, 치명 오류 및 사용자 조치 필요 차단은 보존한다.
- [x] 집중 정적 분석 통과: `dart analyze lib/desktop/job_drawer.dart lib/desktop/job_repair_and_retry.dart lib/desktop/only_chat_job_repair_window.dart` 오류 0건; 소스 커밋 `c998992`.
- [ ] 실패 작업 회귀 검증과 설치 앱의 클릭 → 대화 → 파일 수정 → guarded 재빌드/설치 여정을 확인한다. 설치본은 아직 `1.2.0+2611070013`이라 새 UI가 반영되지 않았다. Space Keeper가 관리하는 비만료 앱 백업 2개(`2611061748`, `2611061829`)가 한도에 차 있어 설치는 보류했다. 둘 다 같은 앱의 구버전이지만, 최신 롤백을 보존하면서 오래된 백업을 안전하게 정리하는 지원 경로는 아직 확인하지 못했다.
- [ ] 사용자 가설인 Vintage Pomodoro 락이 UI 입력을 막는지 조사한다. 현재 관측된 사실은 CUA의 `noWindowsAvailable` 응답뿐이며, Vintage Pomodoro 락의 활성 상태·잠금 소유자·대상 입력 경로는 아직 확인되지 않았다. 앱/화면 락, SpaceO 격리 상태, CUA 제어 경로를 구분해 기록한다.

### 2026-11-06 — Delete Fix 상태 확인

- [x] `deletefixctl status`에서 설치본 `1.2.0+2611061838`, `running=false`, 기존 롤백 번들 1개, 사용자 데이터 보존을 확인했다. 설치 앱의 deep/strict 서명 검증도 통과했고 CLI 안전성 테스트 3개가 통과했다.
- [x] 재시도는 저장된 Terminal 셸 명령을 실행하지 않도록 intent/target만 보관한다. iOS·Terminal 설치 재시도는 최신 프로젝트 검색 후 bundle ID와 소스 수정 시각으로 유일한 최신 검색 소스를 골라 새 빌드·설치를 시작하며, 소스가 없거나 동률이면 중단한다. APK/AAB/Mac 재빌드 버튼도 선택 프로젝트의 최신 코드로 새로 빌드한다고 명시하며, 기존 파일 재설치는 별도 동작으로 표시한다. 구현 커밋 `7667e39`, `a452b30`; `latest_ios_retry_source_test.dart` 7/7, `job_retry.dart`·`desktop_home.dart` analyze 통과.
- [x] Release `1.2.0+2611062055` 설치 완료. 최신 소스 재시도 문구(`a452b30`)·전역 오류 배너(`e59a811`)·Xcode 서명 알림(`80fa3ea`, 분류 테스트 5/5)을 포함하며, Developer ID deep/strict 서명과 `workflow-control verify-mac` 검증 통과. 빌드·설치 실행 파일 SHA-256이 일치한다. `deletefixctl status`에서 실행 중 아님, 사용자 데이터 보존, 롤백 1개를 확인했다. 유일한 롤백은 `1.2.0+2611062046`이다. 10월 28일 구형 Debug 번들 `1.2.0+1`(140MB)은 프로세스 미사용 확인 후 빌드 출력에서 휴지통으로 옮겼다. 영구 삭제는 거부되어 디스크 공간은 회수되지 않았다.
- [ ] 실패 작업의 실제 앱 UI에서 AI 진단·안전 복구·다시 시도 흐름, 전역 오류 디버거 배너 연결, 서명 알림을 각각 실행해 확인한다. 소스/CLI 존재와 화면 런타임 증거를 혼동하지 않는다.
  - 2026-11-06 UI 차단 근거: SpaceO가 격리 세션 생성에 `host_health_unknown (colorsync_service_transition)`로 거부했다. `spaceo doctor --json`에서 `display_safety_blocked`를 재확인했다. 물리 데스크톱은 건드리지 않았고, 운영자 안전 복구가 끝나기 전까지 UI 검증은 미완료다.
