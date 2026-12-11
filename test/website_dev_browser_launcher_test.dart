import 'package:app_delete_assistant/desktop/website_dev_browser_launcher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pickBest prefers last localhost (Next alternate port)', () {
    const String log = '''
⚠ Port 3000 is in use by process 16754, using available port 3001 instead.
▲ Next.js 16.2.6 (Turbopack)
- Local:         http://localhost:3001
- Network:       http://192.168.1.105:3001
✓ Ready in 407ms
''';
    expect(
      pickBestUrlFromDevServerLog(log),
      'http://localhost:3001',
    );
  });

  test('pickBest uses 127.0.0.1 when no localhost label', () {
    expect(
      pickBestUrlFromDevServerLog('listen on http://127.0.0.1:4310/foo'),
      'http://127.0.0.1:4310/foo',
    );
  });

  test('pickBest falls back to LAN when no loopback', () {
    expect(
      pickBestUrlFromDevServerLog(
        '- Network:       http://192.168.1.105:3001\n',
      ),
      'http://192.168.1.105:3001',
    );
  });
}
