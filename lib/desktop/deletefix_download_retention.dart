import 'dart:io';

/// Retains Delete Fix's own downloaded device files and IPA extraction data
/// for at most 14 days. User-selected files and project/build outputs are outside
/// these roots and are never scanned.
class DeleteFixDownloadRetention {
  static const Duration maxAge = Duration(days: 14);

  static Future<int> prune({
    required String home,
    required String tempDirectory,
    DateTime? now,
  }) async {
    final DateTime cutoff = (now ?? DateTime.now()).subtract(maxAge);
    int deleted = 0;
    if (home.isNotEmpty) {
      for (final String path in <String>[
        '$home/Library/Caches/dev.rogan.deletefix/containers',
        '$home/Library/Caches/dev.rogan.deletefix/crashes',
      ]) {
        deleted += await _pruneTree(Directory(path), cutoff);
      }
    }

    final Directory tempRoot = Directory(tempDirectory);
    if (await tempRoot.exists()) {
      try {
        await for (final FileSystemEntity entry in tempRoot.list(
          followLinks: false,
        )) {
          final String name = entry.path
              .split(Platform.pathSeparator)
              .where((String part) => part.isNotEmpty)
              .last;
          if (!name.startsWith('deletefix_ipa_')) {
            continue;
          }
          if (await FileSystemEntity.type(entry.path, followLinks: false) !=
              FileSystemEntityType.directory) {
            continue;
          }
          deleted += await _pruneTree(Directory(entry.path), cutoff);
          await _removeIfEmpty(Directory(entry.path));
        }
      } on FileSystemException {
        // Cleanup is best-effort and must not prevent Delete Fix from starting.
      }
    }
    return deleted;
  }

  static Future<int> _pruneTree(Directory root, DateTime cutoff) async {
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return 0;
    }
    int deleted = 0;
    try {
      await for (final FileSystemEntity entry in root.list(
        followLinks: false,
      )) {
        final FileSystemEntityType type = await FileSystemEntity.type(
          entry.path,
          followLinks: false,
        );
        if (type == FileSystemEntityType.directory) {
          deleted += await _pruneTree(Directory(entry.path), cutoff);
          await _removeIfEmpty(Directory(entry.path));
        } else if (type == FileSystemEntityType.file) {
          try {
            if ((await File(entry.path).lastModified()).isBefore(cutoff)) {
              await File(entry.path).delete();
              deleted++;
            }
          } on FileSystemException {
            // Preserve unreadable or busy files for a later startup pass.
          }
        }
      }
    } on FileSystemException {
      // Preserve inaccessible entries and continue startup.
    }
    return deleted;
  }

  static Future<void> _removeIfEmpty(Directory directory) async {
    try {
      if (await directory.exists() && await directory.list().isEmpty) {
        await directory.delete();
      }
    } on FileSystemException {
      // A concurrently written directory is retained.
    }
  }
}
