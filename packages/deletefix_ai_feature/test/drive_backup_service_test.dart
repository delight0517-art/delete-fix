import 'dart:convert';
import 'dart:io';

import 'package:deletefix_ai_feature/deletefix_ai_feature.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('uploads the selected backup tree into a new Drive folder', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'deletefix_google_drive_session_v1': jsonEncode({
        'email': 'owner@example.invalid',
        'accessToken': 'drive-access',
        'refreshToken': 'drive-refresh',
        'expiresAt': DateTime.now()
            .add(const Duration(hours: 1))
            .toIso8601String(),
      }),
    });
    final temp = await Directory.systemTemp.createTemp('deletefix-drive-test-');
    try {
      await Directory('${temp.path}/Documents/nested').create(recursive: true);
      await File(
        '${temp.path}/Documents/nested/data.db',
      ).writeAsString('private backup bytes');
      final requests = <http.BaseRequest>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/drive/v3/files') {
          final body = jsonDecode(request.body) as Map;
          expect(request.headers['authorization'], 'Bearer drive-access');
          expect(body['mimeType'], 'application/vnd.google-apps.folder');
          return http.Response(jsonEncode({'id': 'new-folder'}), 200);
        }
        if (request.url.path == '/upload/drive/v3/files') {
          expect(
            request.headers['x-upload-content-type'],
            'application/octet-stream',
          );
          return http.Response(
            '',
            200,
            headers: {'location': 'https://www.googleapis.com/upload/session'},
          );
        }
        if (request.url.path == '/upload/session') {
          expect(request.headers['content-range'], 'bytes 0-19/20');
          return http.Response(jsonEncode({'id': 'uploaded-1'}), 201);
        }
        if (request.url.path == '/drive/v3/files/uploaded-1') {
          expect(request.headers['authorization'], 'Bearer drive-access');
          return http.Response(
            jsonEncode({
              'id': 'uploaded-1',
              'size': '20',
              'name': 'data.db',
              'md5Checksum': md5
                  .convert(utf8.encode('private backup bytes'))
                  .toString(),
            }),
            200,
          );
        }
        fail('Unexpected Drive request: ${request.method} ${request.url}');
      });
      final service = GoogleDriveBackupService(client: client);
      final uploaded = <String>[];
      final folderId = await service.uploadBackupDirectory(
        directoryPath: temp.path,
        backupName: 'iPhone backup',
        onProgress: (done, total, path) => uploaded.add('$done/$total:$path'),
      );
      expect(folderId, 'new-folder');
      expect(uploaded, ['1/1:Documents/nested/data.db']);
      expect(
        requests.where((request) => request.method == 'PUT'),
        hasLength(1),
      );
      expect(
        requests.where((request) => request.method == 'GET'),
        hasLength(1),
      );
    } finally {
      await temp.delete(recursive: true);
    }
  });

  test(
    'refuses upload without a connected account and makes no network call',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      var requests = 0;
      final service = GoogleDriveBackupService(
        client: MockClient((_) async {
          requests++;
          return http.Response('{}', 200);
        }),
      );
      final temp = await Directory.systemTemp.createTemp(
        'deletefix-drive-test-',
      );
      try {
        await File('${temp.path}/data.db').writeAsString('backup');
        await expectLater(
          service.uploadBackupDirectory(
            directoryPath: temp.path,
            backupName: 'iPhone backup',
          ),
          throwsStateError,
        );
        expect(requests, 0);
      } finally {
        await temp.delete(recursive: true);
      }
    },
  );

  test(
    'creates a Drive folder, uploads one file, then moves it with readback',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({
        'deletefix_google_drive_session_v1': jsonEncode({
          'email': 'owner@example.invalid',
          'accessToken': 'drive-access',
          'refreshToken': 'drive-refresh',
          'expiresAt': DateTime.now()
              .add(const Duration(hours: 1))
              .toIso8601String(),
        }),
      });
      final temp = await Directory.systemTemp.createTemp(
        'deletefix-drive-test-',
      );
      try {
        const bytes = 'small backup';
        final file = File('${temp.path}/note.txt');
        await file.writeAsString(bytes);
        var sourceParentReads = 0;
        final client = MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.path == '/drive/v3/files') {
            final body = jsonDecode(request.body) as Map;
            final id = body['name'] == 'staging'
                ? 'staging-folder'
                : 'destination-folder';
            return http.Response(jsonEncode({'id': id}), 200);
          }
          if (request.method == 'GET' &&
              request.url.path == '/drive/v3/files/staging-folder') {
            return http.Response(
              jsonEncode({
                'id': 'staging-folder',
                'mimeType': 'application/vnd.google-apps.folder',
              }),
              200,
            );
          }
          if (request.method == 'POST' &&
              request.url.path == '/upload/drive/v3/files') {
            return http.Response(
              '',
              200,
              headers: {
                'location': 'https://www.googleapis.com/upload/session',
              },
            );
          }
          if (request.method == 'PUT' &&
              request.url.path == '/upload/session') {
            return http.Response(jsonEncode({'id': 'uploaded-file'}), 201);
          }
          if (request.method == 'GET' &&
              request.url.path == '/drive/v3/files/uploaded-file') {
            if (request.url.queryParameters['fields'] ==
                'id,size,name,mimeType,md5Checksum') {
              return http.Response(
                jsonEncode({
                  'id': 'uploaded-file',
                  'size': '${bytes.length}',
                  'md5Checksum': md5.convert(utf8.encode(bytes)).toString(),
                }),
                200,
              );
            }
            sourceParentReads++;
            return http.Response(
              jsonEncode({
                'id': 'uploaded-file',
                'parents': sourceParentReads == 1
                    ? ['staging-folder']
                    : ['destination-folder'],
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path == '/drive/v3/files/destination-folder') {
            return http.Response(
              jsonEncode({
                'id': 'destination-folder',
                'mimeType': 'application/vnd.google-apps.folder',
              }),
              200,
            );
          }
          if (request.method == 'PATCH' &&
              request.url.path == '/drive/v3/files/uploaded-file') {
            expect(
              request.url.queryParameters['addParents'],
              'destination-folder',
            );
            expect(
              request.url.queryParameters['removeParents'],
              'staging-folder',
            );
            expect(request.headers['authorization'], 'Bearer drive-access');
            return http.Response(jsonEncode({'id': 'uploaded-file'}), 200);
          }
          fail('Unexpected Drive request: ${request.method} ${request.url}');
        });
        final service = GoogleDriveBackupService(client: client);
        final staging = await service.createFolder(name: 'staging');
        expect(staging, 'staging-folder');
        final uploaded = await service.uploadFile(
          filePath: file.path,
          parentFolderId: staging,
        );
        expect(uploaded, 'uploaded-file');
        final destination = await service.createFolder(name: 'destination');
        expect(destination, 'destination-folder');
        await service.moveDriveFile(
          fileId: uploaded,
          destinationFolderId: destination,
        );
        expect(sourceParentReads, 2);
      } finally {
        await temp.delete(recursive: true);
      }
    },
  );

  test('rejects a resumable upload URL outside the Google API host', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'deletefix_google_drive_session_v1': jsonEncode({
        'email': 'owner@example.invalid',
        'accessToken': 'drive-access',
        'refreshToken': 'drive-refresh',
        'expiresAt': DateTime.now()
            .add(const Duration(hours: 1))
            .toIso8601String(),
      }),
    });
    final temp = await Directory.systemTemp.createTemp('deletefix-drive-test-');
    try {
      await File('${temp.path}/data.db').writeAsString('backup');
      var requests = 0;
      final service = GoogleDriveBackupService(
        client: MockClient((request) async {
          requests++;
          if (request.url.path == '/drive/v3/files') {
            return http.Response(jsonEncode({'id': 'folder'}), 200);
          }
          if (request.url.path == '/upload/drive/v3/files') {
            return http.Response(
              '',
              200,
              headers: {'location': 'https://attacker.example/session'},
            );
          }
          fail('An untrusted upload URI must never be used.');
        }),
      );
      await expectLater(
        service.uploadBackupDirectory(
          directoryPath: temp.path,
          backupName: 'iPhone backup',
        ),
        throwsStateError,
      );
      expect(requests, 2);
    } finally {
      await temp.delete(recursive: true);
    }
  });
}
