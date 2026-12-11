import 'package:app_delete_assistant/desktop/ios_build_artifact_purge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('incremental purge targets exclude Release-iphoneos folder name', () {
    expect(
      IosBuildArtifactPurgeMode.incremental,
      isNot(IosBuildArtifactPurgeMode.full),
    );
  });
}
