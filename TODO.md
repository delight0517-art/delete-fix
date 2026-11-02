# Delete Fix — 프로젝트 TODO

> **쉬운 설명:** 이 파일은 “지금 뭘 해야 하지?”를 적어 두는 **할 일 노트**예요.  
> 체크 `[x]` = 끝난 일 · `[ ]` = 아직 할 일.  
> **당신이 직접 지운 항목은 AI가 다시 넣지 않아요** — 필요하면 말해 주세요.

**앱 버전 (코드):** `1.2.0+1` · 최근 릴리즈 빌드: `2607022117` · 실제 설치본은 앱 **우하단 배지**로 확인

---

## 🎯 1. NEXT ACTIONS (Immediate Focus)

- [ ] **Delete Fix 앱 다시 빌드** — `./scripts/build_release.sh` 실행 후 우하단 배지가 최신인지 확인  
  - *왜?* Terminal 스크립트·자동 설치 코드는 **앱을 새로 깔아야** 반영돼요.

- [ ] **4vpnBlocker · Mac 탭 「Mac 빌드 (Terminal)」 다시 실행** — 새 `mac_build_4vpnBlocker.sh` 생성되는지 확인  
  - *기대:* 스킴 **Veli**(메인 앱), iOS 빌드 후 **USB iPhone** 있으면 `devicectl install` + 실행 시도

- [ ] **터미널 로그 확인** — `▌ ✓ 폰에 설치됨` / `▌ 앱 실행 시도` 가 나오는지, 실패 시 Xcode **Signing & Capabilities → Team** (유료 Developer Program)

- [x] ~~**Android flavor APK** (`app-editor-release.apk`) — Flutter “APK 없음” 오탐 시에도 adb 설치 계속 + `--flavor` 자동~~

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
### 2026-11-02 — Per-workload scan timing diagnostics

- [x] Integrated fixed-label aggregate scan/fingerprint timing into the bounded local runtime activity sample. Labels exclude paths, names, and account data.
- [ ] Focused test execution and installed runtime JSONL readback remain pending; this source-only commit is not runtime proof.

### 2026-11-02 — scanner / launcher IPC 통합 상태

- [x] Cancellable project/Mac-app scans integrated at ebf1b7c0c6fe768e63ed94eafccb9521781f9849; focused tests 11/11 and scoped analyzer passed.
- [x] Launcher IPC transport integrated at 6c601589dc573af728afa168469782f4e19b6c8b; only launcher_ipc.dart and the exact IPC binding hunk/imports in desktop_home.dart were committed; targeted analyzer passed.
- [ ] AI chat callers and iPhone installation journey remain in the mixed dirty tree; review and integrate as a separate owned slice.
- [ ] Preserve the remaining 117 dirty status entries until each feature is mapped and reconciled; no broad staging.
- [ ] No integrated app build/install/restart or iPhone runtime proof has been performed.
