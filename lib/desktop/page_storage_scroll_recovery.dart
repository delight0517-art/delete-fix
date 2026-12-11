import 'dart:async';

import 'package:flutter/material.dart';

import 'app_navigator.dart';
import 'failure_log_store.dart';
import 'failure_patterns.dart';
import 'internal_error_auto_recovery.dart';

/// Detects and recovers from PageStorage scroll-offset corruption (bool stored
/// where Flutter expects `double?` — common with [PageStorageKey] on
/// [ExpansionTile] inside a [ListView]).
class PageStorageScrollRecovery {
  PageStorageScrollRecovery._();

  static int _recoveryGeneration = 0;
  static int _lastHandledGeneration = -1;

  /// Bump when recovery runs so widgets can drop stale expansion keys.
  static int get recoveryGeneration => _recoveryGeneration;

  /// Closes modal routes and surfaces a short in-app notice.
  static Future<void> recoverFromUncaught() async {
    if (_lastHandledGeneration == _recoveryGeneration) return;
    _lastHandledGeneration = _recoveryGeneration;
    _recoveryGeneration++;

    final NavigatorState? nav = DeleteFixNavigator.rootKey.currentState;
    if (nav != null) {
      try {
        nav.popUntil((Route<dynamic> route) => route.isFirst);
      } catch (_) {}
    }

    unawaited(FailureLogStore.instance.resolveScrollCorruptionNoise());

    DeleteFixNavigator.messengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(
          InternalErrorAutoRecovery.analyzePendingCrash(<String, dynamic>{
                'phase': 'scroll_storage_corruption',
                'lastUncaughtError':
                    "type 'bool' is not a subtype of type 'double?'",
              })?.userMessageKo ??
              '▌ UI 스크롤 상태를 초기화했어요. iPhone 재설치를 다시 시도해도 됩니다.',
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
      ),
    );
  }

  static bool shouldSuppressFailureRecordLoop(Object error) {
    return failureLogLooksLikeScrollRestoreBoolDoubleCast(error.toString());
  }
}
