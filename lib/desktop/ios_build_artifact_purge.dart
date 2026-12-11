import 'dart:io';

import 'flutter_ios_project_safety.dart';

/// How aggressively Delete Fix clears `build/ios` before a device reinstall.
enum IosBuildArtifactPurgeMode {
  /// **Default · fast:** `iphoneos/Runner.app` + `XCBuildData` only.
  /// Keeps `Release-iphoneos` so Firebase/gRPC Pods stay compiled (~2–8분 증분).
  incremental,

  /// **Slow (~10–20분):** also removes `Release-iphoneos` etc. (cold Pod compile).
  full,
}

/// Folders removed in [IosBuildArtifactPurgeMode.incremental] only.
const Set<String> _incrementalPurgeDirNames = <String>{
  'XCBuildData',
};

/// All Flutter device/simulator compile output dirs (includes [Release-iphoneos]).
const Set<String> _fullPurgeDirNames = <String>{
  'iphoneos',
  'Release-iphoneos',
  'Debug-iphoneos',
  'Profile-iphoneos',
  'Release-iphonesimulator',
  'Debug-iphonesimulator',
  'Profile-iphonesimulator',
  'XCBuildData',
};

Set<String> _dirNamesForMode(IosBuildArtifactPurgeMode mode) {
  switch (mode) {
    case IosBuildArtifactPurgeMode.incremental:
      return _incrementalPurgeDirNames;
    case IosBuildArtifactPurgeMode.full:
      return _fullPurgeDirNames;
  }
}

/// Clears stale iOS build outputs before `flutter build ios --release`.
///
/// Skips when [rootDir] fails [isSafeFlutterProjectRootForDestructiveIosCommands].
Future<void> purgeIosBuildArtifacts(
  void Function(String line) appendLine,
  String rootDir, {
  IosBuildArtifactPurgeMode mode = IosBuildArtifactPurgeMode.incremental,
}) async {
  if (!await isSafeFlutterProjectRootForDestructiveIosCommands(rootDir)) {
    appendLine(
      '▌ `build/ios` 자동 정리 건너뜀: 프로젝트 루트 안전 검사를 통과하지 못했습니다.',
    );
    return;
  }
  try {
    final Directory d = Directory('$rootDir/build/ios');
    if (!await d.exists()) {
      appendLine('▌ 기존 iOS 빌드 출력 없음 — 최신 소스로 새로 빌드합니다.');
      return;
    }
    switch (mode) {
      case IosBuildArtifactPurgeMode.incremental:
        appendLine(
          '▌ 자동(빠른 증분): `Runner.app` + `XCBuildData` 만 정리합니다. '
          '**`Release-iphoneos`·Pod 산출물은 유지** → 전체 재컴파일(10~20분)을 '
          '피합니다.',
        );
      case IosBuildArtifactPurgeMode.full:
        appendLine(
          '▌ 자동(전체 클린): `Release-iphoneos` 포함 기기·시뮬레이터 산출물을 '
          '지웁니다. **첫 빌드급(10~20분)** 이 걸릴 수 있어요.',
        );
    }
    final Set<String> targets = _dirNamesForMode(mode);
    int removed = 0;
    await for (final FileSystemEntity e in d.list(followLinks: false)) {
      if (e is! Directory) continue;
      final String base = e.path.split(Platform.pathSeparator).last;
      if (!targets.contains(base)) continue;
      try {
        await e.delete(recursive: true);
        removed++;
        appendLine('▌ ✓ 제거: build/ios/$base');
      } catch (err) {
        appendLine('▌ ⚠ build/ios/$base 제거 실패: $err');
      }
    }
    final Directory runnerOnly = Directory(
      '$rootDir/build/ios/iphoneos/Runner.app',
    );
    if (await runnerOnly.exists()) {
      try {
        await runnerOnly.delete(recursive: true);
        appendLine('▌ ✓ 제거: build/ios/iphoneos/Runner.app');
        removed++;
      } catch (err) {
        appendLine('▌ ⚠ Runner.app 제거 실패: $err');
      }
    }
    if (removed == 0) {
      appendLine('▌ (지울 대상이 없었습니다 — 첫 빌드이거나 이미 비어 있음)');
    }
  } catch (e) {
    appendLine('▌ ⚠ build/ios 정리: $e — 그대로 빌드를 시도합니다');
  }
}

