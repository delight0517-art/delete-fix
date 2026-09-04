import 'dart:io';

/// Rough **native compile weight** from `pubspec.yaml` (Dart LOC is irrelevant
/// — Firebase/gRPC pull huge C++ trees into Xcode).
enum IosNativeDepTier {
  light,
  medium,
  heavy,
}

abstract final class IosNativeDepTierUtil {
  IosNativeDepTierUtil._();

  static Future<IosNativeDepTier> classify(String projectRoot) async {
    try {
      final File f = File('${projectRoot.trim()}/pubspec.yaml');
      if (!await f.exists()) return IosNativeDepTier.light;
      final String t = (await f.readAsString()).toLowerCase();
      int score = 0;
      if (t.contains('firebase_core') ||
          t.contains('firebase_analytics') ||
          t.contains('firebase_crashlytics')) {
        score += 1;
      }
      if (t.contains('firebase') || t.contains('firebase_')) score += 1;
      if (t.contains('cloud_firestore') || t.contains('firestore')) score += 2;
      if (t.contains('grpc')) score += 2;
      if (t.contains('google_sign_in')) score += 1;
      if (t.contains('google_maps')) score += 1;
      if (t.contains('video_player') || t.contains('camera')) score += 1;
      if (t.contains('sqlite') || t.contains('isar') || t.contains('drift')) {
        score += 1;
      }
      if (score >= 5) return IosNativeDepTier.heavy;
      if (score >= 2) return IosNativeDepTier.medium;
      return IosNativeDepTier.light;
    } catch (_) {
      return IosNativeDepTier.light;
    }
  }

  /// Xcode **incremental** device build (Release-iphoneos kept) — not cold clean.
  static String incrementalXcodeEtaBandKo(IosNativeDepTier t) => switch (t) {
        IosNativeDepTier.heavy => '4~12분',
        IosNativeDepTier.medium => '2~7분',
        IosNativeDepTier.light => '1~4분',
      };

  static String cleanBuildEtaBandKo(IosNativeDepTier t) => switch (t) {
        IosNativeDepTier.heavy => '12~25분',
        IosNativeDepTier.medium => '8~18분',
        IosNativeDepTier.light => '6~15분',
      };

  static String autoDetectLogLineKo(IosNativeDepTier t) {
    switch (t) {
      case IosNativeDepTier.heavy:
        return '▌ 자동 등급: **대형 네이티브 스택**(Firebase·Firestore·gRPC 등) — '
            '앱 UI가 작아도 Xcode가 C++ Pod를 오래 컴파일합니다. '
            '같은 Mac에서 **다른 재설치와 겹치면** 더 느려질 수 있어요.';
      case IosNativeDepTier.medium:
        return '▌ 자동 등급: **중간 네이티브**(Google 로그인·지도 등) — '
            '증분 빌드는 보통 수 분 단위입니다.';
      case IosNativeDepTier.light:
        return '▌ 자동 등급: **가벼운 네이티브** — 그래도 첫 기기 빌드는 '
            'Xcode·서명 때문에 1~4분은 흔합니다.';
    }
  }
}
