import 'package:flutter/material.dart';

/// Root navigator / messenger keys for recovery flows when no [BuildContext]
/// is available (uncaught errors, crash sheet on cold start).
class DeleteFixNavigator {
  DeleteFixNavigator._();

  static final GlobalKey<NavigatorState> rootKey =
      GlobalKey<NavigatorState>(debugLabel: 'deleteFixRoot');

  static final GlobalKey<ScaffoldMessengerState> messengerKey =
      GlobalKey<ScaffoldMessengerState>(debugLabel: 'deleteFixMessenger');
}
