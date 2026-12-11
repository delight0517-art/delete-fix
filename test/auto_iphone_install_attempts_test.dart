import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:app_delete_assistant/desktop/auto_iphone_install_attempts.dart';
import 'package:app_delete_assistant/desktop/deploy_track_store.dart';
import 'package:app_delete_assistant/desktop/job_auto_retry.dart';
import 'package:app_delete_assistant/desktop/job_retry.dart';
import 'package:app_delete_assistant/desktop/jobs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'only an explicit capacity denial releases a claimed build for retry',
    () async {
      SharedPreferences.setMockInitialValues({});
      final entry = DeployBacklogEntry(
        projectRoot: '/repo/Selah',
        folderName: 'Selah',
        productName: 'Selah',
        platform: DeployPlatform.iphone,
        localVersion: '1.0+2',
        deviceVersion: '1.0+1',
        reasons: [],
      );
      const gib = 1024 * 1024 * 1024;
      expect(
        await AutoIphoneInstallAttempts.claim(
          entry,
          'phone',
          availableBytes: 36 * gib,
        ),
        AutoIphoneInstallClaim.allowed,
      );
      expect(
        await AutoIphoneInstallAttempts.claim(
          entry,
          'phone',
          availableBytes: 42 * gib,
        ),
        AutoIphoneInstallClaim.alreadyAttempted,
      );
      await AutoIphoneInstallAttempts.markCapacityWait(entry, 'phone');
      expect(
        await AutoIphoneInstallAttempts.claim(
          entry,
          'phone',
          availableBytes: (34.9 * gib).round(),
        ),
        AutoIphoneInstallClaim.insufficientCapacity,
      );
      expect(
        await AutoIphoneInstallAttempts.claim(
          entry,
          'phone',
          availableBytes: 35 * gib,
        ),
        AutoIphoneInstallClaim.allowed,
      );
    },
  );

  test('legacy attempt survives a changed installed-version readback', () async {
    SharedPreferences.setMockInitialValues({
      'auto_iphone_install_attempts_v1': [
        '["phone","/repo/RiseSync","com.rogan.risesync","1.0+2",null,"1.0+1"]',
      ],
    });
    final entry = DeployBacklogEntry(
      projectRoot: '/repo/RiseSync',
      folderName: 'RiseSync',
      productName: 'RiseSync',
      platform: DeployPlatform.iphone,
      localVersion: '1.0+2',
      deviceVersion: '1.0+2',
      bundleId: 'com.rogan.risesync',
      reasons: [],
    );
    expect(
      await AutoIphoneInstallAttempts.claim(
        entry,
        'phone',
        availableBytes: 29 * 1024 * 1024 * 1024,
      ),
      AutoIphoneInstallClaim.insufficientCapacity,
    );
  });

  test(
    'automatic timeout failure cannot bypass the attempt ledger via job retry',
    () async {
      SharedPreferences.setMockInitialValues({
        'deletefix_auto_retry_on_failure_v1': true,
      });
      var calls = 0;
      JobRetryHub.handler = (_) async {
        calls++;
      };
      final job = Job(id: 'automatic', title: 'Install', subtitle: 'RiseSync')
        ..autoRetryAllowed = false
        ..setRetrySpec(
          const JobRetrySpec(
            kind: JobRetryKind.terminalInstall,
            projectRoot: '/repo/RiseSync',
          ),
        )
        ..appendLine('기기 준비 시간초과');
      try {
        await JobAutoRetry.scheduleIfEnabled(job);
        expect(job.autoRetryCount, 0);
        expect(calls, 0);
        // A user's explicit retry is still available.
        await JobRetryHub.run(job.retrySpec!);
        expect(calls, 1);
      } finally {
        JobRetryHub.handler = null;
        job.dispose();
      }
    },
  );

  test('same automatic install is blocked across preference reloads', () async {
    SharedPreferences.setMockInitialValues({});
    DeployBacklogEntry entry(String version) => DeployBacklogEntry(
      projectRoot: '/repo/RiseSync',
      folderName: 'RiseSync',
      productName: 'RiseSync',
      platform: DeployPlatform.iphone,
      localVersion: version,
      deviceVersion: '1.0+1',
      reasons: [],
    );
    expect(
      await AutoIphoneInstallAttempts.claim(
        entry('1.0+2'),
        'phone',
        availableBytes: 36 * 1024 * 1024 * 1024,
      ),
      AutoIphoneInstallClaim.allowed,
    );
    await (await SharedPreferences.getInstance()).reload();
    expect(
      await AutoIphoneInstallAttempts.claim(
        entry('1.0+2'),
        'phone',
        availableBytes: 36 * 1024 * 1024 * 1024,
      ),
      AutoIphoneInstallClaim.alreadyAttempted,
    );
    expect(
      await AutoIphoneInstallAttempts.claim(
        entry('1.0+3'),
        'phone',
        availableBytes: 36 * 1024 * 1024 * 1024,
      ),
      AutoIphoneInstallClaim.allowed,
    );
    expect(
      await AutoIphoneInstallAttempts.claim(
        entry('1.0+2'),
        'other',
        availableBytes: 36 * 1024 * 1024 * 1024,
      ),
      AutoIphoneInstallClaim.allowed,
    );
  });

  test(
    'retries only after enough free space returns for a full build',
    () async {
      SharedPreferences.setMockInitialValues({});
      final DeployBacklogEntry candidate = DeployBacklogEntry(
        projectRoot: '/repo/RiseSync',
        folderName: 'RiseSync',
        productName: 'RiseSync',
        platform: DeployPlatform.iphone,
        localVersion: '1.0+2',
        deviceVersion: '1.0+1',
        reasons: [],
      );
      const int gib = 1024 * 1024 * 1024;

      expect(
        await AutoIphoneInstallAttempts.claim(
          candidate,
          'phone',
          availableBytes: (34.9 * gib).round(),
        ),
        AutoIphoneInstallClaim.insufficientCapacity,
      );
      expect(
        await AutoIphoneInstallAttempts.claim(
          candidate,
          'phone',
          availableBytes: (34.95 * gib).round(),
        ),
        AutoIphoneInstallClaim.insufficientCapacity,
      );
      expect(
        await AutoIphoneInstallAttempts.claim(
          candidate,
          'phone',
          availableBytes: 35 * gib,
        ),
        AutoIphoneInstallClaim.allowed,
      );
      expect(
        await AutoIphoneInstallAttempts.claim(
          candidate,
          'phone',
          availableBytes: 35 * gib,
        ),
        AutoIphoneInstallClaim.alreadyAttempted,
      );
    },
  );
}
