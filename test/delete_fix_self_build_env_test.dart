import 'package:app_delete_assistant/desktop/delete_fix_self_build_env.dart';
import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('augment prepends standard unix path head', () async {
    final Map<String, String> out = await DeleteFixSelfBuildEnv.augment(
      <String, String>{'PATH': '/custom/bin'},
    );
    expect(out['PATH'], contains('/usr/bin'));
    expect(out['PATH'], contains('/custom/bin'));
    expect(out['LANG'], 'en_US.UTF-8');
  });

  test('detects minimal PATH self-build failures', () {
    expect(
      failureLogLooksLikeSelfBuildMinimalPath(
        'dirname: command not found\n종료 코드 127',
      ),
      isTrue,
    );
    expect(
      failureLogLooksLikeSelfBuildMinimalPath(
        'Unable to locate the executable `git`',
      ),
      isTrue,
    );
  });
}
