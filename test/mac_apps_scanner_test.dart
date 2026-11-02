import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:app_delete_assistant/desktop/mac_apps.dart';

void main() {
  test(
    'cancels queued Mac app inspection without replacing the scan result',
    () async {
      final Directory root = await Directory.systemTemp.createTemp(
        'deletefix-mac-scan-cancel-',
      );
      try {
        await Directory('${root.path}/Example.app').create();
        bool cancelled = false;
        final MacAppsScanner scanner = MacAppsScanner(
          scanRoots: <String>[root.path],
          includeUserDirectories: false,
        );

        final List<MacApp> result = await scanner.scan(
          shouldCancel: () => cancelled,
          onProgress: (int done, int total) {
            if (done == 0 && total > 0) cancelled = true;
          },
        );

        expect(result, isEmpty);
      } finally {
        await root.delete(recursive: true);
      }
    },
  );

  test(
    'stops collecting app paths when cancellation arrives mid-directory',
    () async {
      final Directory root = await Directory.systemTemp.createTemp(
        'deletefix-mac-scan-walk-cancel-',
      );
      try {
        await Directory('${root.path}/First.app').create();
        await Directory('${root.path}/Second.app').create();
        int cancellationChecks = 0;
        final MacAppsScanner scanner = MacAppsScanner(
          scanRoots: <String>[root.path],
          includeUserDirectories: false,
        );

        final List<MacApp> result = await scanner.scan(
          shouldCancel: () => ++cancellationChecks >= 3,
        );

        expect(cancellationChecks, greaterThanOrEqualTo(3));
        expect(result, isEmpty);
      } finally {
        await root.delete(recursive: true);
      }
    },
  );

  test(
    'still inspects and returns apps when the scan is not cancelled',
    () async {
      final Directory root = await Directory.systemTemp.createTemp(
        'deletefix-mac-scan-complete-',
      );
      try {
        final Directory app = Directory('${root.path}/Example.app');
        await Directory('${app.path}/Contents/MacOS').create(recursive: true);
        await File('${app.path}/Contents/Info.plist').writeAsString('''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDisplayName</key><string>Example App</string>
  <key>CFBundleIdentifier</key><string>test.example.app</string>
  <key>CFBundleVersion</key><string>7</string>
</dict></plist>
''');

        final List<MacApp> result = await MacAppsScanner(
          scanRoots: <String>[root.path],
          includeUserDirectories: false,
        ).scan();

        expect(result, hasLength(1));
        expect(result.single.name, 'Example App');
        expect(result.single.bundleId, 'test.example.app');
        expect(result.single.version, '7');
      } finally {
        await root.delete(recursive: true);
      }
    },
  );
}
