import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/mac_disk_space_recovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
