import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'ai/ai_chat_screen.dart';
import 'ai/ai_chat_window_launcher.dart';
import 'desktop/delete_fix_ui_theme.dart';
import 'desktop/deletefix_download_retention.dart';
import 'desktop/deploy_backlog_window_launcher.dart';
import 'desktop/deploy_backlog_window_screen.dart';
import 'desktop/app_build_identity.dart';
import 'desktop/app_navigator.dart';
import 'desktop/crash_recovery_sheet.dart';
import 'desktop/crash_session_tracker.dart';
import 'desktop/external_terminal_background_watcher.dart';
import 'desktop/ui_lag_overlay_host.dart';
import 'desktop/runtime_activity_monitor.dart';
import 'desktop/ui_responsiveness_monitor.dart';
import 'desktop/zombie_build_self_check.dart';
import 'desktop/failure_log_store.dart';
import 'desktop/build_solution_memory.dart';
import 'desktop/deploy_track_store.dart';
import 'desktop/failure_pattern_memory.dart';
import 'desktop/ios_app_launcher_screen.dart';
import 'desktop/build_shortcuts_screen.dart';
import 'desktop/launcher_ipc.dart';
import 'desktop/mac_app_launcher_screen.dart';
import 'desktop/jobs.dart';
import 'desktop/only_chat_job_repair_launcher.dart';
import 'desktop/only_chat_job_repair_window.dart';
import 'desktop/memory_safe_mode.dart';
import 'desktop/ui_nag_prefs.dart';
import 'desktop_home.dart';
import 'l10n/locale_controller.dart';

ThemeData _deleteFixTheme() => deleteFixLightTheme();

Future<void> main(List<String> args) async {
  await runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      await _deleteFixMain(args);
    },
    (Object error, StackTrace stack) {
      unawaited(CrashSessionTracker.instance.recordUncaught(error, stack));
    },
  );
}

Future<void> _deleteFixMain(List<String> args) async {
  await LocaleController.instance.load();
  await AppBuildIdentity.instance.ensureLoaded();

  if (Platform.isMacOS) {
    try {
      final WindowController wc = await WindowController.fromCurrentEngine();
      final String sub = wc.arguments;
      if (sub.startsWith(LauncherIpc.windowArgPrefix)) {
        final String rest = sub.substring(LauncherIpc.windowArgPrefix.length);
        if (rest == 'iphone') {
          runApp(
            _localizedMaterialApp(
              title: 'Delete Fix — 앱 런처',
              enableCrashRecoveryHost: false,
              home: const IosAppLauncherScreen.ipcChild(),
            ),
          );
          return;
        }
        if (rest == 'build_shortcuts') {
          runApp(
            _localizedMaterialApp(
              title: 'Delete Fix — 빌드 바로가기',
              enableCrashRecoveryHost: false,
              home: const BuildShortcutsScreen.ipcChild(),
            ),
          );
          return;
        }
        if (rest == 'mac') {
          runApp(
            _localizedMaterialApp(
              title: 'Delete Fix — Mac 런처',
              enableCrashRecoveryHost: false,
              home: const MacAppLauncherScreen.ipcChild(),
            ),
          );
          return;
        }
        if (rest.startsWith('deploy_backlog|')) {
          final String path = rest.substring('deploy_backlog|'.length);
          DeployBacklogWindowSpec spec = DeployBacklogWindowSpec();
          try {
            final File f = File(path);
            if (await f.exists()) {
              final Object? decoded = jsonDecode(await f.readAsString());
              if (decoded is Map<String, dynamic>) {
                spec = DeployBacklogWindowSpec.fromJson(decoded);
              }
            }
          } catch (_) {
            // Fall through with empty spec.
          }
          try {
            await File(path).delete();
          } catch (_) {}
          runApp(
            _localizedMaterialApp(
              title: 'Delete Fix — 앱 일괄 업데이트',
              enableCrashRecoveryHost: false,
              home: DeployBacklogWindowScreen(
                standaloneWindow: true,
                spec: spec,
              ),
            ),
          );
          return;
        }
        if (rest.startsWith('only_chat_repair|')) {
          final String path = rest.substring('only_chat_repair|'.length);
          OnlyChatJobRepairWindowSpec? spec;
          try {
            final File file = File(path);
            if (await file.exists()) {
              final Object? decoded = jsonDecode(await file.readAsString());
              if (decoded is Map<String, dynamic>) {
                spec = OnlyChatJobRepairWindowSpec.fromJson(decoded);
              }
            }
          } catch (_) {
            // Show an explicit error window instead of silently using bad data.
          }
          try {
            await File(path).delete();
          } catch (_) {}
          runApp(
            _localizedMaterialApp(
              title: 'Only Chat · Delete Fix 복구',
              showBuildCornerBadge: false,
              enableCrashRecoveryHost: false,
              home: spec == null
                  ? const Scaffold(
                      body: Center(child: Text('실패 작업 정보를 읽지 못했습니다.')),
                    )
                  : OnlyChatJobRepairWindow(spec: spec),
            ),
          );
          return;
        }
        if (rest.startsWith('ai_chat|')) {
          final String path = rest.substring('ai_chat|'.length);
          AiChatWindowSpec spec = AiChatWindowSpec();
          try {
            final File f = File(path);
            if (await f.exists()) {
              final Object? decoded = jsonDecode(await f.readAsString());
              if (decoded is Map<String, dynamic>) {
                spec = AiChatWindowSpec.fromJson(decoded);
              }
            }
          } catch (_) {
            // Fall through with empty spec.
          }
          try {
            await File(path).delete();
          } catch (_) {}
          runApp(
            _localizedMaterialApp(
              title: 'Delete Fix AI',
              showBuildCornerBadge: false,
              enableCrashRecoveryHost: false,
              home: AiChatScreen(
                standaloneWindow: true,
                seedPrompt: spec.seedPrompt,
                seedTitle: spec.seedTitle,
                projectRoot: spec.projectRoot,
                autoSendSeed: spec.autoSendSeed,
              ),
            ),
          );
          return;
        }
      }
    } catch (_) {
      // Plugin/window definition unavailable — normal single-window run.
    }
  }

  // Primary main window only: initialize global daemons, crash tracking & job restore.
  unawaited(
    DeleteFixDownloadRetention.prune(
      home: Platform.environment['HOME'] ?? '',
      tempDirectory: Directory.systemTemp.path,
    ),
  );
  await FailureLogStore.instance.init();
  await JobController.instance.restoreRetryableFailures();
  await FailurePatternMemory.bootstrap();
  await BuildSolutionMemory.bootstrap();
  await DeployTrackStore.instance.load();
  await MemorySafeModeController.instance.bootstrap();
  await UiNagPrefs.refreshCache();
  await JobController.refreshUiNagPrefs();
  await CrashSessionTracker.installGlobalHandlers();
  await UiResponsivenessMonitor.instance.bootstrap();
  RuntimeActivityMonitor.instance.start();
  // Detect when /Applications/Delete Fix.app is newer than us (zombie).
  // Posts a 「지금 재실행」 banner via the messenger key on the first
  // tick. The check has no side effects when we're already the freshest.
  ZombieBuildSelfCheck.start();
  ExternalTerminalBackgroundWatcher.start();

  runApp(const DeleteFixApp());
}

class DeleteFixApp extends StatelessWidget {
  const DeleteFixApp({super.key});

  @override
  Widget build(BuildContext context) {
    return _localizedMaterialApp(
      title: 'Delete Fix',
      home: const DesktopHomeScreen(),
    );
  }
}

Widget _localizedMaterialApp({
  required String title,
  required Widget home,
  bool showBuildCornerBadge = true,
  bool enableCrashRecoveryHost = true,
}) {
  return ListenableBuilder(
    listenable: LocaleController.instance,
    builder: (BuildContext _, Widget? _) {
      return MaterialApp(
        title: title,
        navigatorKey: DeleteFixNavigator.rootKey,
        scaffoldMessengerKey: DeleteFixNavigator.messengerKey,
        debugShowCheckedModeBanner: false,
        theme: _deleteFixTheme(),
        themeMode: ThemeMode.light,
        locale: LocaleController.instance.effectiveLocale,
        supportedLocales: const <Locale>[
          Locale('en'),
          Locale('ko'),
          Locale('ja'),
        ],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (BuildContext context, Widget? child) {
          if (child == null) return const SizedBox.shrink();
          final Widget overlayChild = AppBuildIdentityOverlay(
            showCornerBadge: showBuildCornerBadge,
            child: child,
          );
          return UiLagOverlayHost(
            child: enableCrashRecoveryHost
                ? CrashRecoveryHost(child: overlayChild)
                : overlayChild,
          );
        },
        home: home,
      );
    },
  );
}
