import 'package:app_delete_assistant/desktop/mac_storage_hogs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('StorageHogItem.isStale', () {
    test('true when idle days meet threshold', () {
      final StorageHogItem item = StorageHogItem(
        kind: StorageHogKind.xcodeDerivedData,
        label: 'test',
        path: '/tmp/foo',
        bytes: 50 * 1024 * 1024,
        lastTouched: DateTime.now().subtract(const Duration(days: 12)),
        canAutoDelete: true,
      );
      expect(item.isStale(10), isTrue);
      expect(item.isStale(14), isFalse);
    });

    test('false when lastTouched is null', () {
      const StorageHogItem item = StorageHogItem(
        kind: StorageHogKind.flutterTemp,
        label: 'temp',
        path: '/tmp/flutter_tools.abc',
        bytes: 10 * 1024 * 1024,
        lastTouched: null,
        canAutoDelete: true,
      );
      expect(item.isStale(10), isFalse);
    });
  });

  group('StorageHogKind', () {
    test('idle Mac apps are not auto-deletable', () {
      expect(StorageHogKind.idleMacApp.label, isNotEmpty);
      const StorageHogItem app = StorageHogItem(
        kind: StorageHogKind.idleMacApp,
        label: 'Big App',
        path: '/Applications/Big.app',
        bytes: 200 * 1024 * 1024,
        lastTouched: null,
        canAutoDelete: false,
      );
      expect(app.canAutoDelete, isFalse);
    });
  });
}
