import 'dart:async';
import 'dart:convert';

import 'package:isar/isar.dart';

import '../exceptions/sync_exception.dart';
import '../models/failure_reason.dart';
import '../models/http_method.dart';
import '../models/sync_job.dart';
import '../models/sync_job_status.dart';
import '../models/sync_payload_format.dart';
import 'isar_sync_job.dart';
import 'storage_provider.dart';

/// Isar-backed [StorageProvider].
///
/// Production-ready persistent storage for the queue. Stores `SyncJob`
/// records as `IsarSyncJob` rows, with JSON-encoded payload / headers.
///
/// Supported platforms: Android, iOS, macOS, Windows, Linux (via
/// `isar_flutter_libs`). Web is not supported — fall back to
/// [InMemoryStorageProvider] on web.
///
/// Codegen note: this package ships the generated `isar_sync_job.g.dart`
/// already built. Consumers do NOT need to run `build_runner`.
class IsarStorageProvider implements StorageProvider {
  IsarStorageProvider({
    required this.directory,
    this.name = 'offline_sync',
    this.inspector = false,
  });

  /// Directory in which Isar creates its `<name>.isar` file. Typically
  /// `(await getApplicationDocumentsDirectory()).path`.
  final String directory;

  /// Logical database name — useful for running multiple isolated queues
  /// (e.g. per-tenant) inside the same app.
  final String name;

  /// Whether to enable the Isar Inspector web UI (debug builds only).
  final bool inspector;

  Isar? _isar;

  Isar get _db {
    final db = _isar;
    if (db == null) {
      throw const StorageException(
        'IsarStorageProvider used before initialize().',
      );
    }
    return db;
  }

  @override
  Future<void> initialize() async {
    if (_isar != null) return;
    try {
      _isar = await Isar.open(
        [IsarSyncJobSchema],
        directory: directory,
        name: name,
        inspector: inspector,
      );
    } catch (e, st) {
      throw StorageException(
        'Failed to open Isar at $directory (name="$name")',
        cause: e,
        causeStackTrace: st,
      );
    }
  }

  @override
  Future<void> dispose() async {
    final db = _isar;
    if (db == null) return;
    await db.close();
    _isar = null;
  }

  @override
  Future<void> saveJob(SyncJob job) async {
    final row = _toRow(job);
    await _db.writeTxn(() => _db.isarSyncJobs.put(row));
  }

  @override
  Future<SyncJob?> getJob(String id) async {
    final row =
        await _db.isarSyncJobs.where().jobIdEqualTo(id).findFirst();
    return row == null ? null : _toJob(row);
  }

  @override
  Future<List<SyncJob>> getAllJobs() async {
    final rows = await _db.isarSyncJobs.where().findAll();
    return rows.map(_toJob).toList(growable: false);
  }

  @override
  Future<List<SyncJob>> getJobsByStatus(SyncJobStatus status) async {
    final rows = await _db.isarSyncJobs
        .where()
        .statusEqualTo(status.name)
        .findAll();
    return rows.map(_toJob).toList(growable: false);
  }

  @override
  Future<void> updateJob(SyncJob job) async {
    final row = _toRow(job);
    // Existence check and put share one transaction so a concurrent delete
    // can't slip between them (contract: no-op when the id is absent).
    await _db.writeTxn(() async {
      final existing =
          await _db.isarSyncJobs.where().jobIdEqualTo(job.id).findFirst();
      if (existing == null) return;
      await _db.isarSyncJobs.put(row);
    });
  }

  @override
  Future<void> deleteJob(String id) async {
    await _db.writeTxn(
      () => _db.isarSyncJobs.where().jobIdEqualTo(id).deleteAll(),
    );
  }

  @override
  Future<void> clear() async {
    await _db.writeTxn(() => _db.isarSyncJobs.clear());
  }

  // ─── Mappers ─────────────────────────────────────────────────────────

  IsarSyncJob _toRow(SyncJob j) {
    // Run the payload through SyncJob.toJson's normaliser so SyncFileRef
    // values become marker-maps before jsonEncode sees them.
    final normalisedPayload = j.toJson()['payload'] as Map<String, dynamic>;
    return IsarSyncJob()
      ..jobId = j.id
      ..endpoint = j.endpoint
      ..method = j.method.name
      ..payloadJson = jsonEncode(normalisedPayload)
      ..headersJson = j.headers == null ? null : jsonEncode(j.headers)
      ..retryCount = j.retryCount
      ..createdAt = j.createdAt
      ..updatedAt = j.updatedAt
      ..status = j.status.name
      ..lastError = j.lastError
      ..failureReason = j.failureReason?.name
      ..format = j.format.name;
  }

  SyncJob _toJob(IsarSyncJob r) {
    final payload =
        Map<String, dynamic>.from(jsonDecode(r.payloadJson) as Map);
    Map<String, String>? headers;
    if (r.headersJson != null) {
      final raw = jsonDecode(r.headersJson!) as Map;
      headers = raw.map((k, v) => MapEntry(k.toString(), v.toString()));
    }
    return SyncJob(
      id: r.jobId,
      endpoint: r.endpoint,
      method: HttpMethod.fromWire(r.method),
      payload: payload,
      headers: headers,
      retryCount: r.retryCount,
      createdAt: r.createdAt,
      updatedAt: r.updatedAt,
      status: SyncJobStatus.fromName(r.status),
      lastError: r.lastError,
      failureReason:
          r.failureReason == null ? null : FailureReason.fromName(r.failureReason!),
      format: r.format == null
          ? SyncPayloadFormat.json
          : SyncPayloadFormat.fromName(r.format!),
    );
  }
}
