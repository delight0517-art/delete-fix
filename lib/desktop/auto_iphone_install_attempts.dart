import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'mac_disk_space_recovery.dart';
import 'deploy_track_store.dart';

enum AutoIphoneInstallClaim { allowed, insufficientCapacity, alreadyAttempted }

/// Persist before dispatch so failures, reconnects and app restarts cannot loop.
abstract final class AutoIphoneInstallAttempts {
  static const _storageKey = 'auto_iphone_install_attempts_v1';
  static const minimumCapacityIncreaseBytes = 1 << 30;

  static List<Object?> _identity(DeployBacklogEntry entry, String deviceId) => [
    deviceId,
    entry.projectRoot,
    entry.bundleId,
    entry.localVersion,
    entry.lastSourceModified?.microsecondsSinceEpoch,
  ];

  static Future<void> markCapacityWait(
    DeployBacklogEntry entry,
    String deviceId,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final identity = _identity(entry, deviceId);
    final key = jsonEncode(identity);
    final attempts = prefs.getStringList(_storageKey) ?? <String>[];
    attempts.removeWhere(
      (attempt) =>
          jsonEncode(
            (jsonDecode(attempt) as List).take(identity.length).toList(),
          ) ==
          key,
    );
    attempts.add(jsonEncode([...identity, null, 'capacity_wait']));
    if (!await prefs.setStringList(_storageKey, attempts)) {
      throw StateError('용량 대기 상태를 저장하지 못했습니다.');
    }
  }

  static bool shouldRetryAfterCapacityIncrease({
    required int? previousBytes,
    required int? currentBytes,
  }) {
    final double? currentGb = currentBytes == null
        ? null
        : currentBytes / (1024 * 1024 * 1024);
    return previousBytes != null &&
        currentBytes != null &&
        MacDiskSpaceRecovery.hasDiskBudget(
          freeGb: currentGb,
          estimatedOperationGb: MacDiskSpaceRecovery.autoIosUpdateEstimateGb,
        ) &&
        currentBytes - previousBytes >= minimumCapacityIncreaseBytes;
  }

  static Future<AutoIphoneInstallClaim> claim(
    DeployBacklogEntry entry,
    String deviceId, {
    int? availableBytes,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final List<Object?> identity = _identity(entry, deviceId);
    final int? freeBytes =
        availableBytes ??
        (await MacDiskSpaceRecovery.queryHomeVolume())?.availableBytes;
    final double? freeGb = freeBytes == null
        ? null
        : freeBytes / (1024 * 1024 * 1024);
    final bool hasBuildBudget = MacDiskSpaceRecovery.hasDiskBudget(
      freeGb: freeGb,
      estimatedOperationGb: MacDiskSpaceRecovery.autoIosUpdateEstimateGb,
    );
    final attempts = prefs.getStringList(_storageKey) ?? <String>[];
    final String key = jsonEncode(identity);
    final int previousIndex = attempts.lastIndexWhere((attempt) {
      final List<Object?> row = (jsonDecode(attempt) as List<Object?>);
      return jsonEncode(row.take(identity.length).toList()) == key;
    });
    if (previousIndex >= 0) {
      final List<Object?> previous =
          jsonDecode(attempts[previousIndex]) as List<Object?>;
      final int? previousBytes = previous.length > identity.length
          ? int.tryParse('${previous[identity.length]}')
          : null;
      final String? previousState = previous.length > identity.length + 1
          ? previous[identity.length + 1] as String?
          : null;
      if ((previousState == 'capacity_wait' && hasBuildBudget) ||
          (previousState == null &&
              shouldRetryAfterCapacityIncrease(
                previousBytes: previousBytes,
                currentBytes: freeBytes,
              ))) {
        attempts.removeWhere((attempt) {
          final List<Object?> row = jsonDecode(attempt) as List<Object?>;
          return jsonEncode(row.take(identity.length).toList()) == key;
        });
      } else {
        // Upgrade old rows that stored the installed version (or no capacity)
        // into a baseline. A later retry requires fresh, sufficient space.
        if (previousBytes == null && freeBytes != null) {
          attempts[previousIndex] = jsonEncode(<Object?>[
            ...identity,
            freeBytes,
            ?previousState,
          ]);
          if (!await prefs.setStringList(_storageKey, attempts)) {
            throw StateError('자동 설치 공간 기준을 저장하지 못했습니다.');
          }
        }
        return previousState == 'claimed' || hasBuildBudget
            ? AutoIphoneInstallClaim.alreadyAttempted
            : AutoIphoneInstallClaim.insufficientCapacity;
      }
    }
    attempts.add(
      jsonEncode(<Object?>[
        ...identity,
        freeBytes,
        hasBuildBudget ? 'claimed' : 'capacity_wait',
      ]),
    );
    if (!await prefs.setStringList(_storageKey, attempts)) {
      throw StateError('자동 설치 시도 기록을 저장하지 못해 설치를 중단합니다.');
    }
    return hasBuildBudget
        ? AutoIphoneInstallClaim.allowed
        : AutoIphoneInstallClaim.insufficientCapacity;
  }
}
