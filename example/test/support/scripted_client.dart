import 'package:offline_sync_engine/offline_sync_engine.dart';

/// Scripted [SyncApiClient] for engine-driven unit tests (same pattern as
/// the package's own test double). Not an HTTP mock — tests that exercise
/// HTTP itself hit real APIs per project convention.
class ScriptedClient implements SyncApiClient {
  final List<SyncJob> calls = [];
  final List<SyncResponse Function(SyncJob)> _handlers = [];
  SyncResponse Function(SyncJob)? fallback;

  void enqueue(SyncResponse response) => _handlers.add((_) => response);
  void enqueueHandler(SyncResponse Function(SyncJob) handler) =>
      _handlers.add(handler);

  @override
  Future<SyncResponse> execute(SyncJob job) async {
    calls.add(job);
    if (_handlers.isNotEmpty) return _handlers.removeAt(0)(job);
    final f = fallback;
    if (f != null) return f(job);
    return const SyncResponse.success(statusCode: 200, body: {});
  }
}
