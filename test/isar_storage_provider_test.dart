import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

void main() {
  // Isar's native library isn't on the dart-test isolate by default —
  // download it once for the suite. Skipped automatically when the binary
  // is already cached locally.
  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
  });

  late Directory tempDir;
  late IsarStorageProvider provider;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('isar_sync_test_');
    provider = IsarStorageProvider(directory: tempDir.path);
    await provider.initialize();
  });

  tearDown(() async {
    await provider.dispose();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  SyncJob job({
    String id = 'j1',
    SyncJobStatus status = SyncJobStatus.pending,
    int retryCount = 0,
    FailureReason? reason,
    Map<String, dynamic>? payload,
    Map<String, String>? headers,
  }) =>
      SyncJob(
        id: id,
        endpoint: '/orders',
        method: HttpMethod.post,
        payload: payload ?? const {'qty': 3},
        headers: headers,
        createdAt: DateTime.utc(2024),
        updatedAt: DateTime.utc(2024),
        retryCount: retryCount,
        status: status,
        failureReason: reason,
      );

  test('saveJob → getJob round-trips every field', () async {
    final original = job(
      headers: const {'authorization': 'Bearer x'},
      payload: const {'qty': 7, 'nested': {'k': 'v'}},
      status: SyncJobStatus.failed,
      retryCount: 3,
      reason: FailureReason.serverError,
    ).copyWith(lastError: 'boom');

    await provider.saveJob(original);
    final reloaded = await provider.getJob(original.id);

    expect(reloaded, isNotNull);
    expect(reloaded!.id, original.id);
    expect(reloaded.endpoint, original.endpoint);
    expect(reloaded.method, original.method);
    expect(reloaded.payload, original.payload);
    expect(reloaded.headers, original.headers);
    expect(reloaded.retryCount, original.retryCount);
    expect(reloaded.status, original.status);
    expect(reloaded.failureReason, original.failureReason);
    expect(reloaded.lastError, original.lastError);
  });

  test('getAllJobs returns every saved job', () async {
    await provider.saveJob(job(id: 'a'));
    await provider.saveJob(job(id: 'b'));
    await provider.saveJob(job(id: 'c'));

    final all = await provider.getAllJobs();
    expect(all.map((j) => j.id).toSet(), {'a', 'b', 'c'});
  });

  test('getJobsByStatus filters by indexed status field', () async {
    await provider.saveJob(job(id: 'p1', status: SyncJobStatus.pending));
    await provider.saveJob(job(id: 'p2', status: SyncJobStatus.pending));
    await provider.saveJob(job(id: 'f1', status: SyncJobStatus.failed));

    final pending = await provider.getJobsByStatus(SyncJobStatus.pending);
    expect(pending.map((j) => j.id).toSet(), {'p1', 'p2'});

    final failed = await provider.getJobsByStatus(SyncJobStatus.failed);
    expect(failed.map((j) => j.id), ['f1']);
  });

  test('updateJob replaces the row in place', () async {
    await provider.saveJob(job(id: 'x'));
    await provider.updateJob(
      job(id: 'x', status: SyncJobStatus.completed, retryCount: 2),
    );

    final reloaded = await provider.getJob('x');
    expect(reloaded!.status, SyncJobStatus.completed);
    expect(reloaded.retryCount, 2);
  });

  test('updateJob is a no-op when the id is absent', () async {
    await provider.updateJob(job(id: 'never-saved'));
    expect(await provider.getJob('never-saved'), isNull);
  });

  test('deleteJob removes the row', () async {
    await provider.saveJob(job(id: 'doomed'));
    await provider.deleteJob('doomed');
    expect(await provider.getJob('doomed'), isNull);
  });

  test('clear wipes every row', () async {
    for (var i = 0; i < 5; i++) {
      await provider.saveJob(job(id: 'j$i'));
    }
    await provider.clear();
    expect(await provider.getAllJobs(), isEmpty);
  });

  test('data persists across provider instances (cold start)', () async {
    await provider.saveJob(job(id: 'persisted', retryCount: 4));
    await provider.dispose();

    final reopened = IsarStorageProvider(directory: tempDir.path);
    await reopened.initialize();
    final reloaded = await reopened.getJob('persisted');
    expect(reloaded, isNotNull);
    expect(reloaded!.retryCount, 4);
    await reopened.dispose();
  });

  test('throws StorageException when used before initialize', () async {
    final fresh = IsarStorageProvider(directory: tempDir.path);
    expect(() => fresh.getAllJobs(), throwsA(isA<StorageException>()));
  });
}
