import 'package:offline_sync_engine/offline_sync_engine.dart';

import '../../shared/lab_settings.dart';
import 'token_store.dart';

/// Custom [SyncApiClient] demonstrating two production patterns:
///
///  1. **Execute-time auth injection** — the Bearer token is added when the
///     request actually goes out, never at enqueue time. Queued jobs on disk
///     carry no credentials, and a job replayed hours later automatically
///     uses the freshest token (see the package README's Security section).
///  2. **Transport decoration** — wrapping the bundled [HttpSyncClient]
///     without re-implementing any encoding (JSON / form / multipart).
///
/// Also injects the Lab's simulated flakiness ahead of the real network.
class AuthedApiClient implements SyncApiClient {
  AuthedApiClient({
    required HttpSyncClient inner,
    required this.tokens,
    required LabSettings lab,
  })  : _inner = inner,
        _flaky = FlakyClientDecorator(lab);

  final HttpSyncClient _inner;
  final TokenStore tokens;
  final FlakyClientDecorator _flaky;

  bool _isPlatzi(String endpoint) =>
      !endpoint.startsWith('http') || endpoint.contains('api.escuelajs.co');

  @override
  Future<SyncResponse> execute(SyncJob job) {
    final simulated = _flaky.maybeFail();
    if (simulated != null) return Future.value(simulated);

    final token = tokens.accessToken;
    if (token != null && _isPlatzi(job.endpoint)) {
      job = job.copyWith(headers: {
        ...?job.headers,
        'Authorization': 'Bearer $token',
      });
    }
    return _inner.execute(job);
  }
}