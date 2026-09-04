import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/native_ios_build_speed_self_heal.dart';

void main() {
  test('detects stale per-run DerivedData script', () {
    const String stale = '''
▌ DerivedData run : /proj/build/DeleteFixNativeDerivedData/run_20260529_112330_18992
xcodebuild -configuration Release
''';
    expect(
      NativeIosBuildSpeedSelfHeal.cachedTerminalScriptBodyLooksStale(stale),
      isTrue,
    );

    const String fresh = '''
▌ DerivedData active: /proj/build/DeleteFixNativeDerivedData/active
_df_native_promote_legacy_run_to_active
''';
    expect(
      NativeIosBuildSpeedSelfHeal.cachedTerminalScriptBodyLooksStale(fresh),
      isFalse,
    );
  });

  test('status lines mention active reuse when cache exists', () {
    const NativeIosBuildSpeedPreflight p = NativeIosBuildSpeedPreflight(
      nativeOnly: true,
      cachedScriptStale: false,
      hasActiveDerivedData: true,
      legacyRunDerivedDataCount: 2,
      pathNeedsMirror: true,
      preferFastDebug: true,
      derivedDataRoot: '/tmp/dd',
    );
    final List<String> lines =
        NativeIosBuildSpeedSelfHeal.statusLinesKo(p);
    expect(lines.any((String l) => l.contains('증분')), isTrue);
    expect(lines.any((String l) => l.contains('Debug')), isTrue);
    expect(lines.any((String l) => l.contains('미러')), isTrue);
  });
}
