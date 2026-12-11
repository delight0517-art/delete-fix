import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/dart_missing_file_autofix.dart';
import 'package:app_delete_assistant/desktop/failure_patterns.dart';

void main() {
  test('failureLogLooksLikeDartMissingImportFile', () {
    const String log = r'''
Error when reading 'lib/core/block_schedule/url_rules/schedule_block_user_message.dart': No such file or directory
''';
    expect(failureLogLooksLikeDartMissingImportFile(log), isTrue);
  });

  test('parseMissingRelativePath', () {
    const String log = r'''
lib/foo/guard.dart:1:8: Error: Error when reading 'lib/foo/missing.dart': No such file or directory
''';
    expect(
      DartMissingFileAutofix.parseMissingRelativePath(log),
      'lib/foo/missing.dart',
    );
  });

  test('parseAllMissingRelativePaths dedupes', () {
    const String log = r'''
lib/a.dart:1:8: Error: Error when reading 'lib/foo/missing.dart': No such file or directory
lib/b.dart:2:8: Error: Error when reading 'lib/foo/missing.dart': No such file or directory
lib/c.dart:1:8: Error: Error when reading 'lib/bar/other.dart': No such file or directory
''';
    expect(
      DartMissingFileAutofix.parseAllMissingRelativePaths(log),
      <String>['lib/foo/missing.dart', 'lib/bar/other.dart'],
    );
  });

  test('failureLogLooksLikeStaleSpaceSafeMirrorDart', () {
    const String log = r'''
▌ 빌드 루트(미러): /Users/x/Library/Caches/DeleteFix/flutter_space_safe_paths/abc/mirror
lib/services/super/super_mode_service.dart:1:8: Error: Error when reading 'lib/services/config/api_config.dart': No such file or directory
''';
    expect(
      failureLogLooksLikeStaleSpaceSafeMirrorDart(
        log,
        canonicalRoot: '/Users/x/My Project,app',
        buildRoot: '/Users/x/Library/Caches/DeleteFix/flutter_space_safe_paths/abc/mirror',
      ),
      isTrue,
    );
  });

  test('inferMirrorBuildRootFromJobLogLines', () {
    final List<String> log = <String>[
      '▌ 빌드 루트(미러): `/Users/test-user/Library/Caches/DeleteFix/flutter_space_safe_paths/2b3145b9/mirror`',
    ];
    expect(
      inferMirrorBuildRootFromJobLogLines(log),
      '/Users/test-user/Library/Caches/DeleteFix/flutter_space_safe_paths/2b3145b9/mirror',
    );
  });
}
