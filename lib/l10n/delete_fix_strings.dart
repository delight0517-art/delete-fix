import 'locale_controller.dart';

/// In-app copy keyed by [LocaleController.instance.resolveLangCode].
///
/// Keep messages short; prefer linking to [showFullDiskAccessGuideSheet] for
/// long FDA explanations.
class DeleteFixStrings {
  DeleteFixStrings._(this._lang);
  final String _lang;

  /// Reads the current controller language (call from widgets rebuilt when the
  /// controller notifies).
  factory DeleteFixStrings.current() =>
      DeleteFixStrings._(LocaleController.instance.resolveLangCode());

  String _t({required String en, required String ko, required String ja}) {
    switch (_lang) {
      case 'ko':
        return ko;
      case 'ja':
        return ja;
      default:
        return en;
    }
  }

  // ——— Language UI ———
  String get languageMenuTooltip =>
      _t(en: 'Interface language', ko: '화면 언어', ja: '表示言語');

  String get languageFollowSystem => _t(
    en: 'Follow macOS (recommended)',
    ko: 'macOS 시스템과 같음 (권장)',
    ja: 'macOSに合わせる（推奨）',
  );

  String get languageEnglish => _t(en: 'English', ko: 'English', ja: 'English');

  String get languageKorean => _t(en: 'Korean · 한국어', ko: '한국어', ja: '韓国語');

  String get languageJapanese => _t(en: 'Japanese · 日本語', ko: '日本語', ja: '日本語');

  // ——— Full Disk Access ———
  String get whichFullDiskEntry => _t(
    en: 'Which Full Disk Access toggle?',
    ko: '전체 디스크 접근에서 무엇을 켜나요?',
    ja: 'フルディスクアクセスで何をON？',
  );

  String get fullDiskAccess =>
      _t(en: 'Open Full Disk Access', ko: '전체 디스크 접근 열기', ja: 'フルディスクアクセスを開く');

  String get fullDiskWhichRowHelp =>
      _t(en: 'Which row to enable?', ko: '무엇을 켜야 하나요?', ja: 'どれをON？');

  String fdaGuideLead(String displayName) => _t(
    en:
        'System Settings lists many unrelated items (often named "applet"). '
        'For Delete Fix you only enable the main app row — not random applets.',
    ko:
        '시스템 설정에는 관계없는 항목(이름이 "applet" 인 것들)이 아주 많이 보일 수 있어요. '
        'Delete Fix 는 **이 앱 본체($displayName)** 한 줄만 켜면 됩니다.',
    ja: '設定には無関係な「applet」などが並びます。Delete Fix は**$displayName**の1行だけをONにします。',
  );

  String fdaGuideLookFor(String displayName, String stamp) => _t(
    en:
        'Turn ON the row named **$displayName** (same as the window title). '
        'If unsure, match the version line: $stamp.',
    ko:
        '목록에서 **$displayName** (창 제목과 같은 이름)을 켜세요. '
        '헷갈리면 앱 하단 버전 줄과 짝을 맞추면 됩니다: $stamp',
    ja: '**$displayName**（ウィンドウタイトルと同じ）をON。迷ったら $stamp で照合。',
  );

  String get fdaGuideNotApplet => _t(
    en:
        'Do not enable many "applet" lines at random — those are usually '
        'AppleScript or other tools, not Delete Fix.',
    ko:
        '"applet" 이라는 이름이 여러 개 있어도 무작정 켤 필요는 없어요. '
        '대개 AppleScript·다른 도구이며 Delete Fix 가 아닙니다.',
    ja: '複数の「applet」を推測でONにしないでください（別ツールです）。',
  );

  String fdaGuidePlusPath(String path) => _t(
    en:
        'Tip: click **+** in Full Disk Access, press **⇧⌘G**, paste this path, '
        'then pick Delete Fix:\n$path',
    ko: '팁: 목록 아래 **+** → **⇧⌘G** → 아래 경로 붙여 넣기 → Delete Fix 선택:\n$path',
    ja: 'ヒント:「+」→**⇧⌘G**→貼り付け:\n$path',
  );

  String get fdaRevealInFinder => _t(
        en: 'Reveal Delete Fix in Finder',
        ko: 'Finder에서 이 앱 보이기',
        ja: 'Finderで表示',
      );

  String fdaMissingInstall(String path) => _t(
    en: 'Not found at $path — install Delete Fix to Applications first.',
    ko: '$path 에 앱이 없어요. 먼저 Applications 폴더에 설치해 주세요.',
    ja: '$path がありません。先にインストールしてください。',
  );

  String get fdaCopyBundleId =>
      _t(en: 'Copy bundle identifier', ko: '번들 ID 복사', ja: 'バンドルIDをコピー');

  String fdaCopiedBundle(String bid) =>
      _t(en: 'Copied: $bid', ko: '복사했어요: $bid', ja: 'コピーしました: $bid');

  // ——— Device card & errors ———
  String get retryDeviceScan => _t(en: 'Search again', ko: '다시 검색', ja: '再検索');

  String get openXcodeDevices =>
      _t(en: 'Xcode → Devices', ko: 'Xcode → Devices 열기', ja: 'Xcode → デバイス');

  String get openPrivacySettings => _t(
        en: 'System Settings → Privacy',
        ko: '시스템 설정 → 개인정보',
        ja: 'システム設定 → プライバシー',
      );

  String get installCommandLineTools => _t(
        en: 'Install Command Line Tools',
        ko: 'Command Line Tools 설치',
        ja: 'コマンドラインツールを入れる',
      );

  String get openXcodeInAppStore => _t(
        en: 'Xcode in App Store',
        ko: 'App Store에서 Xcode 보기',
        ja: 'App StoreでXcode',
      );

  String get tryAgain => _t(en: 'Try again', ko: '다시 시도', ja: '再試行');

  String get deviceScanning => _t(
        en: 'Looking for connected devices…',
        ko: '연결된 기기 검색 중…',
        ja: '接続中のデバイスを検索…',
      );

  String get noIphoneConnected => _t(
        en: 'No iPhone connected',
        ko: '연결된 iPhone이 없어요',
        ja: 'iPhoneが接続されていません',
      );

  String get trustCableHint => _t(
    en: 'Connect with a cable, unlock the phone, and tap Trust if prompted.',
    ko: '케이블로 연결하고 잠금을 해제한 뒤, "이 컴퓨터를 신뢰"를 눌러 주세요.',
    ja: 'ケーブル接続・ロック解除・「このコンピュータを信頼」をタップ。',
  );

  /// iPhone tab — devicectl listed the device and installed apps were fetched OK.
  String get connectedAppsListReady => _t(
        en: 'Connected · installed apps verified',
        ko: '연결됨 · 설치된 앱 목록 확인됨',
        ja: '接続済み・インストール済みアプリ一覧を確認',
      );

  /// Device row visible from CoreDevice, still querying app inventory.
  String get deviceSeenLoadingApps => _t(
        en: 'Device recognized · loading installed apps…',
        ko: '기기 인식됨 · 설치된 앱 목록 불러오는 중…',
        ja: 'デバイス認識済み・アプリ一覧を読み込み中…',
      );

  /// Listed in devicectl but `device info apps` failed or timed out.
  String get deviceSeenAppsNotListed => _t(
        en: 'Device recognized · cannot read app list (tunnel/Xcode)',
        ko: '기기 인식됨 · 앱 목록을 못 읽었어요 (터널/Xcode)',
        ja: 'デバイス認識済み・アプリ一覧を取得できません（トンネル/Xcode）',
      );

  String get deviceLinkConnected =>
      _t(en: 'Device connected', ko: '기기 연결됨', ja: 'デバイス接続済み');

  String deviceLinkConnectedNamed(String name) => _t(
    en: 'Device connected · $name',
    ko: '기기 연결됨 · $name',
    ja: 'デバイス接続済み · $name',
  );

  String get deviceLinkWirelessConnected =>
      _t(en: 'Wireless connected', ko: '무선 연결됨', ja: 'ワイヤレス接続済み');

  String deviceLinkWirelessConnectedNamed(String name) => _t(
    en: 'Wireless connected · $name',
    ko: '무선 연결됨 · $name',
    ja: 'ワイヤレス接続済み · $name',
  );

  String get deviceLinkDisconnected => _t(
        en: 'Device disconnected — check cable, unlock, then refresh',
        ko: '기기 연결 끊김 — 케이블·잠금 해제 후 새로 고침',
        ja: 'デバイス切断 — ケーブル・ロック解除後に更新',
      );

  String get deviceLinkChecking =>
      _t(en: 'Checking device connection…', ko: '기기 연결 확인 중…', ja: '接続を確認中…');

  String get deviceLinkRecovering => _t(
    en: 'Auto-checking link (USB OK · warming CoreDevice)…',
    ko: '연결 자동 검열 중 (USB 정상 · CoreDevice 웜업)…',
    ja: '接続を自動確認中（USB正常・CoreDeviceウォームアップ）…',
  );

  String get deviceLinkUnknown =>
      _t(en: 'No iPhone selected', ko: '선택된 iPhone 없음', ja: 'iPhone未選択');

  String get deviceLinkRefresh => _t(en: 'Refresh', ko: '새로 고침', ja: '更新');

  String get lastCheckedPrefix =>
      _t(en: 'Last check', ko: '마지막 확인', ja: '最終確認');

  String get dropAfterConnectHint => _t(
        en: 'After phone connects · drop to install',
        ko: '폰 연결 후 · 설치용 드롭',
        ja: '接続後・ここにドロップしてインストール',
      );

  String get dropTypesHere => _t(
        en: 'Drag these into the window',
        ko: '이 타입들을 창으로 끌어다 놓기',
        ja: 'これらをウィンドウにドラッグ',
      );

  String get dropHintFullDisk => _t(
        en: 'If folders are ignored: Full Disk Access',
        ko: '폴더가 안 잡히면: 전체 디스크 접근',
        ja: 'フォルダが無視される → フルディスクアクセス',
      );

  String get techDetailsExpand => _t(
    en: 'Full technical log (copy)',
    ko: '기술 정보 전체 (긴 로그 · 복사용)',
    ja: '技術ログ全文（コピー）',
  );

  String get copyAll => _t(en: 'Copy all', ko: '전체 복사', ja: 'すべてコピー');

  String get copiedTech =>
      _t(en: 'Copied technical details.', ko: '기술 정보를 복사했어요.', ja: 'コピーしました。');

  // ——— App bar & tabs (high-traffic) ———
  String get appLauncher => _t(en: 'App launcher', ko: '앱 런처', ja: 'アプリランチャー');

  String get refreshAllTooltip => _t(
        en: 'Refresh all (F5 / ⌘R)',
        ko: '전체 새로고침 (F5 / ⌘R)',
        ja: 'すべて更新 (F5 / ⌘R)',
      );

  String get buildThisApp =>
      _t(en: 'Build this app', ko: '이 앱 빌드', ja: 'このアプリをビルド');

  String get buildThisAppTooltip => _t(
        en: 'Reinstall Delete Fix to /Applications via build_release.sh',
        ko: 'build_release.sh 로 /Applications 에 Delete Fix 다시 설치',
        ja: 'build_release.sh で /Applications に再インストール',
      );

  String get buildStampTooltip => _t(
        en: 'Tap for build info (compare with AI/agents)',
        ko: '탭하면 빌드 안내 · AI/작업자와 비교용 번호',
        ja: 'タップでビルド情報',
      );

  String get iphoneTabHint => _t(
    en: 'Pick a connected phone, manage apps · drop source folders on the top strip to register.',
    ko: '연결된 폰을 보고, 거기 깔린 앱을 다루기 · 위 줄에 소스 폴더를 놓아도 등록됩니다',
    ja: '接続したiPhoneとアプリ。上の帯にソースフォルダをドロップして登録。',
  );

  String get macTabHint => _t(
    en: 'Apps on this Mac, provenance & logs · drop source folders on the top strip.',
    ko: '이 Mac에 깔린 앱을 보고, 출처/플랫폼/로그까지 확인 · 위 줄에 소스 폴더를 놓아도 등록됩니다',
    ja: 'このMacのアプリとログ。上の帯にソースをドロップ。',
  );

  String get moreMenuTooltip => _t(en: 'More', ko: '더보기', ja: 'その他');

  String get aiChatTooltip =>
      _t(en: 'Open AI chat', ko: 'AI 채팅 열기', ja: 'AIチャットを開く');

  String get storageReportInbox =>
      _t(en: 'Storage report inbox', ko: '저장공간 보고함', ja: 'ストレージレポート');

  String get storageReportReceived => _t(
    en: 'Storage report received',
    ko: '저장공간 보고를 받았어요',
    ja: 'ストレージレポートを受信しました',
  );

  String get storageReportTitle =>
      _t(en: 'Storage status report', ko: '저장공간 상태 보고', ja: 'ストレージ状態レポート');

  String get storageReportEmpty => _t(
    en: 'No report has been sent from Space Steward yet.',
    ko: '아직 공간지킴이에서 보낸 보고서가 없어요.',
    ja: 'Space Stewardからのレポートはまだありません。',
  );

  String get storageReportUnreadable => _t(
    en: 'The latest storage report could not be read.',
    ko: '최신 저장공간 보고서를 읽을 수 없어요.',
    ja: '最新のストレージレポートを読み込めません。',
  );

  String storageReportUpdated(String source, String timestamp) => _t(
    en: 'From $source · $timestamp',
    ko: '$source에서 보냄 · $timestamp',
    ja: '$sourceから · $timestamp',
  );

  String storageReportVolume(String free, String total) => _t(
    en: '$free GiB free of $total GiB',
    ko: '전체 $total GiB 중 $free GiB 사용 가능',
    ja: '全$total GiB中、空き$free GiB',
  );

  String get storageReportNoFindings => _t(
    en: 'No additional findings were included.',
    ko: '추가 조사 결과가 포함되지 않았어요.',
    ja: '追加の調査結果はありません。',
  );

  String storageReportNextAction(String action) =>
      _t(en: 'Next: $action', ko: '다음 조치: $action', ja: '次の対応: $action');

  String storageReportSeverity(String severity) => switch (severity) {
    'critical' => _t(en: 'Critical', ko: '긴급', ja: '重大'),
    'warning' => _t(en: 'Warning', ko: '주의', ja: '注意'),
    _ => _t(en: 'Info', ko: '정보', ja: '情報'),
  };

  String get storageReportClose => _t(en: 'Close', ko: '닫기', ja: '閉じる');

  String get copyDiagnosticsBundleTooltip => _t(
        en: 'Copy failures, logs, AI chats, and recent job output',
        ko: '실패·errors.log·ai.log·AI 대화·최근 작업 로그 한 번에 복사',
        ja: '失敗・ログ・AIチャット・ジョブ出力をまとめてコピー',
      );

  String get failuresLogTooltip => _t(
    en: 'Failure log — mark resolved',
    ko: '실패 기록 보기 · 해결됨/만료 처리',
    ja: '失敗ログ',
  );

  String get onboardingReplayTooltip =>
      _t(en: 'Show onboarding again', ko: '도움말 다시 보기', ja: 'オンボーディングを再表示');

  String get phoneDiagnosticsTooltip =>
      _t(en: 'Phone diagnostics overview', ko: '폰 상태 한눈에 보기', ja: 'iPhoneの診断');

  String get macDiagnosticsTooltip => _t(
        en: 'Mac diagnostics & app error logs',
        ko: 'Mac 상태 / 실행 중 앱 에러 로그 한눈에 보기',
        ja: 'Mac診断とエラーログ',
      );

  String get iphoneLinkContextTooltip => _t(
        en: 'Mac ↔ iPhone link check (USB, CoreDevice, firewall)',
        ko: 'Mac↔iPhone 연결 환경 (USB·CoreDevice·방화벽 요약)',
        ja: 'MacとiPhoneの接続診断（USB/CoreDevice）',
      );

  String get crashesTooltip =>
      _t(en: 'Crash history', ko: '폰이 자주 멈출 때 (기록)', ja: 'クラッシュ履歴');

  String get internalLogTooltip => _t(
        en: 'App console — live activity & logs',
        ko: '앱 콘솔 (지금 뭐 하는 중)',
        ja: 'アプリコンソール（実行状況）',
      );

  String get menuOpenFullDiskPane => _t(
        en: 'Open Full Disk Access…',
        ko: '전체 디스크 접근 열기',
        ja: 'フルディスクアクセスを開く…',
      );

  String get menuOpenFullDiskSubtitle => _t(
        en: 'When folder drops fail',
        ko: '폴더 드롭이 안 잡힐 때',
        ja: 'フォルダドロップが効かないとき',
      );

  String get menuWhichFullDiskRow => _t(
    en: 'Which toggle for Delete Fix?',
    ko: 'Delete Fix 는 목록에서 어느 항목?',
    ja: 'Delete FixはどれをON？',
  );

  String get refreshChipBusy =>
      _t(en: 'Refreshing…', ko: '새로고침 중…', ja: '更新中…');

  String get refreshChipNever =>
      _t(en: 'Not loaded yet', ko: '아직 안 읽음', ja: '未読込');

  String refreshChipSummary(DateTime newest) {
    final String r = formatRelative(newest);
    return _t(en: '$r · refresh', ko: '$r 확인', ja: '$r · 更新');
  }

  String get refreshChipTooltipNever => _t(
        en: 'Never loaded. Tap to read.',
        ko: '한 번도 읽지 않았어요. 눌러서 읽기',
        ja: '未読込。タップで取得',
      );

  String refreshChipTooltip(String hms) => _t(
        en: 'Last check: $hms\nTap to refresh (F5 / ⌘R)',
        ko: '마지막 확인: $hms\n눌러서 다시 읽기 (F5 / ⌘R)',
        ja: '最終確認: $hms\nタップで更新 (F5 / ⌘R)',
      );

  String get topStripSnackbarFoldersOnly => _t(
        en: 'Drop only source folders on this strip. Use the blue zone for .ipa / .app.',
        ko: '이 줄에는 폴더(소스 루트)만 드롭하세요. .ipa·.app 은 파란 설치 칸으로.',
        ja: 'この帯にはフォルダのみ。.ipa/.appは青いエリアへ。',
      );

  String get appsSectionSubtitleNever => _t(
        en: 'Never loaded — tap refresh',
        ko: '아직 안 읽음 — 새로고침을 눌러주세요',
        ja: '未読込 — 更新をタップ',
      );

  String appsSectionSubtitleWithTimes(String appsHms, String appsRel) => _t(
    en: 'Last app list: $appsHms ($appsRel)',
    ko: '마지막 새로고침: $appsHms ($appsRel)',
    ja: '最終: $appsHms ($appsRel)',
  );

  String relativeTimeSeconds(int n) =>
      _t(en: '${n}s ago', ko: '${n}초 전', ja: '${n}秒前');

  String relativeTimeMinutes(int n) =>
      _t(en: '${n}m ago', ko: '${n}분 전', ja: '${n}分前');

  String relativeTimeHours(int n) =>
      _t(en: '${n}h ago', ko: '${n}시간 전', ja: '${n}時間前');

  /// HH:mm:ss (locale-neutral clock).
  String formatTimeHms(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  String formatRelative(DateTime t) {
    final Duration diff = DateTime.now().difference(t);
    if (diff.inSeconds < 5) {
      return _t(en: 'just now', ko: '방금', ja: 'たった今');
    }
    if (diff.inSeconds < 60) return relativeTimeSeconds(diff.inSeconds);
    if (diff.inMinutes < 60) return relativeTimeMinutes(diff.inMinutes);
    if (diff.inHours < 24) return relativeTimeHours(diff.inHours);
    return formatTimeHms(t);
  }

  // ——— devicectl / CoreDevice friendly errors ———
  String get errorCoreDeviceHeadline => _t(
        en: 'Phone–Mac link dropped or is unstable',
        ko: '폰과 맥 사이 연결이 끊겼거나 불안정해요',
        ja: 'iPhoneとMacの接続が不安定です',
      );

  String get errorCoreDeviceLine1 => _t(
    en: 'This is usually **USB / lock screen / trust / Developer Mode**, not a code bug.',
    ko: '이건 코드 오류라기보다, **USB / 잠금 화면 / 신뢰 / 개발자 모드** 쪽에서 자주 나옵니다.',
    ja: '多くは**USB・ロック画面・信頼・デベロッパモード**由来で、コード不具合ではありません。',
  );

  String get errorCoreDeviceLine2 => _t(
        en: 'Try the steps below, then tap **Search again**.',
        ko: '아래를 한 번에 해보고 「다시 검색」을 눌러 주세요.',
        ja: '下を試してから**再検索**。',
      );

  String get errorCoreDeviceLine3 => _t(
        en: '• Re-plug the cable and keep the phone **unlocked**.',
        ko: '• 케이블을 다시 꽂고, 폰 잠금을 **해제**한 상태로 두세요.',
        ja: '• ケーブルを差し直し、**ロック解除**を維持。',
      );

  String get errorCoreDeviceLine4 => _t(
        en: '• If **Trust This Computer** appears on the phone, tap **Trust**.',
        ko: '• 폰에 "이 컴퓨터를 신뢰"가 떠 있으면 **신뢰**를 눌러 주세요.',
        ja: '• 「このコンピュータを信頼」なら**信頼**。',
      );

  String get errorCoreDeviceLine5 => _t(
    en: '• **Settings → Privacy & Security → Developer Mode**: if off, turn on (may require restart).',
    ko: '• **설정 → 개인정보 보호 및 보안 → 개발자 모드**가 꺼져 있으면 켜고 재부팅이 필요할 수 있어요.',
    ja: '• **設定 → プライバシーとセキュリティ → デベロッパモード**がOFFならON（再起動の場合あり）。',
  );

  String get errorCoreDeviceLine6 => _t(
    en: '• Open Xcode once and check **Window → Devices and Simulators** for the same device.',
    ko: '• Xcode를 한 번 열고 **Window → Devices and Simulators**에서 같은 기기가 보이는지 확인해 보세요.',
    ja: '• Xcodeで **Window → Devices and Simulators** に同じ端末があるか確認。',
  );

  String get errorDevicectlHeadline => _t(
        en: 'Could not run devicectl',
        ko: '기기 도구(devicectl)를 실행하지 못했어요',
        ja: 'devicectl を実行できませんでした',
      );

  String get errorDevicectlLine1 => _t(
        en: 'Install **Xcode** or **Command Line Tools**, then try again.',
        ko: 'Xcode 또는 **Command Line Tools**가 필요합니다.',
        ja: '**Xcode** または **Command Line Tools** が必要です。',
      );

  String get errorDevicectlLine2 => _t(
        en: 'Use the buttons below to install tools or open Xcode.',
        ko: '아래 「Command Line Tools 설치」 또는 Xcode를 설치한 뒤 다시 시도해 주세요.',
        ja: '下のボタンからツールを入れて再試行してください。',
      );

  String get errorGenericHeadline =>
      _t(en: 'Something went wrong', ko: '문제가 생겼어요', ja: '問題が発生しました');

  String get errorGenericLine1 => _t(
        en: 'Expand **Full technical log** below to copy details.',
        ko: '아래 「기술 정보 전체」를 펼치면 자세한 로그를 복사할 수 있어요.',
        ja: '下の**技術ログ全文**で詳細をコピーできます。',
      );

  String get errorGenericLine2 => _t(
        en: 'Tap **Search again**, or check the cable and lock screen.',
        ko: '그대로 「다시 검색」을 눌러 보거나, 케이블·잠금 화면을 확인해 주세요.',
        ja: '**再検索**するか、ケーブルとロック画面を確認。',
      );

  String get installCltHint => _t(
        en: 'macOS shows the Command Line Tools installer.',
        ko: 'macOS가 Xcode CLT 설치 창을 띄웁니다.',
        ja: 'macOSがCLTインストーラを表示します。',
      );

  String get openXcodeDevicesHint => _t(
        en: 'Brings Xcode forward and opens Window → Devices and Simulators.',
        ko: 'Xcode를 활성화하고 Window → Devices and Simulators를 엽니다.',
        ja: 'Xcodeを前面にし、デバイスウィンドウを開きます。',
      );

  String get fullDiskActionHint => _t(
    en: 'Add Delete Fix here when deep folder drops are blocked.',
    ko: '깊은 폴더 트리 드롭이 막힐 때 Delete Fix를 여기에 추가하세요.',
    ja: '深いフォルダのドロップがブロックされるときに追加。',
  );

  String get deviceRowRefreshTooltip =>
      _t(en: 'Refresh phone list', ko: '폰 다시 확인', ja: '端末リストを更新');
}
