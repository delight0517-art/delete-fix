import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';

import '../desktop/launcher_ipc.dart';

/// Payload written to a temp JSON file and read by the secondary macOS engine.
class AiChatWindowSpec {
  AiChatWindowSpec({
    this.seedPrompt,
    this.seedTitle,
    this.projectRoot,
    this.autoSendSeed = false,
  });

  final String? seedPrompt;
  final String? seedTitle;
  final String? projectRoot;
  final bool autoSendSeed;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'seedPrompt': seedPrompt,
        'seedTitle': seedTitle,
        'projectRoot': projectRoot,
        'autoSendSeed': autoSendSeed,
      };

  static AiChatWindowSpec fromJson(Map<String, dynamic> j) {
    return AiChatWindowSpec(
      seedPrompt: j['seedPrompt'] as String?,
      seedTitle: j['seedTitle'] as String?,
      projectRoot: j['projectRoot'] as String?,
      autoSendSeed: (j['autoSendSeed'] as bool?) ?? false,
    );
  }
}

/// Opens [AiChatScreen] in a **native secondary window** (macOS) so the main
/// Delete Fix UI stays usable.
class AiChatWindowLauncher {
  AiChatWindowLauncher._();

  static String _argumentsForPayloadFile(String absolutePath) =>
      '${LauncherIpc.windowArgPrefix}ai_chat|$absolutePath';

  /// `arguments` string for the current engine (used to detect AI child).
  static bool isAiChatWindowArgs(String? args) {
    if (args == null || args.isEmpty) return false;
    return args.startsWith('${LauncherIpc.windowArgPrefix}ai_chat|');
  }

  static Future<void> openSpec(AiChatWindowSpec spec) async {
    if (!Platform.isMacOS) {
      throw StateError('AiChatWindowLauncher.openSpec is macOS-only');
    }
    final String name =
        'delete_fix_ai_chat_${DateTime.now().millisecondsSinceEpoch}.json';
    final File f = File('${Directory.systemTemp.path}/$name');
    await f.writeAsString(jsonEncode(spec.toJson()), flush: true);
    final WindowController ctrl = await WindowController.create(
      WindowConfiguration(
        arguments: _argumentsForPayloadFile(f.path),
        hiddenAtLaunch: false,
      ),
    );
    await ctrl.show();
  }
}

extension DeleteFixWindowControllerClose on WindowController {
  /// Closes this Flutter desktop window (secondary engine).
  Future<void> closeDeleteFixWindow() async {
    try {
      await invokeMethod<void>('window_close');
    } catch (_) {
      // Older engines / headless tests — ignore.
    }
  }
}
