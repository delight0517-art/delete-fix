import 'package:flutter/services.dart';

/// `Clipboard.setData` occasionally "succeeds" (no exception, awaits fine)
/// while the system pasteboard ends up empty or stale — e.g. a competing
/// writer (another auto-copy in this app, or another app's clipboard
/// manager) clobbers it in the gap between our write and the user's paste.
/// Reading back right after the write and retrying once catches that case
/// instead of showing a false "복사 완료" message for an empty clipboard.
Future<bool> setClipboardTextVerified(String text) async {
  for (int attempt = 0; attempt < 2; attempt++) {
    await Clipboard.setData(ClipboardData(text: text));
    final ClipboardData? readBack =
        await Clipboard.getData(Clipboard.kTextPlain);
    if (readBack?.text == text) return true;
  }
  return false;
}
