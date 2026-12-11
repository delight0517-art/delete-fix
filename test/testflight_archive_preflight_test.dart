import 'package:app_delete_assistant/desktop/testflight_archive_preflight.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reuses only a signed archive for the exact single bundle ID', () {
    expect(
      assessTestFlightArchive(
        actualBundleId: 'com.example.app',
        expectedBundleId: 'com.example.app',
        signatureValid: true,
      ),
      TestFlightArchiveState.signedCandidate,
    );
    expect(
      assessTestFlightArchive(
        actualBundleId: 'com.example.other',
        expectedBundleId: 'com.example.app',
        signatureValid: true,
      ),
      TestFlightArchiveState.wrongBundle,
    );
    expect(
      assessTestFlightArchive(
        actualBundleId: 'com.example.app',
        expectedBundleId: 'com.example.app',
        signatureValid: false,
      ),
      TestFlightArchiveState.unreadable,
    );
    expect(
      assessTestFlightArchive(
        actualBundleId: 'com.example.app',
        expectedBundleId: null,
        signatureValid: true,
      ),
      TestFlightArchiveState.bundleIdRequired,
    );
  });

  test('AI handoff is app-scoped and keeps build/upload human-triggered', () {
    final String prompt = testFlightAiHandoff(
      projectPath: '/apps/example',
      bundleIds: const <String>['com.example.app'],
      archive: const TestFlightArchivePreflight(
        state: TestFlightArchiveState.missing,
      ),
    );
    expect(prompt, contains('/apps/example'));
    expect(prompt, contains('com.example.app'));
    expect(prompt, contains('Do not build other apps'));
    expect(prompt, contains('without my explicit request'));
  });

  test('selects one valid bundle ID from a multi-app project', () {
    expect(
      testFlightBundleIdsForSelection(<String>[
        'com.example.second',
        'com.example.first',
        'com.example.first',
      ]),
      <String>['com.example.first', 'com.example.second'],
    );
    expect(
      testFlightBundleIdsForSelection(<String>[
        'com.example.first',
        'com.example.second',
      ], selectedBundleId: 'com.example.second'),
      <String>['com.example.second'],
    );
  });
}
