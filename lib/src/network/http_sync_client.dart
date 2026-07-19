import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show MediaType;

import '../models/failure_reason.dart';
import '../models/http_method.dart';
import '../models/sync_file_ref.dart';
import '../models/sync_job.dart';
import '../models/sync_payload_format.dart';
import '../models/sync_response.dart';
import 'sync_api_client.dart';

/// Default [SyncApiClient] using `package:http`.
///
/// Encodes the request body according to `SyncJob.format`:
///
///   * `json` (default) — `application/json; charset=utf-8`, `jsonEncode(payload)`
///   * `formUrlEncoded` — `application/x-www-form-urlencoded`, percent-encoded
///   * `multipart`      — `multipart/form-data`; text fields + file parts.
///                        Files are referenced by [SyncFileRef] and streamed
///                        from disk at execute time (no whole-file-in-RAM).
///
/// HTTP semantics applied:
///   * 2xx                → [SyncResponse.success]
///   * 409                → [SyncResponse.conflict]
///   * everything else    → [SyncResponse.failure] with [FailureReason] from
///                          the status code
///   * timeout / socket   → [SyncResponse.failure] (timeout / noConnection)
class HttpSyncClient implements SyncApiClient {
  HttpSyncClient({
    required this.baseUrl,
    Map<String, String>? defaultHeaders,
    this.timeout = const Duration(seconds: 30),
    http.Client? client,
  })  : defaultHeaders = defaultHeaders ?? const {},
        _client = client ?? http.Client();

  final Uri baseUrl;
  final Map<String, String> defaultHeaders;
  final Duration timeout;
  final http.Client _client;

  void close() => _client.close();

  /// Joins [baseUrl] and [endpoint] by simple concatenation (Dio-style):
  /// `base https://h/api/v1` + `/users` → `https://h/api/v1/users`.
  ///
  /// Deliberately NOT `Uri.resolve`, whose RFC 3986 semantics make a
  /// leading-slash endpoint REPLACE the base's path — silently dropping
  /// `/api/v1` prefixes. Absolute `http(s)://` endpoints bypass the base.
  Uri _resolve(String endpoint) {
    if (endpoint.startsWith('http://') || endpoint.startsWith('https://')) {
      return Uri.parse(endpoint);
    }
    var base = baseUrl.toString();
    if (base.endsWith('/')) base = base.substring(0, base.length - 1);
    final path = endpoint.startsWith('/') ? endpoint : '/$endpoint';
    return Uri.parse('$base$path');
  }

  Map<String, String> _mergeHeaders(
    Map<String, String>? jobHeaders, {
    required String defaultContentType,
  }) {
    final merged = <String, String>{
      'content-type': defaultContentType,
      ...defaultHeaders,
    };
    if (jobHeaders != null) merged.addAll(jobHeaders);
    return merged;
  }

  @override
  Future<SyncResponse> execute(SyncJob job) async {
    try {
      switch (job.format) {
        case SyncPayloadFormat.json:
          return await _executeBodyRequest(job, _BodyEncoding.json);
        case SyncPayloadFormat.formUrlEncoded:
          return await _executeBodyRequest(job, _BodyEncoding.form);
        case SyncPayloadFormat.multipart:
          return await _executeMultipart(job);
      }
    } on TimeoutException catch (e) {
      return SyncResponse.failure(
        error: 'Request timed out: $e',
        failureReason: FailureReason.timeout,
      );
    } on _MultipartPrepareException catch (e) {
      // File missing / hash mismatch — non-retryable, classify as validation
      // so the engine doesn't burn the retry budget waiting for the file to
      // come back.
      return SyncResponse.failure(
        error: e.message,
        failureReason: FailureReason.validation,
      );
    } catch (e) {
      return SyncResponse.failure(
        error: e.toString(),
        failureReason: FailureReason.noConnection,
      );
    }
  }

  // ─── JSON / form bodies ────────────────────────────────────────────────

  Future<SyncResponse> _executeBodyRequest(
    SyncJob job,
    _BodyEncoding encoding,
  ) async {
    final uri = _resolve(job.endpoint);
    final headers = _mergeHeaders(
      job.headers,
      defaultContentType: encoding.contentType,
    );
    final body = job.method == HttpMethod.get ? null : encoding.encode(job.payload);

    final response = await _sendBodyRequest(uri, headers, body, job.method);
    return _toResponse(response);
  }

  Future<http.Response> _sendBodyRequest(
    Uri uri,
    Map<String, String> headers,
    Object? body,
    HttpMethod method,
  ) {
    switch (method) {
      case HttpMethod.get:
        return _client.get(uri, headers: headers).timeout(timeout);
      case HttpMethod.post:
        return _client.post(uri, headers: headers, body: body).timeout(timeout);
      case HttpMethod.put:
        return _client.put(uri, headers: headers, body: body).timeout(timeout);
      case HttpMethod.patch:
        return _client.patch(uri, headers: headers, body: body).timeout(timeout);
      case HttpMethod.delete:
        return _client.delete(uri, headers: headers, body: body).timeout(timeout);
    }
  }

  // ─── Multipart ─────────────────────────────────────────────────────────

  Future<SyncResponse> _executeMultipart(SyncJob job) async {
    final uri = _resolve(job.endpoint);
    final request = http.MultipartRequest(job.method.wireName, uri);

    // Don't set content-type ourselves — http.MultipartRequest computes the
    // correct `multipart/form-data; boundary=...` value automatically.
    final mergedHeaders = <String, String>{...defaultHeaders};
    if (job.headers != null) mergedHeaders.addAll(job.headers!);
    // Strip any user-supplied content-type so the boundary stays correct.
    mergedHeaders.removeWhere((k, _) => k.toLowerCase() == 'content-type');
    request.headers.addAll(mergedHeaders);

    for (final entry in job.payload.entries) {
      final value = entry.value;
      if (SyncFileRef.isSerialised(value)) {
        await _addFilePart(
          request,
          entry.key,
          SyncFileRef.fromMap(Map<String, dynamic>.from(value as Map)),
        );
      } else if (value is SyncFileRef) {
        await _addFilePart(request, entry.key, value);
      } else {
        request.fields[entry.key] = value?.toString() ?? '';
      }
    }

    final streamed = await _client.send(request).timeout(timeout);
    final response = await http.Response.fromStream(streamed);
    return _toResponse(response);
  }

  Future<void> _addFilePart(
    http.MultipartRequest request,
    String field,
    SyncFileRef ref,
  ) async {
    final file = File(ref.path);
    if (!await file.exists()) {
      throw _MultipartPrepareException(
        'Multipart file not found: ${ref.path}',
      );
    }

    if (ref.sha256 != null) {
      final bytes = await file.readAsBytes();
      final actual = sha256.convert(bytes).toString();
      if (actual != ref.sha256) {
        throw _MultipartPrepareException(
          'SHA-256 mismatch for ${ref.path} '
          '(expected ${ref.sha256}, got $actual)',
        );
      }
      request.files.add(http.MultipartFile.fromBytes(
        field,
        bytes,
        filename: ref.filename ?? _basename(ref.path),
        contentType:
            ref.contentType == null ? null : MediaType.parse(ref.contentType!),
      ));
      return;
    }

    // Stream from disk — avoids loading the entire file into RAM.
    final length = await file.length();
    request.files.add(http.MultipartFile(
      field,
      file.openRead().transform(_chunkTransformer),
      length,
      filename: ref.filename ?? _basename(ref.path),
      contentType:
          ref.contentType == null ? null : MediaType.parse(ref.contentType!),
    ));
  }

  StreamTransformer<List<int>, List<int>> get _chunkTransformer =>
      StreamTransformer.fromHandlers(
        handleData: (data, sink) {
          sink.add(data is Uint8List ? data : Uint8List.fromList(data));
        },
      );

  String _basename(String path) {
    final i = path.lastIndexOf(RegExp(r'[\\/]'));
    return i < 0 ? path : path.substring(i + 1);
  }

  // ─── Response classification ───────────────────────────────────────────

  SyncResponse _toResponse(http.Response response) {
    final code = response.statusCode;
    final parsed = _tryDecodeJson(response.body);

    if (code >= 200 && code < 300) {
      return SyncResponse.success(
          statusCode: code, body: parsed ?? response.body);
    }
    if (code == 409) {
      return SyncResponse.conflict(
        statusCode: code,
        body: parsed ?? response.body,
        serverState: parsed is Map<String, dynamic> ? parsed : null,
        error: 'Conflict (HTTP $code)',
      );
    }
    return SyncResponse.failure(
      error: 'HTTP $code: ${response.reasonPhrase ?? response.body}',
      statusCode: code,
      body: parsed ?? response.body,
      failureReason: FailureReason.fromStatusCode(code),
    );
  }

  Object? _tryDecodeJson(String body) {
    if (body.isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }
}

/// Strategy for encoding a JSON / form body.
class _BodyEncoding {
  const _BodyEncoding._(this.contentType, this.encode);
  final String contentType;
  final String Function(Map<String, dynamic> payload) encode;

  static const json = _BodyEncoding._(
    'application/json; charset=utf-8',
    jsonEncode,
  );
  static final form = _BodyEncoding._(
    'application/x-www-form-urlencoded; charset=utf-8',
    (payload) => payload.entries
        .map((e) =>
            '${Uri.encodeQueryComponent(e.key)}='
            '${Uri.encodeQueryComponent(e.value?.toString() ?? '')}')
        .join('&'),
  );
}

class _MultipartPrepareException implements Exception {
  _MultipartPrepareException(this.message);
  final String message;
}
