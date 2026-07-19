import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

/// HTTP transport tests run against real public services — no mocks:
///   * `https://jsonplaceholder.typicode.com` — JSON happy path
///   * `https://postman-echo.com/post`        — echoes form-urlencoded bodies
///   * `https://api.escuelajs.co/api/v1/files/upload` — accepts real
///     multipart uploads and returns a hosted file URL
///
/// Tests need outbound network. If a host is unreachable the suite is
/// skipped rather than failing red.
void main() {
  late Directory tempDir;
  late bool networkAvailable;

  setUpAll(() async {
    networkAvailable =
        await _reachable('https://jsonplaceholder.typicode.com/users/1') &&
            await _reachable('https://postman-echo.com/get') &&
            await _reachable('https://api.escuelajs.co/api/v1/files');
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('http_sync_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  group('baseUrl path preservation', () {
    test(
        'a base URL with a path prefix keeps it for leading-slash endpoints '
        '(regression: Uri.resolve used to drop /api/v1)', () async {
      if (!networkAvailable) return _skip();
      final client = HttpSyncClient(
        baseUrl: Uri.parse('https://api.escuelajs.co/api/v1'),
      );
      try {
        final response = await client.execute(SyncJob(
          id: 'j',
          endpoint: '/products?offset=0&limit=1',
          method: HttpMethod.get,
          payload: const {},
          createdAt: DateTime.utc(2024),
          updatedAt: DateTime.utc(2024),
        ));
        expect(response.isSuccess, isTrue,
            reason: 'GET ${response.statusCode}: ${response.error}');
        expect(response.body, isA<List>());
      } finally {
        client.close();
      }
    });
  });

  group('JSON format (default) — jsonplaceholder.typicode.com', () {
    test('POST /posts returns 201 with echoed payload', () async {
      if (!networkAvailable) return _skip();
      final client = HttpSyncClient(
        baseUrl: Uri.parse('https://jsonplaceholder.typicode.com'),
      );
      try {
        final response = await client.execute(SyncJob(
          id: 'j',
          endpoint: '/posts',
          method: HttpMethod.post,
          payload: const {'title': 'hello', 'body': 'world', 'userId': 1},
          createdAt: DateTime.utc(2024),
          updatedAt: DateTime.utc(2024),
        ));

        expect(response.isSuccess, isTrue);
        expect(response.statusCode, 201);
        final body = response.body as Map<String, dynamic>;
        expect(body['title'], 'hello');
        expect(body['body'], 'world');
      } finally {
        client.close();
      }
    });
  });

  group('formUrlEncoded format — postman-echo.com', () {
    test('server receives correctly parsed form fields', () async {
      if (!networkAvailable) return _skip();
      final client = HttpSyncClient(baseUrl: Uri.parse('https://postman-echo.com'));
      try {
        final response = await client.execute(SyncJob(
          id: 'j',
          endpoint: '/post',
          method: HttpMethod.post,
          format: SyncPayloadFormat.formUrlEncoded,
          payload: const {
            'grant_type': 'password',
            'username': 'a@b.com',
            'password': 'hunter2 / shh',
          },
          createdAt: DateTime.utc(2024),
          updatedAt: DateTime.utc(2024),
        ));

        expect(response.isSuccess, isTrue);
        final body = response.body as Map<String, dynamic>;
        // postman-echo parses x-www-form-urlencoded bodies into `form`.
        expect(body['form'], {
          'grant_type': 'password',
          'username': 'a@b.com',
          'password': 'hunter2 / shh',
        });
        // Header round-trip — confirms we set the right content-type.
        final headers = Map<String, dynamic>.from(body['headers'] as Map);
        expect(headers['content-type'],
            startsWith('application/x-www-form-urlencoded'));
      } finally {
        client.close();
      }
    });
  });

  group('multipart format — api.escuelajs.co (Platzi)', () {
    test('real file upload returns a hosted location URL', () async {
      if (!networkAvailable) return _skip();
      final file = File('${tempDir.path}/hello.txt')
        ..writeAsStringSync('Hello, multipart world!');

      final client = HttpSyncClient(
        baseUrl: Uri.parse('https://api.escuelajs.co'),
      );
      try {
        final response = await client.execute(SyncJob(
          id: 'j',
          endpoint: '/api/v1/files/upload',
          method: HttpMethod.post,
          format: SyncPayloadFormat.multipart,
          payload: {
            // Platzi's /files/upload only inspects the field named `file`.
            'file': SyncFileRef(path: file.path),
          },
          createdAt: DateTime.utc(2024),
          updatedAt: DateTime.utc(2024),
        ));

        expect(response.isSuccess, isTrue);
        final body = response.body as Map<String, dynamic>;
        expect(body['originalname'], 'hello.txt');
        expect(body['location'], startsWith('https://api.escuelajs.co'));
      } finally {
        client.close();
      }
    });

    test('missing file → failure with FailureReason.validation', () async {
      // No network needed — the file check happens before any request.
      final client = HttpSyncClient(baseUrl: Uri.parse('https://api.escuelajs.co'));
      try {
        final response = await client.execute(SyncJob(
          id: 'j',
          endpoint: '/api/v1/files/upload',
          method: HttpMethod.post,
          format: SyncPayloadFormat.multipart,
          payload: {
            'file': SyncFileRef(path: '${tempDir.path}/does-not-exist'),
          },
          createdAt: DateTime.utc(2024),
          updatedAt: DateTime.utc(2024),
        ));

        expect(response.isFailure, isTrue);
        expect(response.failureReason, FailureReason.validation);
        expect(response.error, contains('not found'));
      } finally {
        client.close();
      }
    });

    test('SHA-256 mismatch → failure with validation', () async {
      // No network needed — the hash check happens before any request.
      final file = File('${tempDir.path}/payload.txt')
        ..writeAsStringSync('original');

      final client = HttpSyncClient(baseUrl: Uri.parse('https://api.escuelajs.co'));
      try {
        final response = await client.execute(SyncJob(
          id: 'j',
          endpoint: '/api/v1/files/upload',
          method: HttpMethod.post,
          format: SyncPayloadFormat.multipart,
          payload: {
            'file': SyncFileRef(
              path: file.path,
              sha256: 'deadbeef' * 8, // intentionally wrong
            ),
          },
          createdAt: DateTime.utc(2024),
          updatedAt: DateTime.utc(2024),
        ));

        expect(response.isFailure, isTrue);
        expect(response.failureReason, FailureReason.validation);
        expect(response.error, contains('SHA-256 mismatch'));
      } finally {
        client.close();
      }
    });
  });

  group('SyncFileRef + SyncJob serialization (pure)', () {
    test('SyncFileRef in payload round-trips through toJson/fromJson', () {
      final original = SyncJob(
        id: 'j',
        endpoint: '/x',
        method: HttpMethod.post,
        format: SyncPayloadFormat.multipart,
        payload: const {
          'title': 'X',
          'doc': SyncFileRef(path: '/tmp/x.pdf', sha256: 'abc'),
        },
        createdAt: DateTime.utc(2024),
        updatedAt: DateTime.utc(2024),
      );

      final encoded = jsonEncode(original.toJson());
      final decoded =
          SyncJob.fromJson(jsonDecode(encoded) as Map<String, dynamic>);

      expect(decoded.format, SyncPayloadFormat.multipart);
      expect(
        decoded.payload['doc'],
        isA<Map>().having((m) => m['_type'], 'type', 'fileRef'),
      );
      final ref = SyncFileRef.fromMap(
          Map<String, dynamic>.from(decoded.payload['doc'] as Map));
      expect(ref.path, '/tmp/x.pdf');
      expect(ref.sha256, 'abc');
    });

    test('legacy persisted jobs (no `format` field) default to json', () {
      final legacy = {
        'id': 'old',
        'endpoint': '/x',
        'method': 'post',
        'payload': const <String, dynamic>{},
        'retryCount': 0,
        'createdAt': DateTime.utc(2024).toIso8601String(),
        'updatedAt': DateTime.utc(2024).toIso8601String(),
        'status': 'pending',
      };
      final decoded = SyncJob.fromJson(legacy);
      expect(decoded.format, SyncPayloadFormat.json);
    });
  });
}

void _skip() {
  markTestSkipped(
    'Network unreachable — these integration tests need outbound HTTPS '
    'to jsonplaceholder.typicode.com / postman-echo.com / api.escuelajs.co.',
  );
}

Future<bool> _reachable(String url) async {
  try {
    final uri = Uri.parse(url);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    final req = await client.headUrl(uri);
    final res = await req.close().timeout(const Duration(seconds: 5));
    await res.drain<void>();
    client.close();
    return res.statusCode < 500;
  } catch (_) {
    return false;
  }
}
