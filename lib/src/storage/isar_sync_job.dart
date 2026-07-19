import 'package:isar/isar.dart';

part 'isar_sync_job.g.dart';

/// Isar storage row for a [SyncJob].
///
/// This class is package-internal. `SyncJob` (the public model) is mapped to
/// and from `IsarSyncJob` by [IsarStorageProvider] so consumers never see
/// Isar types.
///
/// Design notes:
/// * `payload` and `headers` are JSON-encoded strings because Isar does not
///   natively support `Map<String, dynamic>`.
/// * Enums are stored as their `.name` (String) rather than int indexes so
///   the schema is forward-compatible across enum additions.
/// * `jobId` is the public UUID; the Isar primary key is derived from it
///   via `Isar.fastHash(...)`.
/// FNV-1a 64-bit hash. Used to derive a stable Isar primary key from the
/// public string UUID. Collision probability is negligible for any
/// realistic queue size (<10⁹ rows).
int _fastHash(String s) {
  var hash = 0xcbf29ce484222325;
  for (var i = 0; i < s.length; i++) {
    final codeUnit = s.codeUnitAt(i);
    hash ^= codeUnit;
    hash *= 0x100000001b3;
  }
  return hash;
}

@collection
class IsarSyncJob {
  /// Isar primary key — a 64-bit hash of [jobId] for O(1) lookups by UUID.
  Id get id => _fastHash(jobId);

  /// Public, stable UUID — what callers see as `SyncJob.id`.
  @Index(unique: true, replace: true)
  late String jobId;

  late String endpoint;

  /// `HttpMethod.name` (e.g. `"post"`).
  late String method;

  /// `jsonEncode(SyncJob.payload)`.
  late String payloadJson;

  /// `jsonEncode(SyncJob.headers)` — null when no headers were provided.
  String? headersJson;

  late int retryCount;
  late DateTime createdAt;
  late DateTime updatedAt;

  /// `SyncJobStatus.name`. Indexed so `getJobsByStatus` is O(log N).
  @Index()
  late String status;

  String? lastError;

  /// `FailureReason.name` — null when the job has never failed.
  String? failureReason;

  /// `SyncPayloadFormat.name`. Defaults to `"json"` for backwards-compat
  /// with rows written before this field existed (Isar returns null for
  /// missing fields on older rows; the mapper coerces null → json).
  String? format;
}
