import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/mac_disk_space_recovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MacDiskSpaceRecovery.canRemoveProjectBuildOutput', () {
    test('allows only an unreferenced, closed build output', () {
      expect(
        MacDiskSpaceRecovery.canRemoveProjectBuildOutput(
          hasOpenFiles: false,
          queuedForInstall: false,
        ),
        isTrue,
      );
      expect(
        MacDiskSpaceRecovery.canRemoveProjectBuildOutput(
          hasOpenFiles: true,
          queuedForInstall: false,
        ),
        isFalse,
      );
      expect(
        MacDiskSpaceRecovery.canRemoveProjectBuildOutput(
          hasOpenFiles: false,
          queuedForInstall: true,
        ),
        isFalse,
      );
    });
  });

  group('MacDiskSpaceRecovery.formatBytesKo', () {
    test('formats gigabytes', () {
      expect(
        MacDiskSpaceRecovery.formatBytesKo(8 * 1024 * 1024 * 1024),
        '8.0 GB',
      );
    });
  });

  group('failureLogLooksLikeDiskFull', () {
    test('matches ENOSPC in user log excerpt', () {
      const String log = '''
Error Domain=NSPOSIXErrorDomain Code=28 "No space left on device"
error: Mkdtemp(...): No space left on device (28)
''';
      expect(failureLogLooksLikeDiskFull(log), isTrue);
    });
  });
}
