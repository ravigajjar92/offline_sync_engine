import 'package:flutter_test/flutter_test.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

import 'support/fake_api_client.dart';

void main() {
  late InMemoryStorageProvider storage;
  late QueueRepositoryImpl repo;
  late FakeApiClient api;
  late FakeConnectivityMonitor connectivity;
  late EventBus bus;
  late SyncManager manager;

  /// Build a manager. Default config uses zero retry delay so tests don't
  /// have to fake-out backoff timers.
  Future<void> bootstrap({
    OfflineSyncConfig config = const OfflineSyncConfig(
      maxRetries: 3,
      retryDelay: Duration.zero,
      autoSync: false,
      syncOnConnectivity: false,
      loggingEnabled: false,
    ),
  }) async {
    storage = InMemoryStorageProvider();
    await storage.initialize();
    repo = QueueRepositoryImpl(storage: storage);
    api = FakeApiClient();
    connectivity = FakeConnectivityMonitor();
    bus = EventBus();
    manager = SyncManager(
      repository: repo,
      apiClient: api,
      connectivity: connectivity,
      bus: bus,
      config: config,
    );
    manager.start();
  }

  tearDown(() async {
    await manager.dispose();
    await bus.close();
    await storage.dispose();
    await connectivity.dispose();
  });

  group('success path', () {
    test('successful job ends in success status and emits JobSucceeded',
        () async {
      await bootstrap();
      final job = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/orders',
        payload: const {'qty': 1},
      );
      final events = <SyncEvent>[];
      final sub = bus.stream.listen(events.add);

      await manager.sync();
      await Future<void>.delayed(Duration.zero);

      expect((await storage.getJob(job.id))!.status, SyncJobStatus.completed);
      expect(events.whereType<JobSucceeded>(), isNotEmpty);
      expect(events.whereType<SyncStarted>(), isNotEmpty);
      expect(events.whereType<SyncCompleted>(), isNotEmpty);

      await sub.cancel();
    });

    test('multiple jobs process in FIFO order', () async {
      await bootstrap();
      final a = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/a',
        payload: const {},
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final b = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/b',
        payload: const {},
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final c = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/c',
        payload: const {},
      );

      await manager.sync();

      expect(api.calls.map((j) => j.id).toList(), [a.id, b.id, c.id]);
    });
  });

  group('failure + retry', () {
    test('retries up to maxRetries then marks failed', () async {
      await bootstrap();
      // 4 failures (1 initial + 3 retries) — all fail.
      api.enqueueResponses(List.filled(
        4,
        const SyncResponse.failure(error: 'boom', failureReason: FailureReason.serverError),
      ));

      final job = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/flaky',
        payload: const {},
      );
      await manager.sync();

      final reloaded = (await storage.getJob(job.id))!;
      expect(reloaded.status, SyncJobStatus.failed);
      expect(reloaded.retryCount, 4); // 1 initial + 3 retries
      expect(api.calls.length, 4);
    });

    test('succeeds on retry, ends in success status', () async {
      await bootstrap();
      api.enqueueResponse(const SyncResponse.failure(
          error: 'flap', failureReason: FailureReason.serverError));
      api.enqueueResponse(const SyncResponse.success());

      final job = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();

      final reloaded = (await storage.getJob(job.id))!;
      expect(reloaded.status, SyncJobStatus.completed);
      expect(reloaded.retryCount, 1);
      expect(api.calls.length, 2);
    });

    test('JobFailed events include willRetry flag', () async {
      await bootstrap();
      api.enqueueResponses(
        List.filled(4, const SyncResponse.failure(
            error: 'down', failureReason: FailureReason.serverError)),
      );

      final failures = <JobFailed>[];
      final sub = bus.stream
          .where((e) => e is JobFailed)
          .cast<JobFailed>()
          .listen(failures.add);

      await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();

      expect(failures.where((e) => e.willRetry).length, 3);
      expect(failures.where((e) => !e.willRetry).length, 1);

      await sub.cancel();
    });
  });

  group('conflict resolution', () {
    test('serverWins strategy marks job as success', () async {
      await bootstrap(
        config: const OfflineSyncConfig(
          maxRetries: 2,
          retryDelay: Duration.zero,
          autoSync: false,
          syncOnConnectivity: false,
          strategy: ConflictStrategy.serverWins,
        ),
      );
      api.enqueueResponse(const SyncResponse.conflict(serverState: {'v': 2}));

      final job = await repo.enqueue(
        method: HttpMethod.put,
        endpoint: '/x',
        payload: const {'v': 1},
      );
      await manager.sync();

      final reloaded = (await storage.getJob(job.id))!;
      expect(reloaded.status, SyncJobStatus.completed);
    });

    test('clientWins strategy retries and eventually wins', () async {
      await bootstrap(
        config: const OfflineSyncConfig(
          maxRetries: 3,
          retryDelay: Duration.zero,
          autoSync: false,
          syncOnConnectivity: false,
          strategy: ConflictStrategy.clientWins,
        ),
      );
      api.enqueueResponse(const SyncResponse.conflict());
      api.enqueueResponse(const SyncResponse.success());

      final job = await repo.enqueue(
        method: HttpMethod.put,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();

      final reloaded = (await storage.getJob(job.id))!;
      expect(reloaded.status, SyncJobStatus.completed);
      expect(api.calls.length, 2);
    });

    test('lastWriteWins: server newer → keepServer (success)', () async {
      await bootstrap(
        config: const OfflineSyncConfig(
          maxRetries: 2,
          retryDelay: Duration.zero,
          autoSync: false,
          syncOnConnectivity: false,
          strategy: ConflictStrategy.lastWriteWins,
        ),
      );
      api.enqueueResponse(SyncResponse.conflict(
        serverState: {'updatedAt': DateTime.utc(2099).toIso8601String()},
      ));
      final job = await repo.enqueue(
        method: HttpMethod.put,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();
      final reloaded = (await storage.getJob(job.id))!;
      expect(reloaded.status, SyncJobStatus.completed);
    });

    test('ConflictDetected event fires', () async {
      await bootstrap(
        config: const OfflineSyncConfig(
          maxRetries: 0,
          retryDelay: Duration.zero,
          autoSync: false,
          syncOnConnectivity: false,
          strategy: ConflictStrategy.clientWins,
        ),
      );
      api.enqueueResponse(const SyncResponse.conflict());
      final events = <SyncEvent>[];
      final sub = bus.stream.listen(events.add);

      await repo.enqueue(
        method: HttpMethod.put,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();

      expect(events.whereType<ConflictDetected>(), isNotEmpty);
      await sub.cancel();
    });
  });

  group('connectivity', () {
    test('restored connectivity triggers sync when configured', () async {
      await bootstrap(
        config: const OfflineSyncConfig(
          maxRetries: 1,
          retryDelay: Duration.zero,
          autoSync: true,
          syncOnConnectivity: true,
        ),
      );
      await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );

      // Simulate offline → online.
      connectivity.setOnline(false);
      await Future<void>.delayed(Duration.zero);
      connectivity.setOnline(true);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(api.calls, isNotEmpty);
    });

    test('emits ConnectivityRestored / ConnectivityLost events', () async {
      await bootstrap(
        config: const OfflineSyncConfig(
          maxRetries: 0,
          retryDelay: Duration.zero,
          autoSync: false,
          syncOnConnectivity: false,
        ),
      );
      final events = <SyncEvent>[];
      final sub = bus.stream.listen(events.add);

      connectivity.setOnline(false);
      await Future<void>.delayed(Duration.zero);
      connectivity.setOnline(true);
      await Future<void>.delayed(Duration.zero);

      expect(events.whereType<ConnectivityLost>(), isNotEmpty);
      expect(events.whereType<ConnectivityRestored>(), isNotEmpty);
      await sub.cancel();
    });
  });

  group('pause / resume', () {
    test('pause prevents new sync; resume re-enables', () async {
      await bootstrap();
      await manager.pause();
      await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();
      expect(api.calls, isEmpty);

      await manager.resume();
      await manager.sync();
      expect(api.calls.length, 1);
    });
  });

  group('stop / restart', () {
    test('sync() after stop() starts a fresh run (stop is not a trap)',
        () async {
      await bootstrap();
      await manager.stop();
      expect(manager.isStopped, isTrue);

      await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );

      // The facade docs promise "Use sync() to start again" — verify it.
      await manager.sync();
      expect(manager.isStopped, isFalse);
      expect(api.calls.length, 1);
      expect((await repo.findAll()).first.status, SyncJobStatus.completed);
    });
  });

  group('thread safety', () {
    test('concurrent sync calls do not duplicate processing', () async {
      await bootstrap();
      await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );
      // Fire three concurrent sync calls.
      await Future.wait([manager.sync(), manager.sync(), manager.sync()]);
      expect(api.calls.length, 1);
    });
  });

  group('event ordering', () {
    test('emits SyncStarted → JobProcessing → JobSucceeded → SyncCompleted',
        () async {
      await bootstrap();
      final events = <SyncEvent>[];
      final sub = bus.stream.listen(events.add);

      await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();
      await Future<void>.delayed(Duration.zero);

      final types = events.map((e) => e.runtimeType.toString()).toList();
      final i0 = types.indexOf('SyncStarted');
      final i1 = types.indexOf('JobProcessing');
      final i2 = types.indexOf('JobSucceeded');
      final i3 = types.indexOf('SyncCompleted');
      expect(i0, greaterThanOrEqualTo(0));
      expect(i1, greaterThan(i0));
      expect(i2, greaterThan(i1));
      expect(i3, greaterThan(i2));

      await sub.cancel();
    });
  });

  group('failure classification', () {
    test('non-retryable reasons (validation, unauthorized) skip retries',
        () async {
      await bootstrap();
      api.enqueueResponse(const SyncResponse.failure(
        error: 'bad email',
        statusCode: 400,
        failureReason: FailureReason.validation,
      ));

      final job = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/users',
        payload: const {},
      );
      await manager.sync();

      final reloaded = (await storage.getJob(job.id))!;
      expect(reloaded.status, SyncJobStatus.failed);
      expect(reloaded.retryCount, 1);
      expect(reloaded.failureReason, FailureReason.validation);
      expect(api.calls.length, 1); // No retries.
    });

    test('unknown failure reason is non-retryable by default', () async {
      await bootstrap();
      api.enqueueResponse(const SyncResponse.failure(error: 'mystery'));

      final job = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();

      final reloaded = (await storage.getJob(job.id))!;
      expect(reloaded.status, SyncJobStatus.failed);
      expect(reloaded.failureReason, FailureReason.unknown);
      expect(api.calls.length, 1);
    });

    test('custom classifier can opt in unknown reasons', () async {
      await bootstrap(
        config: OfflineSyncConfig(
          maxRetries: 2,
          retryDelay: Duration.zero,
          autoSync: false,
          syncOnConnectivity: false,
          retryClassifier: CallbackRetryClassifier((_) => true),
        ),
      );
      api.enqueueResponse(const SyncResponse.failure(error: 'first'));
      api.enqueueResponse(const SyncResponse.success());

      final job = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();

      final reloaded = (await storage.getJob(job.id))!;
      expect(reloaded.status, SyncJobStatus.completed);
      expect(api.calls.length, 2);
    });

    test('failed jobs retain a status of `failed` until re-armed', () async {
      await bootstrap();
      api.enqueueResponse(const SyncResponse.failure(
        error: '401',
        statusCode: 401,
        failureReason: FailureReason.unauthorized,
      ));
      final job = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();
      expect((await storage.getJob(job.id))!.status, SyncJobStatus.failed);

      // A second sync without intervention picks nothing up.
      api.calls.clear();
      await manager.sync();
      expect(api.calls, isEmpty);
    });
  });

  group('retryFailed()', () {
    test('rearms every failed job, resets retryCount, triggers sync',
        () async {
      await bootstrap();
      // 1 server-error failure → exhausts the 3-retry budget.
      api.enqueueResponses(List.filled(4, const SyncResponse.failure(
        error: 'boom',
        failureReason: FailureReason.serverError,
      )));
      final job = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();
      expect((await storage.getJob(job.id))!.status, SyncJobStatus.failed);

      // Now the server is healthy.
      api.enqueueResponse(const SyncResponse.success());
      final rearmed = await manager.retryFailed();
      // retryFailed schedules sync() — wait for it to complete.
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(rearmed, 1);
      final reloaded = (await storage.getJob(job.id))!;
      expect(reloaded.status, SyncJobStatus.completed);
      expect(reloaded.retryCount, 0);
    });

    test('onlyReasons filter leaves other failures alone', () async {
      await bootstrap();
      // First job: validation failure (non-retryable).
      api.enqueueResponse(const SyncResponse.failure(
        error: 'bad',
        statusCode: 400,
        failureReason: FailureReason.validation,
      ));
      final keepFailed = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/validation',
        payload: const {},
      );
      await manager.sync();

      // Second job: server error, exhausts retries.
      api.enqueueResponses(List.filled(4, const SyncResponse.failure(
        error: 'boom',
        failureReason: FailureReason.serverError,
      )));
      final reArm = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/server',
        payload: const {},
      );
      await manager.sync();

      // Re-arm only serverError failures (i.e. not the validation one).
      api.enqueueResponse(const SyncResponse.success());
      final n = await manager.retryFailed(
        onlyReasons: const {FailureReason.serverError},
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(n, 1);
      expect((await storage.getJob(keepFailed.id))!.status,
          SyncJobStatus.failed);
      expect((await storage.getJob(reArm.id))!.status,
          SyncJobStatus.completed);
    });
  });

  group('reconnect auto-retry (Scenario 1)', () {
    test(
        'failed-because-offline jobs are auto-rearmed when connectivity returns',
        () async {
      await bootstrap(
        config: const OfflineSyncConfig(
          maxRetries: 1,
          retryDelay: Duration.zero,
          autoSync: false,
          syncOnConnectivity: false,
          retryFailedOnReconnect: true,
        ),
      );

      // Device goes offline first so the later setOnline(true) actually
      // produces a transition event.
      connectivity.setOnline(false);
      await Future<void>.delayed(Duration.zero);

      // Every call fails with noConnection.
      api.respondWith((_) => const SyncResponse.failure(
            error: 'offline',
            failureReason: FailureReason.noConnection,
          ));

      // Enqueue 5 contacts; all of them will exhaust retries and end up failed.
      for (var i = 0; i < 5; i++) {
        await repo.enqueue(
          method: HttpMethod.post,
          endpoint: '/users',
          payload: {'i': i},
        );
      }
      await manager.sync();

      final failed = await repo.findFailed();
      expect(failed.length, 5);

      // Now the device is back online — script every subsequent call to
      // succeed.
      api.calls.clear();
      api.respondWith((_) => const SyncResponse.success());

      // ConnectivityRestored should trigger retryFailed(onlyReasons: {...}).
      connectivity.setOnline(true);
      // Wait for the async retry + subsequent sync to complete.
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(await repo.findFailed(), isEmpty);
      final all = await repo.findAll();
      expect(all.every((j) => j.status == SyncJobStatus.completed), isTrue);
      expect(api.calls.length, 5);
    });

    test(
        'reconnect does NOT re-arm jobs that failed for non-network reasons',
        () async {
      await bootstrap(
        config: const OfflineSyncConfig(
          maxRetries: 0,
          retryDelay: Duration.zero,
          autoSync: false,
          syncOnConnectivity: false,
          retryFailedOnReconnect: true,
        ),
      );
      connectivity.setOnline(false);
      await Future<void>.delayed(Duration.zero);

      api.enqueueResponse(const SyncResponse.failure(
        error: 'bad email',
        statusCode: 400,
        failureReason: FailureReason.validation,
      ));
      final job = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/users',
        payload: const {},
      );
      await manager.sync();
      expect((await storage.getJob(job.id))!.status, SyncJobStatus.failed);

      api.calls.clear();
      connectivity.setOnline(true);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Validation failures stay failed; no new requests sent.
      expect(api.calls, isEmpty);
      expect((await storage.getJob(job.id))!.status, SyncJobStatus.failed);
    });
  });

  group('per-job paused / cancelled', () {
    test('pauseJob skips the job; resumeJob re-enters the loop', () async {
      await bootstrap();
      final job = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );

      await manager.pauseJob(job.id);
      expect((await storage.getJob(job.id))!.status, SyncJobStatus.paused);

      await manager.sync();
      expect(api.calls, isEmpty); // skipped

      await manager.resumeJob(job.id);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(api.calls.length, 1);
      expect((await storage.getJob(job.id))!.status, SyncJobStatus.completed);
    });

    test('cancelJob marks cancelled and the loop ignores it', () async {
      await bootstrap();
      final job = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );

      await manager.cancelJob(job.id);
      final reloaded = (await storage.getJob(job.id))!;
      expect(reloaded.status, SyncJobStatus.cancelled);

      await manager.sync();
      expect(api.calls, isEmpty);
    });

    test('cancelJob is a no-op for completed jobs', () async {
      await bootstrap();
      await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();
      final completed = (await repo.findAll()).first;
      expect(completed.status, SyncJobStatus.completed);

      await manager.cancelJob(completed.id);
      expect((await storage.getJob(completed.id))!.status,
          SyncJobStatus.completed);
    });
  });

  group('AuthRefresher', () {
    test('on unauthorized, refresh succeeds → retry without burning budget',
        () async {
      final refresher = _ScriptedRefresher([true]);
      await bootstrap(
        config: OfflineSyncConfig(
          maxRetries: 1,
          retryDelay: Duration.zero,
          autoSync: false,
          syncOnConnectivity: false,
          authRefresher: refresher,
        ),
      );
      // First call returns 401; after refresh, the same request succeeds.
      api.enqueueResponse(const SyncResponse.failure(
        error: '401',
        statusCode: 401,
        failureReason: FailureReason.unauthorized,
      ));
      api.enqueueResponse(const SyncResponse.success());

      final job = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/secure',
        payload: const {},
      );
      await manager.sync();

      final reloaded = (await storage.getJob(job.id))!;
      expect(reloaded.status, SyncJobStatus.completed);
      // retryCount stays 0 because the refresh succeeded — auth issues
      // shouldn't burn the user's retry budget.
      expect(reloaded.retryCount, 0);
      expect(refresher.callCount, 1);
    });

    test('on unauthorized, refresh fails → job marked failed', () async {
      final refresher = _ScriptedRefresher([false]);
      await bootstrap(
        config: OfflineSyncConfig(
          maxRetries: 2,
          retryDelay: Duration.zero,
          autoSync: false,
          syncOnConnectivity: false,
          authRefresher: refresher,
        ),
      );
      api.enqueueResponse(const SyncResponse.failure(
        error: '401',
        statusCode: 401,
        failureReason: FailureReason.unauthorized,
      ));

      final job = await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/secure',
        payload: const {},
      );
      await manager.sync();

      final reloaded = (await storage.getJob(job.id))!;
      expect(reloaded.status, SyncJobStatus.failed);
      expect(reloaded.failureReason, FailureReason.unauthorized);
      expect(refresher.callCount, 1);
    });
  });

  group('AuthRefresher loop guard', () {
    test(
        'server that keeps returning 401 while refresh keeps succeeding '
        'does NOT loop — one refresh per run, then failed', () async {
      final refresher = _ScriptedRefresher([true, true, true]);
      await bootstrap(
        config: OfflineSyncConfig(
          maxRetries: 3,
          retryDelay: Duration.zero,
          autoSync: false,
          syncOnConnectivity: false,
          authRefresher: refresher,
        ),
      );
      // Every attempt 401s, forever.
      api.respondWith((_) => const SyncResponse.failure(
            error: '401',
            statusCode: 401,
            failureReason: FailureReason.unauthorized,
          ));

      final job = await repo.enqueue(
        method: HttpMethod.get,
        endpoint: '/secure',
        payload: const {},
      );
      await manager.sync().timeout(const Duration(seconds: 5));

      final reloaded = (await storage.getJob(job.id))!;
      expect(reloaded.status, SyncJobStatus.failed);
      expect(reloaded.failureReason, FailureReason.unauthorized);
      expect(refresher.callCount, 1); // exactly one refresh attempt
      expect(api.calls.length, 2); // initial + one post-refresh retry
    });
  });

  group('JobSucceeded carries the response', () {
    test('listener can read server-assigned data from response.body',
        () async {
      await bootstrap();
      api.enqueueResponse(const SyncResponse.success(
        statusCode: 201,
        body: {'id': 42, 'location': 'https://cdn.example.com/x.png'},
      ));

      SyncResponse? seen;
      final sub = bus.stream.listen((e) {
        if (e is JobSucceeded) seen = e.response;
      });

      await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/upload',
        payload: const {},
      );
      await manager.sync();
      await Future<void>.delayed(Duration.zero);

      expect(seen, isNotNull);
      expect((seen!.body as Map)['id'], 42);
      expect((seen!.body as Map)['location'],
          'https://cdn.example.com/x.png');
      await sub.cancel();
    });
  });

  group('config.conflictResolver override', () {
    test('custom resolver returning manual parks the job in conflict status',
        () async {
      await bootstrap(
        config: OfflineSyncConfig(
          maxRetries: 3,
          retryDelay: Duration.zero,
          autoSync: false,
          syncOnConnectivity: false,
          // Would normally be lastWriteWins via `strategy` — the override
          // must win.
          conflictResolver: _ManualResolver(),
        ),
      );
      api.enqueueResponse(const SyncResponse.conflict(serverState: {'v': 2}));

      final job = await repo.enqueue(
        method: HttpMethod.put,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();

      expect((await storage.getJob(job.id))!.status, SyncJobStatus.conflict);
    });
  });

  group('FailedJobsRequeued event', () {
    test('emitted by retryFailed when it actually re-arms jobs', () async {
      await bootstrap();
      api.enqueueResponses(List.filled(4, const SyncResponse.failure(
        error: 'boom',
        failureReason: FailureReason.serverError,
      )));
      await repo.enqueue(
        method: HttpMethod.post,
        endpoint: '/x',
        payload: const {},
      );
      await manager.sync();

      final events = <SyncEvent>[];
      final sub = bus.stream.listen(events.add);

      api.enqueueResponse(const SyncResponse.success());
      await manager.retryFailed();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
          events.whereType<FailedJobsRequeued>().map((e) => e.count).toList(),
          [1]);

      await sub.cancel();
    });
  });
}

class _ManualResolver implements ConflictResolver {
  @override
  ConflictDecision resolve({
    required SyncJob localJob,
    required Map<String, dynamic>? serverState,
  }) =>
      ConflictDecision.manual;
}

class _ScriptedRefresher implements AuthRefresher {
  _ScriptedRefresher(this._results);
  final List<bool> _results;
  int callCount = 0;

  @override
  Future<bool> refresh() async {
    callCount++;
    return _results.isEmpty ? false : _results.removeAt(0);
  }
}
