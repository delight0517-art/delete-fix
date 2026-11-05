import 'package:app_delete_assistant/ai/project_discovery_intent.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('asksProjectDiscoveryRecovery', () {
    test('recognizes missing project and app-to-source mapping questions', () {
      expect(asksProjectDiscoveryRecovery('예전 프로젝트가 목록에 안 보여요'), isTrue);
      expect(asksProjectDiscoveryRecovery('앱과 소스가 연결되지 않아요'), isTrue);
      expect(asksProjectDiscoveryRecovery('앱 매칭이 안 돼요'), isTrue);
    });

    test(
      'does not attach source diagnostics to generic app visibility issues',
      () {
        expect(asksProjectDiscoveryRecovery('앱이 안 보여요'), isFalse);
        expect(asksProjectDiscoveryRecovery('The app is not showing'), isFalse);
        expect(asksProjectDiscoveryRecovery('프로젝트 목록이 보여요'), isFalse);
      },
    );
  });
}
