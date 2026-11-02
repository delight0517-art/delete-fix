import 'dart:convert';

import 'package:deletefix_ai_feature/deletefix_ai_feature.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _sessionKey = 'deletefix_chatgpt_session_v1';

void _seedSession({bool planScope = true, bool expired = false}) {
  FlutterSecureStorage.setMockInitialValues({
    _sessionKey: jsonEncode({
      'clientId': 'registered-client',
      'subject': 'test-user',
      'email': 'test@example.invalid',
      'idToken': 'test-id-token',
      'accessToken': 'access-token',
      'refreshToken': 'refresh-token',
      'expiresAt': DateTime.now()
          .add(Duration(hours: expired ? -1 : 1))
          .toIso8601String(),
      'scopes': ['openid', if (planScope) 'chatgpt.tokens.use.direct'],
    }),
  });
}

String _event(Map<String, Object?> value) => 'data: ${jsonEncode(value)}\n\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    _seedSession();
  });

  test(
    'lists only visible account models and sends selected slug via Responses',
    () async {
      final requests = <http.BaseRequest>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/v1/models') {
          return http.Response(
            jsonEncode({
              'models': [
                {
                  'slug': 'current-model',
                  'display_name': 'Current Model',
                  'visibility': 'list',
                },
                {
                  'slug': 'hidden-model',
                  'display_name': 'Hidden',
                  'visibility': 'hidden',
                },
              ],
            }),
            200,
          );
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(request.url.path, '/v1/responses');
        expect(request.headers['authorization'], 'Bearer access-token');
        expect(body['model'], 'current-model');
        expect(body['instructions'], 'Keep it brief.');
        expect(body['store'], isFalse);
        expect(body['stream'], isTrue);
        expect(
          (body['input'] as List).every((m) => m['role'] != 'system'),
          isTrue,
        );
        return http.Response(
          _event({'type': 'response.output_text.delta', 'delta': 'Done.'}) +
              _event({'type': 'response.completed', 'response': {}}),
          200,
        );
      });
      final service = ChatGptPlanAuthService(client: client);
      final models = await service.availableModels();
      expect(models.map((model) => model.id), ['chatgpt:current-model']);
      expect(models.single.label, 'Current Model · ChatGPT 플랜');
      expect(
        await service.complete(
          model: models.single.id,
          messages: const [ApiMessage(role: 'user', content: 'Hi')],
          systemPrompt: 'Keep it brief.',
        ),
        'Done.',
      );
      expect(requests.map((request) => request.url.path), [
        '/v1/models',
        '/v1/models',
        '/v1/responses',
      ]);
    },
  );

  test('does not call OpenAI without the explicit plan-use scope', () async {
    _seedSession(planScope: false);
    var requests = 0;
    final service = ChatGptPlanAuthService(
      client: MockClient((_) async {
        requests++;
        return http.Response('{}', 200);
      }),
    );
    await expectLater(service.availableModels(), throwsStateError);
    expect(requests, 0);
  });

  test(
    'serializes rotating refresh and stops when plan permission is removed',
    () async {
      _seedSession(expired: true);
      var refreshes = 0;
      final service = ChatGptPlanAuthService(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/.well-known/openid-configuration')) {
            return http.Response(
              jsonEncode({
                'issuer': 'https://auth.openai.com',
                'authorization_endpoint': 'https://auth.openai.com/authorize',
                'token_endpoint':
                    'https://auth.openai.com/api/accounts/oauth/token',
                'jwks_uri': 'https://auth.openai.com/.well-known/jwks.json',
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/oauth/token')) {
            refreshes++;
            await Future<void>.delayed(Duration.zero);
            return http.Response(
              jsonEncode({
                'access_token': 'rotated-access',
                'refresh_token': 'rotated-refresh',
                'expires_in': 3600,
                'scope': 'openid',
              }),
              200,
            );
          }
          fail('Model lookup is blocked after plan permission is removed.');
        }),
      );
      final results = await Future.wait(
        List.generate(2, (_) async {
          try {
            await service.availableModels();
            return 'unexpected-success';
          } on StateError {
            return 'permission-removed';
          }
        }),
      );
      expect(refreshes, 1);
      expect(results, ['permission-removed', 'permission-removed']);
    },
  );

  test(
    'partial or failed Responses streams never become successful replies',
    () async {
      await expectLater(
        readChatGptStream(
          Stream.value(
            utf8.encode(
              _event({
                'type': 'response.output_text.delta',
                'delta': 'partial',
              }),
            ),
          ),
        ),
        throwsStateError,
      );
      await expectLater(
        readChatGptStream(
          Stream.value(
            utf8.encode(
              _event({
                'type': 'response.failed',
                'response': {
                  'error': {'code': 'plan_limit'},
                },
              }),
            ),
          ),
        ),
        throwsStateError,
      );
    },
  );
}
