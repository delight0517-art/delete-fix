import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/external_terminal_install_queue.dart';

void main() {
  test(
    'iOS Terminal installs start immediately only when the queue is idle',
    () {
      expect(
        ExternalTerminalInstallQueue.shouldStartImmediately(
          deployBatchQueue: false,
          queueBusy: false,
          pendingCount: 0,
        ),
        isTrue,
      );

      expect(
        ExternalTerminalInstallQueue.shouldStartImmediately(
          deployBatchQueue: false,
          queueBusy: true,
          pendingCount: 0,
        ),
        isFalse,
      );

      expect(
        ExternalTerminalInstallQueue.shouldStartImmediately(
          deployBatchQueue: false,
          queueBusy: false,
          pendingCount: 1,
        ),
        isFalse,
      );

      expect(
        ExternalTerminalInstallQueue.shouldStartImmediately(
          deployBatchQueue: true,
          queueBusy: false,
          pendingCount: 0,
        ),
        isFalse,
      );
    },
  );
}
