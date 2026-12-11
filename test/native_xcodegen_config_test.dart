import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:app_delete_assistant/desktop/native_ios_device_blueprint.dart';

void main() {
  test(
    'linked worktree reuses ignored config and preserves local override',
    () async {
      final temp = await Directory.systemTemp.createTemp('deletefix-config-');
      try {
        final repo = await Directory('${temp.path}/repo').create();
        Future<void> git(List<String> args) async {
          final r = await Process.run('git', args, workingDirectory: repo.path);
          expect(r.exitCode, 0, reason: '${r.stderr}');
        }

        await git(['init']);
        await File(
          '${repo.path}/.gitignore',
        ).writeAsString('Config/*.xcconfig\n');
      await File('${repo.path}/project.yml').writeAsString(
        'name: Test\nconfigFiles:\n  Debug: Config/Local.xcconfig\n',
      );
        await git(['add', '.']);
        await git([
          '-c',
          'user.name=Test',
          '-c',
          'user.email=test@example.invalid',
          '-c',
          'commit.gpgsign=false',
          'commit',
          '-m',
          'fixture',
        ]);
        final worktree = '${temp.path}/worktree';
        await git(['worktree', 'add', '--detach', worktree]);
        await Directory('${repo.path}/Config').create();
        await File(
          '${repo.path}/Config/Local.xcconfig',
        ).writeAsString('TEST=original\n');
        final script =
            '${NativeIosDeviceBlueprint.bashBlocks()}\n'
            '_df_fp_log_skip() { :; }\n'
            'DF_FP_SKIP_XCODEGEN=1\n_df_native_run_xcodegen_if_needed\n';
        Future<void> run() async {
          final r = await Process.run('/bin/bash', [
            '-c',
            script,
          ], workingDirectory: worktree);
          expect(r.exitCode, 0, reason: '${r.stderr}');
        }

        await run();
        final config = File('$worktree/Config/Local.xcconfig');
        expect(await config.readAsString(), 'TEST=original\n');
        expect(await FileSystemEntity.isLink(config.path), isTrue);
        await Link(config.path).delete();
        await config.writeAsString('TEST=override\n');
        await run();
        expect(await config.readAsString(), 'TEST=override\n');
        expect(
          await File('${repo.path}/Config/Local.xcconfig').readAsString(),
          'TEST=original\n',
        );
      } finally {
        await temp.delete(recursive: true);
      }
    },
  );
}
