import 'dart:io';

import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/swift_compiler_ai_fix.dart';
import 'package:app_delete_assistant/desktop/swift_ios_sdk_api_patches.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('failureLogLooksLikeFamilyControlsPasscodeRequiredRemoved', () {
    test('matches the exact xcodebuild log from the user report', () {
      const String log = '''
Failed to build iOS app
Swift Compiler Error (Xcode): Type 'FamilyControlsError' has no member
'passcodeRequired'
/Users/test-user/Desktop/appDev/library-content-sns/11-1Isle/isle/ios/Runner/ScreenTimeBridge.swift:195:12

Encountered error while building for device.
''';
      expect(
        failureLogLooksLikeFamilyControlsPasscodeRequiredRemoved(log),
        isTrue,
      );
      // Should also be picked up by the umbrella SDK-mismatch detector so it
      // benefits from existing classification UI.
      expect(failureLogLooksLikeIosSwiftSdkApiMismatch(log), isTrue);
    });

    test('ignores logs that mention passcodeRequired without the error text', () {
      const String log = 'some unrelated build output mentioning passcodeRequired';
      expect(
        failureLogLooksLikeFamilyControlsPasscodeRequiredRemoved(log),
        isFalse,
      );
    });
  });

  group('failureLogLooksLikeMacOsOnlySecTaskOnIos', () {
    test('matches SecTaskCreateFromSelf in an iOS Runner path', () {
      const String log = '''
Swift Compiler Error (Xcode): Cannot find 'SecTaskCreateFromSelf' in scope
/Users/test-user/Desktop/appDev/library-content-sns/11-1Isle/isle/ios/Runner/ScreenTimeBridge.swift:128:21

Swift Compiler Error (Xcode): Cannot find 'SecTaskCopyValueForEntitlement' in scope
/Users/test-user/Desktop/appDev/library-content-sns/11-1Isle/isle/ios/Runner/ScreenTimeBridge.swift:129:16
''';
      expect(failureLogLooksLikeMacOsOnlySecTaskOnIos(log), isTrue);
    });

    test('does NOT match when the same error is in macOS sources', () {
      const String log = '''
Cannot find 'SecTaskCreateFromSelf' in scope
/Users/x/some/macos/Foo.swift:10:5
''';
      expect(failureLogLooksLikeMacOsOnlySecTaskOnIos(log), isFalse);
    });
  });

  group('SwiftIosSdkApiPatches.removeFamilyControlsPasscodeRequiredCase', () {
    test('removes the orphan case + return line and leaves siblings intact',
        () async {
      final Directory tmp = await _makeIosProjectWithFile(
        'Runner/Foo.swift',
        '''
import FamilyControls

func describe(_ e: FamilyControlsError) -> (String, String) {
  switch e {
  case .networkError:
    return ("network", "Wi-Fi 확인해 주세요.")
  case .passcodeRequired:
    return ("passcodeRequired", "Screen Time 암호 해제 후 다시 시도해 주세요.")
  case .restricted:
    return ("restricted", "부모 제한이 있어요.")
  @unknown default:
    return ("unknown", e.localizedDescription)
  }
}
''',
      );
      try {
        final int n = await SwiftIosSdkApiPatches
            .removeFamilyControlsPasscodeRequiredCase(
          projectRoot: tmp.path,
        );
        expect(n, 1);

        final String patched =
            await File('${tmp.path}/ios/Runner/Foo.swift')
                .readAsString();
        expect(patched, isNot(contains('.passcodeRequired')));
        expect(patched, contains('case .networkError'));
        expect(patched, contains('case .restricted'));
        expect(patched, contains('@unknown default'));

        // Backup file should exist for safety.
        final List<FileSystemEntity> files =
            Directory('${tmp.path}/ios/Runner').listSync();
        expect(
          files.where((FileSystemEntity f) => f.path.contains('.bak.')).length,
          1,
        );
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('returns 0 when source has no matching pattern', () async {
      final Directory tmp = await _makeIosProjectWithFile(
        'Runner/Bar.swift',
        'import Foundation\n\nlet x = 1\n',
      );
      try {
        final int n = await SwiftIosSdkApiPatches
            .removeFamilyControlsPasscodeRequiredCase(projectRoot: tmp.path);
        expect(n, 0);
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group('SwiftIosSdkApiPatches.stubMacOsOnlySecTaskApisOnIos', () {
    test('stubs the function body but leaves surrounding code alone', () async {
      final Directory tmp = await _makeIosProjectWithFile(
        'Runner/Bridge.swift',
        '''
import Foundation
import Security

final class Bridge {
  func unrelated() -> Int {
    return 42
  }

  func hasFamilyControlsEntitlement() -> Bool {
    let key = "com.apple.developer.family-controls" as CFString
    guard let task = SecTaskCreateFromSelf(nil) else { return false }
    let value = SecTaskCopyValueForEntitlement(task, key, nil)
    if let boolValue = value as? Bool { return boolValue }
    return false
  }

  func alsoUnrelated() -> String {
    return "kept"
  }
}
''',
      );
      try {
        final int n = await SwiftIosSdkApiPatches.stubMacOsOnlySecTaskApisOnIos(
          projectRoot: tmp.path,
        );
        expect(n, 1);

        final String patched =
            await File('${tmp.path}/ios/Runner/Bridge.swift')
                .readAsString();

        // SecTask references are gone.
        expect(patched, isNot(contains('SecTaskCreateFromSelf')));
        expect(patched, isNot(contains('SecTaskCopyValueForEntitlement')));

        // The Bool-returning stub has `return true`.
        expect(patched, contains('return true'));

        // Unrelated functions are preserved.
        expect(patched, contains('return 42'));
        expect(patched, contains('return "kept"'));
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('returns 0 when no Swift file uses SecTask APIs', () async {
      final Directory tmp = await _makeIosProjectWithFile(
        'Runner/Other.swift',
        'import Foundation\nfunc nothing() {}\n',
      );
      try {
        final int n = await SwiftIosSdkApiPatches.stubMacOsOnlySecTaskApisOnIos(
          projectRoot: tmp.path,
        );
        expect(n, 0);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('skips .bak.* backup files', () async {
      final Directory tmp = await _makeIosProjectWithFile(
        'Runner/Real.swift',
        'import Foundation\nfunc nothing() {}\n',
      );
      try {
        // Drop a backup-named file that DOES contain SecTask*. The patcher
        // must NOT recurse into it.
        await File('${tmp.path}/ios/Runner/Real.swift.bak.123')
            .writeAsString(
                'func z() -> Bool { return SecTaskCreateFromSelf(nil) != nil }');
        final int n = await SwiftIosSdkApiPatches.stubMacOsOnlySecTaskApisOnIos(
          projectRoot: tmp.path,
        );
        expect(n, 0);
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group('SwiftIosSdkApiPatches.addMissingAppleFrameworkImports', () {
    test('adds missing DeviceActivity import when DeviceActivityCenter is not in scope', () async {
      final Directory tmp = await _makeIosProjectWithFile(
        'Runner/AppLimitPlugin.swift',
        '''
import Flutter
import UIKit

#if canImport(FamilyControls)
import FamilyControls
#endif

final class AppLimitPlugin {}
''',
      );
      try {
        final String log = '''
Swift Compiler Error (Xcode): Cannot find 'DeviceActivityCenter' in scope
${tmp.path}/ios/Runner/AppLimitPlugin.swift:107:28
''';
        expect(failureLogLooksLikeSwiftMissingAppleFrameworkImport(log), isTrue);
        expect(
          inferProjectRootFromJobLogLines(log.split('\n')),
          tmp.path,
        );
        final int n = await SwiftIosSdkApiPatches.addMissingAppleFrameworkImports(
          projectRoot: tmp.path,
          logText: log,
        );
        expect(n, 1);
        final String patched =
            await File('${tmp.path}/ios/Runner/AppLimitPlugin.swift')
                .readAsString();
        expect(patched, contains('#if canImport(DeviceActivity)'));
        expect(patched, contains('import DeviceActivity'));
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group('parseSwiftCompilerErrors & failureLogLooksLikeSwiftUnknownCompilerError', () {
    test('parses two-line Flutter Swift Compiler Error (Xcode) format', () {
      const String log = '''
Failed to build iOS app
Swift Compiler Error (Xcode): Type 'Foo' has no member 'bar'
/Users/example/app/ios/Runner/Foo.swift:42:17
Encountered error while building for device.
''';
      expect(failureLogLooksLikeSwiftUnknownCompilerError(log), isTrue);
      final List<SwiftCompilerError> parsed = parseSwiftCompilerErrors(log);
      expect(parsed, hasLength(1));
      expect(parsed.first.filePath, '/Users/example/app/ios/Runner/Foo.swift');
      expect(parsed.first.line, 42);
      expect(parsed.first.column, 17);
      expect(parsed.first.message, "Type 'Foo' has no member 'bar'");
    });

    test('does not block AI Swift fallback for non-catalog Cannot find in scope errors', () {
      const String log = '''
Swift Compiler Error (Xcode): Cannot find 'CustomUnknownHelper' in scope
/Users/example/app/ios/Runner/Foo.swift:18:9
''';
      expect(failureLogLooksLikeSwiftMissingAppleFrameworkImport(log), isFalse);
      expect(failureLogLooksLikeSwiftUnknownCompilerError(log), isTrue);
    });
  });
}

/// Creates a temp dir with `ios/<relPath>` containing [contents].
Future<Directory> _makeIosProjectWithFile(
  String relPath,
  String contents,
) async {
  final Directory tmp = await Directory.systemTemp.createTemp('df_swift_test_');
  final String fullPath = '${tmp.path}/ios/$relPath';
  final int lastSlash = fullPath.lastIndexOf('/');
  await Directory(fullPath.substring(0, lastSlash)).create(recursive: true);
  await File(fullPath).writeAsString(contents);
  return tmp;
}
