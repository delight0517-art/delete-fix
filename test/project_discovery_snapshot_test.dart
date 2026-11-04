import 'package:app_delete_assistant/desktop/mac_app_store.dart';
import 'package:app_delete_assistant/desktop/project_discovery_snapshot.dart';
import 'package:app_delete_assistant/desktop/project_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('reads discovery state without starting or mutating scans', () async {
    final ProjectStore projects = ProjectStore.instance;
    final MacAppStore macApps = MacAppStore.instance;
    final List beforeProjects = List.of(projects.projects);
    final List beforeApps = List.of(macApps.apps);

    final Map<String, Object?> snapshot =
        await ProjectDiscoverySnapshot.read('RiseSync');

    final Map<String, Object?> projectScan =
        Map<String, Object?>.from(snapshot['projectScan']! as Map);
    final Map<String, Object?> macAppScan =
        Map<String, Object?>.from(snapshot['macAppScan']! as Map);
    expect(projectScan['state'], 'not-run');
    expect(macAppScan['state'], 'not-run');
    expect(projects.scanning, isFalse);
    expect(macApps.scanning, isFalse);
    expect(projects.scannedAt, isNull);
    expect(macApps.scannedAt, isNull);
    expect(projects.projects, beforeProjects);
    expect(macApps.apps, beforeApps);
    expect(snapshot['searchRoots'], isA<List>());
  });
}
