import '../exceptions/sync_exception.dart';
import '../models/sync_job.dart';
import '../models/sync_job_status.dart';
import 'storage_provider.dart';

/// Web stub for `IsarStorageProvider`.
///
/// Isar is unsupported on web (its generated schema uses 64-bit int literals
/// that JavaScript can't represent). Importing
/// `package:offline_sync_engine/offline_sync_engine.dart` on web resolves to
/// this stub via conditional export, so the package's other APIs stay
/// compilable. Instantiating this class throws — use
/// [InMemoryStorageProvider] (or a custom web-compatible
/// [StorageProvider]) instead.
class IsarStorageProvider implements StorageProvider {
  IsarStorageProvider({
    required String directory,
    String name = 'offline_sync',
    bool inspector = false,
  }) {
    throw const StorageException(
      'IsarStorageProvider is not supported on web. Use '
      'InMemoryStorageProvider (or your own web-compatible provider).',
    );
  }

  @override
  Future<void> initialize() async => throw _unsupported();
  @override
  Future<void> dispose() async => throw _unsupported();
  @override
  Future<void> saveJob(SyncJob job) async => throw _unsupported();
  @override
  Future<SyncJob?> getJob(String id) async => throw _unsupported();
  @override
  Future<List<SyncJob>> getAllJobs() async => throw _unsupported();
  @override
  Future<List<SyncJob>> getJobsByStatus(SyncJobStatus status) async =>
      throw _unsupported();
  @override
  Future<void> updateJob(SyncJob job) async => throw _unsupported();
  @override
  Future<void> deleteJob(String id) async => throw _unsupported();
  @override
  Future<void> clear() async => throw _unsupported();

  StorageException _unsupported() =>
      const StorageException('IsarStorageProvider unsupported on web.');
}
