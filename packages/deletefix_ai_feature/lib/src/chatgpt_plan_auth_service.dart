import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:jose/jose.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'ai_diag_log.dart';
import 'ai_models.dart';

class ChatGptPlanAuthService {
  ChatGptPlanAuthService({http.Client? client, FlutterSecureStorage? storage})
    : _client = client ?? http.Client(),
      _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(encryptedSharedPreferences: true),
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock,
            ),
            mOptions: MacOsOptions(useDataProtectionKeyChain: false),
          );

  static final ChatGptPlanAuthService instance = ChatGptPlanAuthService();
  static const _key = 'deletefix_chatgpt_session_v1';
  static const _registrationKey = 'deletefix_chatgpt_registration_v1';
  static const _hostKey = 'deletefix_chatgpt_host_v1';
  static const _issuer = 'https://auth.openai.com';
  static const _resource = 'https://api.openai.com/v1';
  static const _scope = 'chatgpt.tokens.use.direct';
  final FlutterSecureStorage _storage;
  final http.Client _client;
  Future<_Session>? _refreshing;
  bool _signingIn = false;
  int _sessionVersion = 0;

  Future<bool> get hasSession async => (await _read()) != null;

  Future<String?> get email async => (await _read())?.email;

  Future<bool> openUsageSettings() => launchUrl(
    Uri.https('chatgpt.com', '/settings/usage'),
    mode: LaunchMode.externalApplication,
  );

  Future<List<AiModelOption>> availableModels() async {
    final session = await _authorized();
    final response = await _client.get(
      Uri.parse('$_resource/models'),
      headers: {'authorization': 'Bearer ${session.accessToken}'},
    );
    if (response.statusCode != 200) {
      throw HttpException('ChatGPT models HTTP ${response.statusCode}');
    }
    final body = _json(response.body);
    return [
      for (final model
          in (body['models'] as List? ?? const []).whereType<Map>())
        if (model['visibility'] == 'list' && model['slug'] is String)
          AiModelOption(
            id: 'chatgpt:${model['slug']}',
            label: '${model['display_name'] ?? model['slug']} · ChatGPT 플랜',
            provider: 'openai',
          ),
    ];
  }

  Future<String> complete({
    required String model,
    required List<ApiMessage> messages,
    String? systemPrompt,
    int maxTokens = 4096,
  }) async {
    final session = await _authorized();
    final slug = model.startsWith('chatgpt:') ? model.substring(8) : '';
    if (slug.isEmpty) throw StateError('ChatGPT 플랜 모델을 선택해 주세요.');
    if (!(await availableModels()).any((option) => option.id == model)) {
      throw StateError('현재 계정에서 사용할 수 없는 ChatGPT 모델입니다.');
    }
    final input = <Map<String, String>>[
      for (final message in messages)
        {
          'role': message.role == 'assistant' ? 'assistant' : 'user',
          'content': message.content,
        },
    ];
    final request = http.Request('POST', Uri.parse('$_resource/responses'))
      ..headers.addAll({
        'authorization': 'Bearer ${session.accessToken}',
        'content-type': 'application/json',
      })
      ..body = jsonEncode({
        'model': slug,
        if (systemPrompt != null && systemPrompt.isNotEmpty)
          'instructions': systemPrompt,
        'input': input,
        'max_output_tokens': maxTokens,
        'store': false,
        'stream': true,
      });
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      await response.stream.drain<void>();
      throw HttpException('ChatGPT Responses HTTP ${response.statusCode}');
    }
    return readChatGptStream(response.stream);
  }

  Future<void> signIn() async {
    if (_signingIn) throw StateError('ChatGPT 로그인이 이미 진행 중입니다.');
    _signingIn = true;
    HttpServer? server;
    var phase = 'load_session';
    try {
      final previous = await _read();
      phase = 'prepare_host';
      final host = await _hostId();
      phase = 'start_callback_listener';
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final redirect = Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: server.port,
        path: '/auth/callback',
      );
      final state = _random(32), nonce = _random(32), verifier = _random(64);
      final callback = Completer<Uri>();
      final subscription = server.listen((request) async {
        final uri = request.uri;
        final bool accepted =
            request.method == 'GET' &&
            uri.path == '/auth/callback' &&
            uri.queryParameters['state'] == state;
        request.response
          ..statusCode = accepted ? 200 : HttpStatus.badRequest
          ..headers.contentType = ContentType.html
          ..write(
            accepted
                ? '<!doctype html><meta charset="utf-8"><p>Delete Fix 로그인 결과를 확인했습니다. 이 탭을 닫아도 됩니다.</p>'
                : '<!doctype html><meta charset="utf-8"><p>로그인 응답을 확인하지 못했습니다.</p>',
          );
        await request.response.close();
        if (accepted && !callback.isCompleted) {
          callback.complete(uri);
        }
      });
      final clientId =
          previous?.clientId ??
          await _storage.read(key: _registrationKey) ??
          'dynamic_agent_client';
      phase = 'discover_openid_endpoints';
      final challenge = base64Url
          .encode(sha256.convert(utf8.encode(verifier)).bytes)
          .replaceAll('=', '');
      final discovery = await _discovery();
      final authorization =
          Uri.parse(discovery['authorization_endpoint'] as String).replace(
            queryParameters: {
              'client_id': clientId,
              if (clientId == 'dynamic_agent_client')
                'agent_name_hint': 'Delete Fix',
              'ext_agent_host_id': host,
              'response_type': 'code',
              'redirect_uri': redirect.toString(),
              'scope':
                  'openid profile email offline_access resource.invoke $_scope',
              'resource': _resource,
              'state': state,
              'nonce': nonce,
              'code_challenge': challenge,
              'code_challenge_method': 'S256',
            },
          );
      try {
        phase = 'open_browser';
        if (!await launchUrl(
          authorization,
          mode: LaunchMode.externalApplication,
        )) {
          throw StateError('기본 브라우저를 열 수 없습니다.');
        }
        phase = 'wait_for_callback';
        final result = await callback.future.timeout(
          const Duration(minutes: 5),
        );
        phase = 'validate_callback';
        if (result.queryParameters['state'] != state ||
            result.queryParameters.containsKey('error')) {
          throw StateError('ChatGPT 로그인이 취소되었거나 state 검증에 실패했습니다.');
        }
        final code = result.queryParameters['code'];
        final issuedClient =
            result.queryParameters['client_id'] ??
            (clientId == 'dynamic_agent_client' ? null : clientId);
        if (code == null ||
            issuedClient == null ||
            issuedClient == 'dynamic_agent_client' ||
            (clientId != 'dynamic_agent_client' && issuedClient != clientId)) {
          throw StateError('ChatGPT 앱 등록 응답을 검증하지 못했습니다.');
        }
        phase = 'exchange_authorization_code';
        final tokenResponse = await _client.post(
          Uri.parse(discovery['token_endpoint'] as String),
          headers: {'content-type': 'application/x-www-form-urlencoded'},
          body: {
            'grant_type': 'authorization_code',
            'client_id': issuedClient,
            'code': code,
            'code_verifier': verifier,
            'redirect_uri': redirect.toString(),
            'resource': _resource,
          },
        );
        if (tokenResponse.statusCode != 200) {
          throw HttpException('ChatGPT token HTTP ${tokenResponse.statusCode}');
        }
        final tokens = _json(tokenResponse.body);
        final idToken = tokens['id_token'] as String?;
        if (idToken == null) throw StateError('ID token이 없습니다.');
        phase = 'verify_identity_token';
        final identity = await _verifyIdToken(idToken, issuedClient, nonce);
        if (previous != null && previous.subject != identity['sub']) {
          throw StateError('기존에 연결한 ChatGPT 계정과 다릅니다. 먼저 연결을 해제하세요.');
        }
        final scopes = (tokens['scope']?.toString() ?? '').split(RegExp(r'\s+'))
          ..removeWhere((s) => s.isEmpty);
        if (!scopes.contains(_scope)) {
          throw StateError('ChatGPT 플랜 사용 권한(scope)을 받지 못했습니다.');
        }
        if (tokens['access_token'] is! String ||
            tokens['refresh_token'] is! String) {
          throw StateError('OAuth token 응답이 불완전합니다.');
        }
        phase = 'save_client_registration';
        await _storage.write(key: _registrationKey, value: issuedClient);
        phase = 'save_session_in_keychain';
        await _write(
          _Session(
            clientId: issuedClient,
            subject: identity['sub']!,
            email: identity['email'] ?? '',
            idToken: idToken,
            accessToken: tokens['access_token'] as String,
            refreshToken: tokens['refresh_token'] as String,
            expiresAt: DateTime.now().add(
              Duration(
                seconds: (tokens['expires_in'] as num?)?.toInt() ?? 3600,
              ),
            ),
            scopes: scopes,
          ),
        );
      } finally {
        await subscription.cancel();
      }
    } on Object catch (error) {
      final String details = error is PlatformException && error.details is int
          ? ' osStatus=${error.details}'
          : '';
      AiDiagLog.append(
        'auth_signin_failed phase=$phase error=${error.runtimeType}$details',
      );
      rethrow;
    } finally {
      await server?.close(force: true);
      _signingIn = false;
    }
  }

  Future<void> disconnect() async {
    _sessionVersion++;
    final session = await _read();
    if (session != null && session.refreshToken.isNotEmpty) {
      try {
        final discovery = await _discovery();
        final endpoint = discovery['revocation_endpoint']?.toString();
        if (endpoint != null &&
            Uri.parse(endpoint).host == 'auth.openai.com' &&
            Uri.parse(endpoint).scheme == 'https') {
          await _client.post(
            Uri.parse(endpoint),
            headers: {'content-type': 'application/x-www-form-urlencoded'},
            body: {
              'token': session.refreshToken,
              'token_type_hint': 'refresh_token',
              'client_id': session.clientId,
            },
          );
        }
      } catch (_) {
        /* Local sign-out still succeeds when remote revocation is unavailable. */
      }
    }
    await _storage.delete(key: _key);
    await _storage.delete(key: _registrationKey);
  }

  Future<_Session> _authorized() async {
    var session = await _read();
    if (session == null || !session.scopes.contains(_scope)) {
      throw StateError('ChatGPT 플랜 연결이 필요합니다.');
    }
    if (session.expiresAt.isBefore(
      DateTime.now().add(const Duration(minutes: 2)),
    )) {
      session = await (_refreshing ??= _refresh(
        session,
      ).whenComplete(() => _refreshing = null));
    }
    if (!session.scopes.contains(_scope)) {
      throw StateError('ChatGPT 플랜 사용 권한이 없습니다.');
    }
    return session;
  }

  Future<_Session> _refresh(_Session old) async {
    final version = _sessionVersion;
    final discovery = await _discovery();
    final response = await _client.post(
      Uri.parse(discovery['token_endpoint'] as String),
      headers: {'content-type': 'application/x-www-form-urlencoded'},
      body: {
        'grant_type': 'refresh_token',
        'client_id': old.clientId,
        'refresh_token': old.refreshToken,
        'resource': _resource,
      },
    );
    if (response.statusCode != 200) {
      throw HttpException('ChatGPT token refresh HTTP ${response.statusCode}');
    }
    final body = _json(response.body);
    if (body['access_token'] is! String || body['refresh_token'] is! String) {
      throw StateError('ChatGPT refresh token 응답이 불완전합니다.');
    }
    final scopes = (body['scope']?.toString() ?? old.scopes.join(' ')).split(
      RegExp(r'\s+'),
    )..removeWhere((s) => s.isEmpty);
    if (version != _sessionVersion) throw StateError('ChatGPT 연결 상태가 변경되었습니다.');
    final session = old.copyWith(
      accessToken: body['access_token'] as String,
      refreshToken: body['refresh_token'] as String,
      scopes: scopes,
      expiresAt: DateTime.now().add(
        Duration(seconds: (body['expires_in'] as num?)?.toInt() ?? 3600),
      ),
    );
    await _write(session);
    return session;
  }

  Future<Map<String, String>> _verifyIdToken(
    String token,
    String clientId,
    String nonce,
  ) async {
    final parts = token.split('.');
    if (parts.length != 3) throw const FormatException('Invalid ID token');
    final header = _json(
      utf8.decode(base64Url.decode(base64Url.normalize(parts.first))),
    );
    if (header['alg'] != 'RS256' || header['kid'] is! String) {
      throw const FormatException('Invalid ID token signature header');
    }
    final discovery = await _discovery();
    final jwksUri = Uri.tryParse(discovery['jwks_uri']?.toString() ?? '');
    if (discovery['issuer'] != _issuer ||
        jwksUri?.scheme != 'https' ||
        jwksUri?.host != 'auth.openai.com') {
      throw StateError('OpenID issuer/JWKS validation failed');
    }
    final jwksResponse = await _client.get(jwksUri!);
    if (jwksResponse.statusCode != 200) {
      throw StateError('OpenID JWKS request failed');
    }
    final keys = (_json(jwksResponse.body)['keys'] as List? ?? const [])
        .whereType<Map>();
    Map? jwk;
    for (final key in keys) {
      if (key['kid'] == header['kid'] &&
          key['kty'] == 'RSA' &&
          (key['use'] == null || key['use'] == 'sig') &&
          (key['alg'] == null || key['alg'] == 'RS256')) {
        jwk = key;
        break;
      }
    }
    if (jwk == null) throw StateError('ID token signing key is missing');
    final store = JsonWebKeyStore()
      ..addKey(JsonWebKey.fromJson(Map<String, dynamic>.from(jwk)));
    final claims = (await JsonWebToken.decodeAndVerify(
      token,
      store,
      allowedArguments: const ['RS256'],
    )).claims;
    final aud = claims['aud'];
    final audiences = aud is String
        ? [aud]
        : aud is List
        ? aud
        : const [];
    if (claims.issuer?.toString() != _issuer ||
        !audiences.contains(clientId) ||
        (claims['azp'] != null && claims['azp'] != clientId) ||
        claims.expiry == null ||
        claims.expiry!.isBefore(DateTime.now()) ||
        (claims.notBefore?.isAfter(DateTime.now()) ?? false) ||
        claims['nonce'] != nonce ||
        claims.subject == null ||
        claims.subject!.isEmpty) {
      throw StateError('ID token claim validation failed');
    }
    return {'sub': claims.subject!, 'email': claims['email']?.toString() ?? ''};
  }

  Future<String> _hostId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_hostKey);
    if (id == null) {
      final b = List<int>.generate(16, (_) => Random.secure().nextInt(256));
      b[6] = (b[6] & 15) | 64;
      b[8] = (b[8] & 63) | 128;
      final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
      id =
          'urn:uuid:${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
      await prefs.setString(_hostKey, id);
    }
    return id;
  }

  Future<Map<String, dynamic>> _discovery() async {
    final response = await _client
        .get(Uri.parse('$_issuer/.well-known/openid-configuration'))
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw StateError('OpenID discovery failed');
    final body = _json(response.body);
    if (body['issuer'] != _issuer) throw StateError('OpenID issuer mismatch');
    for (final key in [
      'authorization_endpoint',
      'token_endpoint',
      'jwks_uri',
      'revocation_endpoint',
    ]) {
      final value = body[key];
      if (value == null && key == 'revocation_endpoint') continue;
      final uri = Uri.tryParse(value?.toString() ?? '');
      if (uri?.scheme != 'https' || uri?.host != 'auth.openai.com') {
        throw StateError('Invalid OpenID $key');
      }
    }
    return body;
  }

  Future<_Session?> _read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return null;
    try {
      return _Session.fromJson(_json(raw));
    } on Object {
      return null;
    }
  }

  Future<void> _write(_Session s) =>
      _storage.write(key: _key, value: jsonEncode(s.toJson()));
  static Map<String, dynamic> _json(String value) =>
      jsonDecode(value) as Map<String, dynamic>;
  static String _random(int n) => base64Url
      .encode(List<int>.generate(n, (_) => Random.secure().nextInt(256)))
      .replaceAll('=', '');
}

class _Session {
  const _Session({
    required this.clientId,
    required this.subject,
    required this.email,
    required this.idToken,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.scopes,
  });
  final String clientId, subject, email, idToken, accessToken, refreshToken;
  final DateTime expiresAt;
  final List<String> scopes;
  _Session copyWith({
    String? accessToken,
    String? refreshToken,
    DateTime? expiresAt,
    List<String>? scopes,
  }) => _Session(
    clientId: clientId,
    subject: subject,
    email: email,
    idToken: idToken,
    accessToken: accessToken ?? this.accessToken,
    refreshToken: refreshToken ?? this.refreshToken,
    expiresAt: expiresAt ?? this.expiresAt,
    scopes: scopes ?? this.scopes,
  );
  Map<String, Object?> toJson() => {
    'clientId': clientId,
    'subject': subject,
    'email': email,
    'idToken': idToken,
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'expiresAt': expiresAt.toIso8601String(),
    'scopes': scopes,
  };
  factory _Session.fromJson(Map<String, dynamic> j) => _Session(
    clientId: j['clientId'],
    subject: j['subject'],
    email: j['email'],
    idToken: j['idToken'],
    accessToken: j['accessToken'],
    refreshToken: j['refreshToken'],
    expiresAt: DateTime.parse(j['expiresAt']),
    scopes: List<String>.from(j['scopes']),
  );
}

Future<String> readChatGptStream(Stream<List<int>> bytes) async {
  final text = StringBuffer();
  final data = <String>[];
  await for (final line
      in bytes
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(const Duration(seconds: 60))) {
    if (line.startsWith('data:')) {
      final value = line.substring(5).trim();
      if (value == '[DONE]') continue;
      data.add(value);
    } else if (line.isEmpty && data.isNotEmpty) {
      final event = jsonDecode(data.join('\n')) as Map<String, dynamic>;
      data.clear();
      if (event['type'] == 'response.output_text.delta') {
        text.write(event['delta'] ?? '');
      }
      if (event['type'] == 'response.failed' ||
          event['type'] == 'response.incomplete' ||
          event['type'] == 'error') {
        throw StateError('ChatGPT 응답이 완료되지 않았습니다.');
      }
      if (event['type'] == 'response.completed') {
        if (text.isEmpty) {
          for (final output
              in (event['response']?['output'] as List? ?? const [])
                  .whereType<Map>()) {
            for (final content
                in (output['content'] as List? ?? const []).whereType<Map>()) {
              if (content['type'] == 'output_text') {
                text.write(content['text'] ?? '');
              }
            }
          }
        }
        if (text.isEmpty) throw StateError('ChatGPT 응답이 비어 있습니다.');
        return text.toString().trim();
      }
    }
  }
  throw StateError('ChatGPT 스트림이 완료되기 전에 종료되었습니다.');
}
