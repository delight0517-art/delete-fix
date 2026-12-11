import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:app_delete_assistant/desktop/launcher_polling.dart';

void main() {
  test(
    'stops hidden-window refreshes and resumes with an immediate refresh',
    () async {
      int refreshCount = 0;
      final LauncherPolling polling = LauncherPolling(
        interval: const Duration(milliseconds: 15),
        refresh: () async => refreshCount++,
      );

      polling.resume();
      await Future<void>.delayed(const Duration(milliseconds: 45));
      expect(refreshCount, greaterThanOrEqualTo(3));

      polling.pause();
      final int pausedCount = refreshCount;
      await Future<void>.delayed(const Duration(milliseconds: 45));
      expect(refreshCount, pausedCount);

      polling.resume();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      expect(refreshCount, pausedCount + 1);
      await polling.disposeCurrentWindowHandler();
    },
  );

  test('does not overlap slow snapshot requests', () async {
    int concurrent = 0;
    int maxConcurrent = 0;
    final List<Completer<void>> requests = <Completer<void>>[];
    final LauncherPolling polling = LauncherPolling(
      interval: const Duration(milliseconds: 10),
      refresh: () async {
        concurrent++;
        if (concurrent > maxConcurrent) maxConcurrent = concurrent;
        final Completer<void> request = Completer<void>();
        requests.add(request);
        await request.future;
        concurrent--;
      },
    );

    polling.resume();
    await Future<void>.delayed(const Duration(milliseconds: 35));
    expect(requests, hasLength(1));
    expect(maxConcurrent, 1);

    requests.single.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(requests, hasLength(2));
    expect(maxConcurrent, 1);
    requests.last.complete();
    await polling.disposeCurrentWindowHandler();
  });
}
