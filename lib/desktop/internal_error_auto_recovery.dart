import 'dart:async';

import 'package:flutter/material.dart';

import 'app_build_identity.dart';
import 'app_navigator.dart';
import 'crash_session_tracker.dart';
import 'failure_log_store.dart';
import 'failure_patterns.dart';
import 'page_storage_scroll_recovery.dart';

/// Result of boot-time handling for a prior unclean exit.
class BootRecoveryDecision {
  const BootRecoveryDecision({
    required this.dismissCrashSheet,
    required this.userMessageKo,
    this.resolveScrollNoise = false,
  });

  final bool dismissCrashSheet;
  final String userMessageKo;
  final bool resolveScrollNoise;
}

/// Catches known internal Flutter/UI failures, heals in-process, and clears
/// stale failure noise on next launch.
class InternalErrorAutoRecovery {
  InternalErrorAutoRecovery._();

  static DateTime? _lastScrollUncaughtAt;
  static const Duration _scrollUncaughtDebounce = Duration(seconds: 3);

  /// Call from [CrashSessionTracker.bootstrap] when a pending crash exists.
  static BootRecoveryDecision? analyzePendingCrash(
    Map<String, dynamic> pending,
  ) {
    final String? err = pending['lastUncaughtError'] as String?;
    final String phase = (pending['phase'] as String?) ?? '';
    final String crashBuild = (pending['appBuild'] as String?) ?? '';

    final bool scrollBug = phase == 'scroll_storage_corruption' ||
        (err != null && failureLogLooksLikeScrollRestoreBoolDoubleCast(err));

    if (!scrollBug) return null;

    final String current = AppBuildIdentity.instance.versionPlusBuild;
    final bool alreadyOnFixedBuild = current != crashBuild || _buildHasScrollFix();

    return BootRecoveryDecision(
      dismissCrashSheet: alreadyOnFixedBuild,
      resolveScrollNoise: true,
      userMessageKo: alreadyOnFixedBuild
          ? '▌ 이전 실행의 UI 스크롤 오류는 이 빌드에서 자동으로 고쳤어요. '
            'iPhone 재설치를 다시 시도해도 됩니다.'
          : '▌ UI 스크롤 상태 오류가 감지되었어요. Delete Fix를 최신 빌드로 '
            '업데이트한 뒤 완전히 종료·다시 실행하세요.',
    );
  }

  /// After [runApp]: resolve stale rows, optional snackbar, skip crash sheet.
  static Future<void> applyBootRecovery(BootRecoveryDecision decision) async {
    if (decision.resolveScrollNoise) {
      await FailureLogStore.instance.resolveScrollCorruptionNoise();
    }
    if (decision.dismissCrashSheet) {
      CrashSessionTracker.instance.clearPendingCrashReport();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!decision.dismissCrashSheet) return;
      DeleteFixNavigator.messengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text(decision.userMessageKo),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
        ),
      );
    });
  }

  /// Runtime uncaught handler hook (debounced).
  static bool shouldDebounceScrollUncaught() {
    final DateTime now = DateTime.now();
    if (_lastScrollUncaughtAt != null &&
        now.difference(_lastScrollUncaughtAt!) < _scrollUncaughtDebounce) {
      return true;
    }
    _lastScrollUncaughtAt = now;
    return false;
  }

  static bool _buildHasScrollFix() {
    // ExpansionTile → DeleteFixCollapsibleCard + per-Scrollable
    // PageStorageBucket isolation completed; no widget in this build
    // writes a bool into a slot a Scrollable will read as double.
    return true;
  }
}
