import 'flutter_ios_space_safe_build_link.dart';

/// Structural iOS build risks from the **folder path** (not Dart LOC).
abstract final class IosProjectPathRisk {
  IosProjectPathRisk._();

  static bool hasComma(String path) => path.contains(',');

  static bool hasSpace(String path) => path.contains(' ');

  /// Same rule as [FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild].
  static bool needsSpaceSafeMirror(String path) =>
      FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(path);

  static String describeKo(String path) {
    final List<String> bits = <String>[];
    if (hasComma(path)) {
      bits.add('경로에 **쉼표(,)**');
    }
    if (hasSpace(path)) {
      bits.add('**공백**');
    }
    if (bits.isEmpty) {
      return '경로 특수문자: 없음 (표준 빌드)';
    }
    return '경로: ${bits.join(' · ')} — Xcode `DART_DEFINES`·Pods가 깨지기 쉬워 '
        'Delete Fix는 **미러 복사본**에서만 빌드합니다.';
  }
}
