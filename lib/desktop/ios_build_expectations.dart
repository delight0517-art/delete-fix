import 'ios_device_rebuild_history.dart';
import 'ios_native_dep_tier.dart';

/// Logs why iOS release builds can take long and what Delete Fix does by default.
Future<void> logIosDeviceBuildExpectations(
  void Function(String line) append, {
  required String projectRoot,
  required IosNativeDepTier nativeTier,
}) async {
  append('');
  append('▌ ─── iOS 기기 빌드 · 예상 시간 (멈춘 게 아닐 수 있음) ───');
  append(IosNativeDepTierUtil.autoDetectLogLineKo(nativeTier));
  append(
    '▌ Dart만이 아니라 **Firebase / Firestore / gRPC** 등이 있으면 '
    'C++ Pod 수천 단위를 Xcode가 같이 컴파일합니다. 로그가 조용해도 '
    '30초마다 진행 상황을 찍습니다.',
  );
  append('▌ | 상황 | 대략 |');
  append(
    '▌ | **증분** (`Release-iphoneos` 유지) | '
    '**${IosNativeDepTierUtil.incrementalXcodeEtaBandKo(nativeTier)}** |',
  );
  append(
    '▌ | **전체 클린** (`Release-iphoneos` 삭제) | '
    '**${IosNativeDepTierUtil.cleanBuildEtaBandKo(nativeTier)}** |',
  );
  append('▌ | `flutter pub get` 만 | 수십 초 |');
  append(
    '▌ Delete Fix 기본: **`Release-iphoneos` 는 지우지 않음** → 두 번째 빌드부터 '
    '훨씬 빨라집니다. 정말 꼬였을 때만 작업 창의 「전체 iOS 클린 빌드」를 쓰세요.',
  );

  if (nativeTier == IosNativeDepTier.heavy) {
    append(
      '▌ 이 등급에서는 **첫 증분도 5분 이상** 나오는 것이 흔합니다 — '
      'CPU 400~600%·컴파일 워커 수십 개는 정상입니다.',
    );
  }

  await IosDeviceRebuildHistory.logLastDurationPreamble(
    append,
    projectRoot: projectRoot,
  );
  append('▌ ─────────────────────────────────────────');
  append('');
}
