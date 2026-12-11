import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:app_delete_assistant/desktop/deletefix_download_retention.dart';

void main() {
  test(
    'removes only expired Delete Fix downloads and IPA extraction files',
    () async {
      final Directory sandbox = await Directory.systemTemp.createTemp(
        'deletefix-retention-test-',
      );
      try {
        final DateTime now = DateTime(2026, 10, 23, 12);
        final Directory cache = Directory(
          '${sandbox.path}/home/Library/Caches/dev.rogan.deletefix',
        );
        final File expiredContainer = File('${cache.path}/containers/app/a.db');
        final File freshContainer = File('${cache.path}/containers/app/b.db');
        final File boundaryContainer = File(
          '${cache.path}/containers/app/c.db',
        );
        final File expiredCrash = File('${cache.path}/crashes/crash.ips');
        final Directory temp = Directory('${sandbox.path}/tmp');
        final File expiredIpa = File(
          '${temp.path}/deletefix_ipa_old/Payload/Old.app/old',
        );
        final File freshIpa = File(
          '${temp.path}/deletefix_ipa_new/Payload/New.app/new',
        );
        final File unrelated = File('${temp.path}/other-downloads/user.ipa');
        final Directory outside = Directory('${sandbox.path}/outside');
        final File outsideFile = File('${outside.path}/keep.db');

        for (final File file in <File>[
          expiredContainer,
          freshContainer,
          boundaryContainer,
          expiredCrash,
          expiredIpa,
          freshIpa,
          unrelated,
          outsideFile,
        ]) {
          await file.parent.create(recursive: true);
          await file.writeAsString('fixture');
        }
        await expiredContainer.setLastModified(
          now.subtract(const Duration(days: 15)),
        );
        await expiredCrash.setLastModified(
          now.subtract(const Duration(days: 15)),
        );
        await expiredIpa.setLastModified(
          now.subtract(const Duration(days: 15)),
        );
        await freshContainer.setLastModified(
          now.subtract(const Duration(days: 2)),
        );
        await freshIpa.setLastModified(now.subtract(const Duration(days: 2)));
        await boundaryContainer.setLastModified(
          now.subtract(const Duration(days: 14)),
        );
        await outsideFile.setLastModified(
          now.subtract(const Duration(days: 30)),
        );
        await Link(
          '${cache.path}/containers/app/outside-link',
        ).create(outside.path);

        final int deleted = await DeleteFixDownloadRetention.prune(
          home: '${sandbox.path}/home',
          tempDirectory: temp.path,
          now: now,
        );

        expect(deleted, 3);
        expect(await expiredContainer.exists(), isFalse);
        expect(await expiredCrash.exists(), isFalse);
        expect(await expiredIpa.exists(), isFalse);
        expect(await freshContainer.exists(), isTrue);
        expect(await freshIpa.exists(), isTrue);
        expect(await boundaryContainer.exists(), isTrue);
        expect(await unrelated.exists(), isTrue);
        expect(await outsideFile.exists(), isTrue);
      } finally {
        await sandbox.delete(recursive: true);
      }
    },
  );

  test('does not follow a symlink used as an app cache root', () async {
    final Directory sandbox = await Directory.systemTemp.createTemp(
      'deletefix-retention-link-test-',
    );
    try {
      final Directory outside = Directory('${sandbox.path}/outside');
      final File userFile = File('${outside.path}/keep.db');
      await userFile.parent.create(recursive: true);
      await userFile.writeAsString('user data');
      await userFile.setLastModified(DateTime(2026, 9, 1));

      final String cacheRoot =
          '${sandbox.path}/home/Library/Caches/dev.rogan.deletefix/containers';
      await Directory(cacheRoot).parent.create(recursive: true);
      await Link(cacheRoot).create(outside.path);

      final int deleted = await DeleteFixDownloadRetention.prune(
        home: '${sandbox.path}/home',
        tempDirectory: '${sandbox.path}/tmp',
        now: DateTime(2026, 10, 23),
      );

      expect(deleted, 0);
      expect(await userFile.exists(), isTrue);
    } finally {
      await sandbox.delete(recursive: true);
    }
  });
}
