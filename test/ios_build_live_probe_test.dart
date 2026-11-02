import 'package:app_delete_assistant/desktop/ios_build_live_probe.dart';
import 'package:app_delete_assistant/desktop/jobs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('phaseLabelForLogLine', () {
    test('detects quiet iOS device release lines', () {
      expect(
        Job.phaseLabelForLogLine(
          'Building com.example.zerg333.dfbeta232221 for device (ios-release)...',
        ),
        'iOS 기기 릴리스 빌드 중 (로그가 잠잠할 수 있음)',
      );
      expect(
        Job.phaseLabelForLogLine(
          'Automatically signing iOS for device deployment using specified development team in Xcode project: A1B2C3D4E5',
        ),
        '코드 서명·프로비저닝 준비 중',
      );
    });
  });

  group('formatIosBuildLiveSnapshot', () {
    test('summarizes alive build', () {
      final String s = formatIosBuildLiveSnapshot(
        const IosBuildLiveSnapshot(
          rootProcessAlive: true,
          xcodebuildCount: 1,
          compileWorkerCount: 4,
          totalCpuPercent: 120,
          buildIosBytes: 900 * 1024 * 1024,
          buildIosGrowthBytesPerMinute: 24 * 1024 * 1024,
        ),
      );
      expect(s, contains('flutter 실행 중'));
      expect(s, contains('xcodebuild×1'));
      expect(s, contains('CPU 120%'));
    });

    test('empty snapshot', () {
      expect(
        formatIosBuildLiveSnapshot(
          const IosBuildLiveSnapshot(
            rootProcessAlive: false,
            xcodebuildCount: 0,
            compileWorkerCount: 0,
            totalCpuPercent: 0,
          ),
        ),
        '프로세스·산출물 변화 없음',
      );
    });
  });

  group('IosBuildLiveSnapshot.looksAlive', () {
    test('true when build/ios grows quickly', () {
      expect(
        const IosBuildLiveSnapshot(
          rootProcessAlive: false,
          xcodebuildCount: 0,
          compileWorkerCount: 0,
          totalCpuPercent: 0,
          buildIosGrowthBytesPerMinute: 2 * 1024 * 1024,
        ).looksAlive,
        isTrue,
      );
    });
  });
}
