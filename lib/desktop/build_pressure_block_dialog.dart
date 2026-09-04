import 'dart:io';

import 'package:flutter/material.dart';

import 'build_pressure_gate.dart';

enum BuildPressureDialogResult {
  cancelled,
  proceedAnyway,
  recheckAndProceed,
}

Future<BuildPressureDialogResult?> showBuildPressureBlockDialog({
  required BuildContext context,
  required BuildPressureWorkKind kind,
  required BuildPressureVerdict verdict,
  Future<void> Function()? onCopyTerminalRecipe,
  Future<void> Function()? onCopySiblingTerminalRecipe,
}) {
  final bool block = verdict.blocksProceed;
  final String workLabel = switch (kind) {
    BuildPressureWorkKind.iosInApp => 'iPhone 앱 안 빌드',
    BuildPressureWorkKind.iosTerminalHosted => 'Delete Fix가 돌리는 Terminal 빌드',
    BuildPressureWorkKind.androidInApp => 'Android APK (앱 안)',
    BuildPressureWorkKind.androidTerminalHosted => 'Android APK (Terminal 연동)',
    BuildPressureWorkKind.macBuild => 'Mac 빌드',
  };

  return showDialog<BuildPressureDialogResult>(
    context: context,
    barrierDismissible: !block,
    builder: (BuildContext ctx) {
      return AlertDialog(
        title: Text(verdict.headlineKo),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '시도하려던 작업: **$workLabel**',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              ...verdict.detailLinesKo.map(
                (String line) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(line, style: const TextStyle(height: 1.35)),
                ),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          if (onCopyTerminalRecipe != null)
            TextButton.icon(
              onPressed: () async {
                await onCopyTerminalRecipe();
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      behavior: SnackBarBehavior.floating,
                      content: Text('터미널 명령을 복사했어요.'),
                    ),
                  );
                }
              },
              icon: const Icon(Icons.content_copy_rounded, size: 18),
              label: const Text('터미널 명령 복사'),
            ),
          if (onCopySiblingTerminalRecipe != null)
            TextButton.icon(
              onPressed: () async {
                await onCopySiblingTerminalRecipe();
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      behavior: SnackBarBehavior.floating,
                      content: Text('별도 앱용 터미널 명령을 복사했어요.'),
                    ),
                  );
                }
              },
              icon: const Icon(Icons.copy_all_rounded, size: 18),
              label: const Text('별도 앱 · 명령 복사'),
            ),
          TextButton(
            onPressed: () async {
              await Process.run('open', <String>[
                '-a',
                'Activity Monitor',
              ]);
            },
            child: const Text('활동 모니터'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(
              BuildPressureDialogResult.recheckAndProceed,
            ),
            child: const Text('RAM 다시 확인'),
          ),
          if (!block)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(
                BuildPressureDialogResult.proceedAnyway,
              ),
              child: const Text('그래도 진행'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(
              BuildPressureDialogResult.cancelled,
            ),
            child: Text(block ? '닫기 (빌드 안 함)' : '취소'),
          ),
        ],
      );
    },
  );
}
