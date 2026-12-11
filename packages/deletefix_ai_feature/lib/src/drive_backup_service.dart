import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:jose/jose.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

class GoogleDriveBackupService {
  GoogleDriveBackupService({http.Client? client, FlutterSecureStorage? storage})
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

  static final instance = GoogleDriveBackupService();
  static const _sessionKey = 'deletefix_google_drive_session_v1';
  static const _clientIdKey = 'deletefix_google_drive_client_id_v1';
  static const _issuer = 'https://accounts.google.com';
  static const _scope = 'https://www.googleapis.com/auth/drive.file';
  final http.Client _client;
  final FlutterSecureStorage _storage;
  bool _signingIn = false;

  Future<String?> get email async => (await _readSession())?.email;
  Future<String?> get clientId async =>
      (await SharedPreferences.getInstance()).getString(_clientIdKey);
  Future<bool> get isConfigured async => (await clientId)?.isNotEmpty == true;

  Future<void> connect({String? clientId}) async {
    if (_signingIn) throw StateError('Google Drive 로그인이 이미 진행 중입니다.');
    final prefs = await SharedPreferences.getInstance();
    final id = clientId?.trim().isNotEmpty == true
        ? clientId!.trim()
        : prefs.getString(_clientIdKey) ?? '';
    if (id.isEmpty) {
      throw ArgumentError('Google OAuth Desktop client ID를 입력해 주세요.');
    }
    _signingIn = true;
    HttpServer? server;
    try {
      await prefs.setString(_clientIdKey, id);

      final discoveryResponse = await _client
          .get(Uri.parse('$_issuer/.well-known/openid-configuration'))
          .timeout(const Duration(seconds: 20));
      if (discoveryResponse.statusCode != 200) {
        throw StateError('Google OAuth 설정을 가져오지 못했습니다.');
      }
      final discovery = _json(discoveryResponse.body);
      if (discovery['issuer'] != _issuer) {
        throw StateError('Google OAuth 발급자 확인에 실패했습니다.');
      }
      final authorizationEndpoint = _googleHttps(
        discovery['authorization_endpoint'],
      );
      final tokenEndpoint = _googleHttps(discovery['token_endpoint']);
      final jwksUri = _googleHttps(discovery['jwks_uri']);

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final redirect = Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: server.port,
      );
      final state = _random(32);
      final nonce = _random(32);
      final verifier = _random(64);
      final challenge = base64Url
          .encode(sha256.convert(utf8.encode(verifier)).bytes)
          .replaceAll('=', '');
      final callback = Completer<Uri>();
      final subscription = server.listen((request) async {
        final uri = request.uri;
        final accepted =
            request.method == 'GET' &&
            uri.path == '/' &&
            uri.queryParameters['state'] == state;
        request.response
          ..statusCode = accepted ? 200 : HttpStatus.badRequest
          ..headers.contentType = ContentType.html
          ..write(
            accepted
                ? '<!doctype html><meta charset="utf-8"><p>Google Drive 로그인을 확인했습니다. 탭을 닫아도 됩니다.</p>'
                : '<!doctype html><meta charset="utf-8"><p>로그인 응답을 확인하지 못했습니다.</p>',
          );
        await request.response.close();
        if (accepted && !callback.isCompleted) callback.complete(uri);
      });
      try {
        final authorization = authorizationEndpoint.replace(
          queryParameters: {
            'client_id': id,
            'redirect_uri': redirect.toString(),
            'response_type': 'code',
            'scope': 'openid email profile $_scope',
            'access_type': 'offline',
            'prompt': 'consent select_account',
            'state': state,
            'nonce': nonce,
            'code_challenge': challenge,
            'code_challenge_method': 'S256',
          },
        );
        if (!await launchUrl(
          authorization,
          mode: LaunchMode.externalApplication,
        )) {
          throw StateError('기본 브라우저를 열 수 없습니다.');
        }
        final result = await callback.future.timeout(
          const Duration(minutes: 5),
        );
        if (result.queryParameters['error'] != null ||
            result.queryParameters['state'] != state ||
            result.queryParameters['code'] == null) {
          throw StateError('Google Drive 로그인이 취소되었거나 응답 검증에 실패했습니다.');
        }
        final tokenResponse = await _client
            .post(
              tokenEndpoint,
              headers: {'content-type': 'application/x-www-form-urlencoded'},
              body: {
                'client_id': id,
                'code': result.queryParameters['code']!,
                'code_verifier': verifier,
                'grant_type': 'authorization_code',
                'redirect_uri': redirect.toString(),
              },
            )
            .timeout(const Duration(seconds: 30));
        if (tokenResponse.statusCode != 200) {
          throw HttpException(
            'Google OAuth token HTTP ${tokenResponse.statusCode}',
          );
        }
        final tokens = _json(tokenResponse.body);
        final idToken = tokens['id_token'];
        final refreshToken = tokens['refresh_token'];
        if (idToken is! String ||
            refreshToken is! String ||
            tokens['access_token'] is! String) {
          throw StateError('Google OAuth 응답에 필요한 토큰이 없습니다.');
        }
        final identity = await _verifyIdToken(idToken, id, nonce, jwksUri);
        final granted = (tokens['scope']?.toString() ?? '').split(
          RegExp(r'\s+'),
        );
        if (!granted.contains(_scope)) {
          throw StateError('Google Drive 파일 권한을 받지 못했습니다.');
        }
        await _writeSession(
          _DriveSession(
            email: identity,
            accessToken: tokens['access_token'] as String,
            refreshToken: refreshToken,
            expiresAt: DateTime.now().add(
              Duration(
                seconds: (tokens['expires_in'] as num?)?.toInt() ?? 3600,
              ),
            ),
          ),
        );
      } finally {
        await subscription.cancel();
      }
    } finally {
      await server?.close(force: true);
      _signingIn = false;
    }
  }

  Future<String> uploadBackupDirectory({
    required String directoryPath,
    required String backupName,
    void Function(int completed, int total, String relativePath)? onProgress,
  }) async {
    final root = Directory(directoryPath);
    if (!await root.exists()) throw ArgumentError('백업 폴더가 없습니다.');
    final files = await root
        .list(recursive: true, followLinks: false)
        .where((entity) => entity is File)
        .cast<File>()
        .toList();
    if (files.isEmpty) throw StateError('업로드할 백업 파일이 없습니다.');
    files.sort((a, b) => a.path.compareTo(b.path));
    final session = await _authorized();
    final folder = await _createFile(session, {
      'name': _safeName(backupName),
      'mimeType': 'application/vnd.google-apps.folder',
    });
    final folders = <String, String>{'': folder};
    final paths = <String>[];
    for (final file in files) {
      final relative = file.path.substring(root.path.length + 1);
      final segments = relative.split(Platform.pathSeparator);
      var parentPath = '';
      for (final segment in segments.take(segments.length - 1)) {
        final path = parentPath.isEmpty ? segment : '$parentPath/$segment';
        if (!folders.containsKey(path)) {
          folders[path] = await _createFile(session, {
            'name': _safeName(segment),
            'mimeType': 'application/vnd.google-apps.folder',
            'parents': [folders[parentPath]!],
          });
        }
        parentPath = path;
      }
      paths.add(relative);
    }
    for (var i = 0; i < files.length; i++) {
      final file = files[i];
      final relative = paths[i];
      final parentPath = relative.contains('/')
          ? relative.substring(0, relative.lastIndexOf('/'))
          : '';
      await _uploadFile(
        session,
        file,
        _safeName(file.uri.pathSegments.last),
        folders[parentPath]!,
      );
      onProgress?.call(i + 1, files.length, relative);
    }
    return folder;
  }

  Future<String> createFolder({required String name}) async {
    final session = await _authorized();
    return _createFile(session, {
      'name': _safeName(name),
      'mimeType': 'application/vnd.google-apps.folder',
    });
  }

  Future<String> uploadFile({
    required String filePath,
    required String parentFolderId,
  }) async {
    if (!_validId(parentFolderId)) {
      throw ArgumentError('Google Drive 폴더 ID 형식이 올바르지 않습니다.');
    }
    final file = File(filePath);
    if (await FileSystemEntity.type(filePath, followLinks: false) !=
        FileSystemEntityType.file) {
      throw ArgumentError('선택한 경로가 일반 파일이 아닙니다.');
    }
    final session = await _authorized();
    final parent = await _getFile(session, parentFolderId, 'id,mimeType');
    if (parent['mimeType'] != 'application/vnd.google-apps.folder') {
      throw ArgumentError('업로드 대상은 Google Drive 폴더여야 합니다.');
    }
    return _uploadFile(
      session,
      file,
      _safeName(file.uri.pathSegments.last),
      parentFolderId,
    );
  }

  Future<void> moveDriveFile({
    required String fileId,
    required String destinationFolderId,
  }) async {
    if (!_validId(fileId) || !_validId(destinationFolderId)) {
      throw ArgumentError('Google Drive 파일 ID 형식이 올바르지 않습니다.');
    }
    final session = await _authorized();
    final file = await _getFile(session, fileId, 'id,parents');
    final destination = await _getFile(
      session,
      destinationFolderId,
      'id,mimeType',
    );
    if (destination['mimeType'] != 'application/vnd.google-apps.folder') {
      throw ArgumentError('이동 대상은 Google Drive 폴더여야 합니다.');
    }
    final parents = (file['parents'] as List? ?? const [])
        .whereType<String>()
        .toSet();
    if (parents.contains(destinationFolderId)) return;
    final uri = _driveFileUri(fileId, {
      'addParents': destinationFolderId,
      if (parents.isNotEmpty) 'removeParents': parents.join(','),
      'fields': 'id,parents',
    });
    final moved = await _client
        .patch(
          uri,
          headers: {
            'authorization': 'Bearer ${session.accessToken}',
            'content-type': 'application/json',
          },
          body: jsonEncode({}),
        )
        .timeout(const Duration(seconds: 30));
    if (moved.statusCode != 200 || _json(moved.body)['id'] != fileId) {
      throw HttpException('Google Drive move HTTP ${moved.statusCode}');
    }
    final readback = await _getFile(session, fileId, 'id,parents');
    final savedParents = (readback['parents'] as List? ?? const [])
        .whereType<String>()
        .toSet();
    if (!savedParents.contains(destinationFolderId) ||
        parents.any(savedParents.contains)) {
      throw StateError('Google Drive 이동 후 parent readback이 일치하지 않습니다.');
    }
  }

  Future<void> disconnect() async {
    final session = await _readSession();
    if (session != null) {
      try {
        await _client
            .post(
              Uri.https('oauth2.googleapis.com', '/revoke'),
              headers: {'content-type': 'application/x-www-form-urlencoded'},
              body: {'token': session.refreshToken},
            )
            .timeout(const Duration(seconds: 10));
      } on Object {
        // Local credentials are removed even when Google's revocation service is unavailable.
      }
    }
    await _storage.delete(key: _sessionKey);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_clientIdKey);
  }

  Future<String> _createFile(
    _DriveSession session,
    Map<String, Object> metadata,
  ) async {
    final response = await _client
        .post(
          Uri.https('www.googleapis.com', '/drive/v3/files', {'fields': 'id'}),
          headers: {
            'authorization': 'Bearer ${session.accessToken}',
            'content-type': 'application/json',
          },
          body: jsonEncode(metadata),
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200 && response.statusCode != 201) {
      throw HttpException('Google Drive create HTTP ${response.statusCode}');
    }
    final id = _json(response.body)['id'];
    if (id is! String || id.isEmpty) throw StateError('Drive ID가 없습니다.');
    return id;
  }

  Future<Map<String, dynamic>> _getFile(
    _DriveSession session,
    String id,
    String fields,
  ) async {
    final response = await _client
        .get(
          _driveFileUri(id, {'fields': fields}),
          headers: {'authorization': 'Bearer ${session.accessToken}'},
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw HttpException('Google Drive readback HTTP ${response.statusCode}');
    }
    final result = _json(response.body);
    if (result['id'] != id) {
      throw StateError('Google Drive readback 파일 ID가 일치하지 않습니다.');
    }
    return result;
  }

  Future<String> _uploadFile(
    _DriveSession session,
    File file,
    String name,
    String parent,
  ) async {
    final length = await file.length();
    final localChecksum = await md5.bind(file.openRead()).first;
    final initiation = await _client
        .post(
          Uri.https('www.googleapis.com', '/upload/drive/v3/files', {
            'uploadType': 'resumable',
            'fields': 'id,name,size,mimeType,md5Checksum',
          }),
          headers: {
            'authorization': 'Bearer ${session.accessToken}',
            'content-type': 'application/json; charset=UTF-8',
            'x-upload-content-type': 'application/octet-stream',
            'x-upload-content-length': '$length',
          },
          body: jsonEncode({
            'name': name,
            'parents': [parent],
          }),
        )
        .timeout(const Duration(seconds: 30));
    final location = initiation.headers['location'];
    final uploadUri = Uri.tryParse(location ?? '');
    if (initiation.statusCode != 200 ||
        uploadUri?.scheme != 'https' ||
        uploadUri?.host != 'www.googleapis.com') {
      throw StateError('Google Drive 업로드 세션을 만들지 못했습니다.');
    }
    // shortcut: a failed file transfer restarts that file from byte zero; add persisted chunk checkpoints only if real backups exceed stable connection limits.
    final request = http.StreamedRequest('PUT', uploadUri!)
      ..headers.addAll({
        'authorization': 'Bearer ${session.accessToken}',
        'content-type': 'application/octet-stream',
        'content-length': '$length',
        'content-range': length == 0
            ? 'bytes */0'
            : 'bytes 0-${length - 1}/$length',
      })
      ..contentLength = length;
    final responseFuture = _client
        .send(request)
        .timeout(const Duration(minutes: 30));
    await request.sink.addStream(file.openRead());
    await request.sink.close();
    final response = await responseFuture;
    if (response.statusCode != 200 && response.statusCode != 201) {
      await response.stream.drain<void>();
      throw HttpException('Google Drive upload HTTP ${response.statusCode}');
    }
    final uploaded = _json(await response.stream.bytesToString());
    final uploadedId = uploaded['id'];
    if (uploadedId is! String || uploadedId.isEmpty) {
      throw StateError('Google Drive가 업로드 파일 ID를 반환하지 않았습니다.');
    }
    final readback = await _client
        .get(
          Uri.https('www.googleapis.com', '/drive/v3/files/$uploadedId', {
            'fields': 'id,size,name,mimeType,md5Checksum',
          }),
          headers: {'authorization': 'Bearer ${session.accessToken}'},
        )
        .timeout(const Duration(seconds: 30));
    if (readback.statusCode != 200) {
      throw HttpException('Google Drive readback HTTP ${readback.statusCode}');
    }
    final saved = _json(readback.body);
    if (saved['id'] != uploadedId ||
        int.tryParse('${saved['size']}') != length) {
      throw StateError('Google Drive 저장 파일의 서버 readback이 일치하지 않습니다.');
    }
    if (saved['md5Checksum'] != localChecksum.toString()) {
      throw StateError('Google Drive 파일 내용의 서버 checksum이 일치하지 않습니다.');
    }
    return uploadedId;
  }

  Future<_DriveSession> _authorized() async {
    final session = await _readSession();
    if (session == null) throw StateError('Google Drive 계정을 먼저 연결해 주세요.');
    if (session.expiresAt.isAfter(
      DateTime.now().add(const Duration(minutes: 1)),
    )) {
      return session;
    }
    final prefs = await SharedPreferences.getInstance();
    final clientId = prefs.getString(_clientIdKey);
    if (clientId == null) {
      throw StateError('Google OAuth 설정이 없습니다.');
    }
    final response = await _client
        .post(
          Uri.https('oauth2.googleapis.com', '/token'),
          headers: {'content-type': 'application/x-www-form-urlencoded'},
          body: {
            'client_id': clientId,
            'refresh_token': session.refreshToken,
            'grant_type': 'refresh_token',
          },
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw HttpException('Google OAuth refresh HTTP ${response.statusCode}');
    }
    final tokens = _json(response.body);
    final refreshed = _DriveSession(
      email: session.email,
      accessToken: tokens['access_token'] as String,
      refreshToken: tokens['refresh_token'] as String? ?? session.refreshToken,
      expiresAt: DateTime.now().add(
        Duration(seconds: (tokens['expires_in'] as num?)?.toInt() ?? 3600),
      ),
    );
    await _writeSession(refreshed);
    return refreshed;
  }

  Future<String> _verifyIdToken(
    String token,
    String clientId,
    String nonce,
    Uri jwksUri,
  ) async {
    final parts = token.split('.');
    if (parts.length != 3) {
      throw const FormatException('Invalid Google ID token');
    }
    final header = _json(
      utf8.decode(base64Url.decode(base64Url.normalize(parts.first))),
    );
    if (header['alg'] != 'RS256' || header['kid'] is! String) {
      throw const FormatException('Invalid ID token header');
    }
    final response = await _client
        .get(jwksUri)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw StateError('Google signing keys unavailable');
    }
    final keys = (_json(response.body)['keys'] as List? ?? const [])
        .whereType<Map>();
    final jwk = keys
        .where(
          (key) =>
              key['kid'] == header['kid'] &&
              key['kty'] == 'RSA' &&
              key['use'] == 'sig',
        )
        .firstOrNull;
    if (jwk == null) throw StateError('Google signing key missing');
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
    if (![
          'https://accounts.google.com',
          'accounts.google.com',
        ].contains(claims.issuer?.toString()) ||
        !audiences.contains(clientId) ||
        claims['nonce'] != nonce ||
        (claims['azp'] != null && claims['azp'] != clientId) ||
        claims.subject == null ||
        claims.expiry == null ||
        claims.expiry!.isBefore(DateTime.now()) ||
        (claims.notBefore?.isAfter(DateTime.now()) ?? false) ||
        (claims['email_verified'] != true)) {
      throw StateError('Google ID token claim validation failed');
    }
    final email = claims['email']?.toString();
    if (email == null || email.isEmpty) {
      throw StateError('Google account email is missing');
    }
    return email;
  }

  Future<_DriveSession?> _readSession() async {
    final raw = await _storage.read(key: _sessionKey);
    if (raw == null) return null;
    try {
      return _DriveSession.fromJson(_json(raw));
    } on Object {
      return null;
    }
  }

  Future<void> _writeSession(_DriveSession session) =>
      _storage.write(key: _sessionKey, value: jsonEncode(session.toJson()));

  static Uri _googleHttps(Object? raw) {
    final uri = Uri.tryParse(raw?.toString() ?? '');
    if (uri?.scheme != 'https' ||
        !{
          'accounts.google.com',
          'oauth2.googleapis.com',
          'www.googleapis.com',
        }.contains(uri?.host)) {
      throw StateError('Unexpected Google OAuth endpoint');
    }
    return uri!;
  }

  static String _random(int length) => base64Url
      .encode(List<int>.generate(length, (_) => Random.secure().nextInt(256)))
      .replaceAll('=', '');
  static String _safeName(String name) =>
      name.replaceAll(RegExp(r'[/\\\x00-\x1f]'), '_').trim().isEmpty
      ? 'backup'
      : name.replaceAll(RegExp(r'[/\\\x00-\x1f]'), '_').trim();
  static bool _validId(String id) => RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(id);
  static Uri _driveFileUri(String id, Map<String, String> query) =>
      Uri.https('www.googleapis.com', '/drive/v3/files/$id', query);
  static Map<String, dynamic> _json(String body) =>
      Map<String, dynamic>.from(jsonDecode(body) as Map);
}

class _DriveSession {
  const _DriveSession({
    required this.email,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  final String email, accessToken, refreshToken;
  final DateTime expiresAt;

  Map<String, Object> toJson() => {
    'email': email,
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'expiresAt': expiresAt.toIso8601String(),
  };

  factory _DriveSession.fromJson(Map<String, dynamic> json) => _DriveSession(
    email: json['email'] as String,
    accessToken: json['accessToken'] as String,
    refreshToken: json['refreshToken'] as String,
    expiresAt: DateTime.parse(json['expiresAt'] as String),
  );
}
