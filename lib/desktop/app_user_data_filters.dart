import 'models.dart';

/// Heuristics for files that often hold **user-entered** or **app-level backup**
/// data inside an iOS app sandbox (not a full-device backup).
///
/// Apps like MemoSquare also write plain JSON under Application Support
/// (`memo_data/`) while in-app "backup codes" are often base64-only (clipboard)
/// and may never exist as a device file — paste those in Delete Fix's
/// **백업 코드 붙여넣기** dialog instead.
bool isLikelyUserDataOrBackupFile(String bundleId, DeviceFile f) {
  if (f.isDirectory) return false;
  final String p = f.relativePath.toLowerCase();
  final String name = f.name.toLowerCase();

  if (bundleId == 'com.rogan.memosquare') {
    if (p.contains('memo_data')) return true;
  }

  if (name.endsWith('.sqlite') || name.endsWith('.db')) return true;

  if (p.contains('library/preferences') && name.endsWith('.plist')) {
    return true;
  }

  if (p.contains('application support')) {
    if (name.endsWith('.json') || name.endsWith('.plist')) return true;
  }

  if (p.contains('documents')) {
    if (name.endsWith('.json') || name.endsWith('.txt')) return true;
  }

  if (p.contains('library') &&
      name.endsWith('.json') &&
      !p.contains('webkit') &&
      !p.contains('splash')) {
    if (p.contains('flutter') ||
        p.contains('memo') ||
        p.contains('backup') ||
        p.contains('autosave') ||
        p.contains('snapshot') ||
        p.contains('export')) {
      return true;
    }
  }

  return false;
}
