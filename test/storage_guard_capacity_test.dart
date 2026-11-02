import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_delete_assistant/desktop/storage_guard_capacity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only a structured storage guard refusal is deferred', () {
    expect(
      StorageGuardCapacity.isCapacityDenial([
        '용량 부족: {"requiredGiB":35,"shortfallGiB":2}',
      ]),
      isTrue,
    );
    expect(
      StorageGuardCapacity.isCapacityDenial(['설치 실패', 'iPhone 용량 부족']),
      isFalse,
    );
  });

  test('only ready Delete Fix tasks contribute to the readiness event', () {
    expect(
      StorageGuardCapacity.readySignature({
        'capacityWaits': {
          'a': {'consumer': 'deletefix', 'state': 'waiting'},
          'b': {'consumer': 'other', 'state': 'ready', 'readyAt': 1},
          'c': {'consumer': 'deletefix', 'state': 'ready', 'readyAt': 2},
        },
      }),
      'c:2',
    );
    expect(StorageGuardCapacity.readySignature({}), isEmpty);
  });

  test('atomic replacement of guard state wakes the receiver', () async {
    final directory = await Directory.systemTemp.createTemp(
      'deletefix-capacity-',
    );
    final watcher = StorageGuardCapacity(directory: directory);
    final ready = Completer<void>();
    try {
      await watcher.start(() {
        if (!ready.isCompleted) ready.complete();
      }, onError: ready.completeError);
      final temporary = File('${directory.path}/replacement.json');
      await temporary.writeAsString(
        jsonEncode({
          'capacityWaits': {
            'waiting-job': {
              'consumer': 'deletefix',
              'state': 'waiting',
              'key': 'waiting-key',
            },
            'job': {
              'consumer': 'deletefix',
              'state': 'ready',
              'readyAt': 1,
              'key': 'queued-job',
            },
          },
        }),
      );
      await temporary.rename('${directory.path}/state.json');
      await ready.future.timeout(const Duration(seconds: 5));
      expect(await watcher.readyKeys(), {'queued-job'});
      expect(await watcher.waitingKeys(), {'waiting-key'});
    } finally {
      watcher.dispose();
      await directory.delete(recursive: true);
    }
  });
}
