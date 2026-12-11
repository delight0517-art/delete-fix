import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'silent_log.dart';

/// A click-to-fix shortcut shown next to an error / empty-state message.
///
/// All actions are wrapped in [SilentLog.run] so a failure never bubbles up
/// as a visible crash dialog. If the action quietly fails, the row briefly
/// flashes red and the failure is appended to `~/Library/Logs/Delete Fix/`.
class ErrorAction {
  ErrorAction({
    required this.label,
    required this.icon,
    required this.run,
    this.tag = 'action',
    this.primary = false,
    this.hint,
  });

  final String label;
  final IconData icon;
  final FutureOr<void> Function() run;
  final String tag;
  final bool primary;
  final String? hint;
}

/// Renders a row of [ErrorAction] buttons. Wrap with [Wrap] for natural
/// line-breaking on narrow widths.
class ErrorActionRow extends StatefulWidget {
  const ErrorActionRow({super.key, required this.actions});
  final List<ErrorAction> actions;

  @override
  State<ErrorActionRow> createState() => _ErrorActionRowState();
}

class _ErrorActionRowState extends State<ErrorActionRow> {
  final Map<int, _ActionState> _state = <int, _ActionState>{};

  Future<void> _trigger(int i, ErrorAction a) async {
    setState(() => _state[i] = _ActionState.busy);
    final ok = await SilentLog.run(a.tag, a.run);
    if (!mounted) return;
    setState(() =>
        _state[i] = ok ? _ActionState.idle : _ActionState.failedSilently);
    if (!ok) {
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (mounted) setState(() => _state[i] = _ActionState.idle);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: List<Widget>.generate(widget.actions.length, (int i) {
        final a = widget.actions[i];
        final s = _state[i] ?? _ActionState.idle;
        final btn = a.primary
            ? FilledButton.icon(
                onPressed: s == _ActionState.busy ? null : () => _trigger(i, a),
                icon: _leadingIcon(a, s),
                label: Text(a.label),
                style: FilledButton.styleFrom(
                  backgroundColor: s == _ActionState.failedSilently
                      ? Colors.red.shade300
                      : Colors.lightBlue.shade600,
                  foregroundColor: Colors.white,
                ),
              )
            : OutlinedButton.icon(
                onPressed: s == _ActionState.busy ? null : () => _trigger(i, a),
                icon: _leadingIcon(a, s),
                label: Text(a.label),
                style: OutlinedButton.styleFrom(
                  foregroundColor: s == _ActionState.failedSilently
                      ? Colors.red.shade700
                      : null,
                ),
              );
        if (a.hint != null) {
          return Tooltip(message: a.hint!, child: btn);
        }
        return btn;
      }),
    );
  }

  Widget _leadingIcon(ErrorAction a, _ActionState s) {
    switch (s) {
      case _ActionState.busy:
        return const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
      case _ActionState.failedSilently:
        return const Icon(Icons.refresh_rounded, size: 18);
      case _ActionState.idle:
        return Icon(a.icon, size: 18);
    }
  }
}

enum _ActionState { idle, busy, failedSilently }

// ---------------------------------------------------------------------------
// Common shortcut helpers — every error message in the app reuses these.
// ---------------------------------------------------------------------------

class FixShortcuts {
  FixShortcuts._();

  /// Open Apple's Devices and Simulators window inside Xcode (or Xcode itself
  /// if the menu can't be triggered programmatically).
  static Future<void> openXcodeDevices() async {
    await Process.run('open', <String>['-a', 'Xcode']);
    // No public deep-link to the Devices window exists. Use AppleScript to
    // bring Xcode forward, then attempt to invoke the menu via key event.
    final script = '''
tell application "Xcode" to activate
tell application "System Events"
  tell process "Xcode"
    try
      click menu item "Devices and Simulators" of menu "Window" of menu bar 1
    end try
  end tell
end tell
''';
    await Process.run('osascript', <String>['-e', script]);
  }

  /// Trigger Apple's Command Line Tools installer prompt.
  static Future<void> installXcodeCommandLineTools() async {
    await Process.run('xcode-select', <String>['--install']);
  }

  /// Open the App Store page for Xcode.
  static Future<void> openAppStoreXcode() async {
    await Process.run('open', <String>[
      'macappstores://itunes.apple.com/app/xcode/id497799835',
    ]);
  }

  /// Brings Xcode forward and sends **⌘,** to open Xcode Settings (Platforms,
  /// Accounts, etc.). Works across English / Korean menu labels.
  ///
  /// May require **Accessibility** for this app: System Settings → Privacy &
  /// Security → **Accessibility** → enable **Delete Fix**.
  static Future<void> openXcodeSettingsViaKeyboardShortcut() async {
    await Process.run('open', <String>['-a', 'Xcode']);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    final ProcessResult r = await Process.run('osascript', <String>[
      '-e',
      r'''tell application "Xcode" to activate
delay 0.25
tell application "System Events" to keystroke "," using command down''',
    ]);
    if (r.exitCode != 0) {
      await SilentLog.error(
        'xcode_settings_shortcut',
        'osascript exit ${r.exitCode}: ${r.stderr}',
      );
    }
  }

  /// Opens the main **System Settings** app (user picks a pane).
  static Future<void> openSystemSettingsApp() async {
    await Process.run(
      'open',
      <String>['/System/Applications/System Settings.app'],
    );
  }

  /// Open **System Settings → General → Storage** (free disk space).
  static Future<void> openStorageSettings() async {
    const String url =
        'x-apple.systempreferences:com.apple.settings.Storage';
    final ProcessResult r = await Process.run('open', <String>[url]);
    if (r.exitCode != 0) {
      await openSystemSettingsApp();
    }
  }

  /// Open **System Settings → Privacy & Security** and the legacy **Full Disk
  /// Access** list (best-effort across macOS versions).
  static Future<void> openFullDiskAccessSettings() async {
    await Process.run('open', <String>[
      'x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles',
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await openPrivacySettings();
  }

  /// Open System Settings → Privacy & Security (where Developer Mode toggles
  /// for paired phones live in newer macOS).
  static Future<void> openPrivacySettings() async {
    await Process.run('open', <String>[
      'x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension',
    ]);
  }

  /// Generic open URL.
  static Future<void> openUrl(String url) =>
      Process.run('open', <String>[url]).then((_) {});

  /// Reveal a path in Finder.
  static Future<void> revealInFinder(String path) =>
      Process.run('open', <String>['-R', path]).then((_) {});

  /// Open a folder/file in Cursor → VS Code → Xcode → Finder (first that
  /// works wins).
  static Future<void> openInPreferredEditor(String path) async {
    const candidates = <String>['Cursor', 'Visual Studio Code', 'Xcode'];
    for (final app in candidates) {
      final result = await Process.run('open', <String>['-a', app, path]);
      if (result.exitCode == 0) return;
    }
    await Process.run('open', <String>[path]);
  }

  /// Open the iOS Runner project's Xcode workspace (where Signing &
  /// Capabilities lives).
  static Future<void> openRunnerInXcode(String projectRoot) async {
    final ws = '$projectRoot/ios/Runner.xcworkspace';
    if (await Directory(ws).exists()) {
      await Process.run('open', <String>['-a', 'Xcode', ws]);
      return;
    }
    final proj = '$projectRoot/ios/Runner.xcodeproj';
    if (await Directory(proj).exists()) {
      await Process.run('open', <String>['-a', 'Xcode', proj]);
      return;
    }
    // Fallback: just open the project root.
    await Process.run('open', <String>[projectRoot]);
  }

  /// Show a "choose folder" dialog (macOS native via AppleScript) and return
  /// the selected POSIX path, or null if cancelled.
  static Future<String?> pickFolder({String prompt = 'Select a folder'}) async {
    final result = await Process.run('osascript', <String>[
      '-e',
      'POSIX path of (choose folder with prompt "$prompt")',
    ]);
    if (result.exitCode != 0) return null;
    final path = result.stdout.toString().trim();
    return path.isEmpty ? null : path;
  }

  /// Show Apple's native file picker and return one selected POSIX path.
  static Future<String?> pickFile({String prompt = 'Select a file'}) async {
    final result = await Process.run('osascript', <String>[
      '-e',
      'POSIX path of (choose file with prompt "$prompt")',
    ]);
    if (result.exitCode != 0) return null;
    final path = result.stdout.toString().trim();
    return path.isEmpty ? null : path;
  }
}
