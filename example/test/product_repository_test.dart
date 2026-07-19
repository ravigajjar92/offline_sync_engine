import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';
import 'package:syncstore/features/product/data/product_cache.dart';
import 'package:syncstore/features/product/data/product_repository.dart';
import 'package:syncstore/features/product/domain/product.dart';
import 'package:syncstore/shared/lab_settings.dart';

import 'support/scripted_client.dart';

void main() {
  late OfflineSyncEngine engine;
  late ScriptedClient api;
  late FakeConnectivityMonitor connectivity;
  late ProductCache cache;
  late ProductRepository repo;
  late Directory tempDir;

  Future<void> bootstrap({bool online = true, bool autoSync = true}) async {
    tempDir = await Directory.systemTemp.createTemp('syncstore_test_');
    api = ScriptedClient();
    connectivity = FakeConnectivityMonitor(initiallyOnline: online);
    engine = await OfflineSyncEngine.initialize(
      config: OfflineSyncConfig(
        maxRetries: 2,
        retryDelay: Duration.zero,
        autoSync: autoSync,
        syncOnConnectivity: autoSync,
      ),
      storage: InMemoryStorageProvider(),
      apiClient: api,
      connectivity: connectivity,
    );
    cache = ProductCache(path: null); // in-memory
    repo = ProductRepository(engine: engine, cache: cache, lab: LabSettings());
  }

  tearDown(() async {
    await repo.dispose();
    await engine.dispose();
    await connectivity.dispose();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<void> settle([int ms = 60]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  group('chained image upload → create', () {
    test(
        'upload response URL feeds the create job; create response id is '
        'captured (JobSucceeded.response end-to-end)', () async {
      await bootstrap();
      final image = File('${tempDir.path}/photo.jpg')
        ..writeAsBytesSync(List.filled(64, 7));

      // Script: 1) upload succeeds with a hosted URL, 2) create succeeds
      // with a server id.
      api.enqueueHandler((job) {
        expect(job.format, SyncPayloadFormat.multipart);
        expect(job.endpoint, '/files/upload');
        return const SyncResponse.success(
          statusCode: 201,
          body: {'location': 'https://cdn.test/img-1.png'},
        );
      });
      api.enqueueHandler((job) {
        expect(job.endpoint, '/products');
        expect(job.method, HttpMethod.post);
        // The dependent job carries the uploaded URL.
        expect(job.payload['images'], ['https://cdn.test/img-1.png']);
        return const SyncResponse.success(statusCode: 201, body: {'id': 42});
      });

      final product = await repo.create(
        title: 'Chair',
        description: 'Wooden chair',
        price: 79.5,
        categoryId: 3,
        imagePath: image.path,
      );
      expect(product.syncState, ProductSyncState.waitingUpload);

      await settle(200);

      final synced =
          cache.getAll().where((p) => p.localId == product.localId).first;
      expect(synced.syncState, ProductSyncState.synced);
      expect(synced.serverId, 42);
      expect(synced.imageUrl, 'https://cdn.test/img-1.png');
      expect(api.calls.length, 2);
      // Upload strictly precedes create.
      expect(api.calls[0].endpoint, '/files/upload');
      expect(api.calls[1].endpoint, '/products');
    });

    test('while offline only the upload job waits in the queue; create is '
        'enqueued after reconnect completes the upload', () async {
      await bootstrap(online: false);
      connectivity.setOnline(false);
      await settle();

      final image = File('${tempDir.path}/photo.jpg')
        ..writeAsBytesSync(List.filled(16, 1));

      api.fallback = (_) => const SyncResponse.failure(
            error: 'offline',
            failureReason: FailureReason.noConnection,
          );

      await repo.create(
        title: 'Lamp',
        description: 'Desk lamp',
        price: 25,
        categoryId: 3,
        imagePath: image.path,
      );
      await settle(150);

      // Only the upload sits in the queue — the create can't exist yet
      // (it needs the URL from the upload's response). With zero retry
      // delay the offline attempts have already burned the budget, so the
      // job is `failed(noConnection)` — exactly what reconnect re-arms.
      final jobs = await engine.allJobs();
      expect(jobs.length, 1);
      expect(jobs.single.endpoint, '/files/upload');
      expect(jobs.single.failureReason, FailureReason.noConnection);

      // Back online: upload succeeds → create follows automatically.
      // Endpoint-aware fallback: the reconnect also triggers the repo's
      // refresh() GET through the same client, so responses must be routed
      // by endpoint, not consumed in order.
      api.fallback = (job) {
        if (job.endpoint == '/files/upload') {
          return const SyncResponse.success(
              statusCode: 201,
              body: {'location': 'https://cdn.test/lamp.png'});
        }
        if (job.endpoint == '/products' && job.method == HttpMethod.post) {
          return const SyncResponse.success(
              statusCode: 201, body: {'id': 7});
        }
        return const SyncResponse.success(statusCode: 200, body: []);
      };
      connectivity.setOnline(true);
      await settle(300);

      final product = cache.getAll().first;
      expect(product.syncState, ProductSyncState.synced);
      expect(product.serverId, 7);
    });
  });

  group('CRUD reconciliation', () {
    test('create without image goes straight to POST; failure marks failed',
        () async {
      await bootstrap();
      api.enqueueHandler((_) => const SyncResponse.failure(
            error: 'bad payload',
            statusCode: 400,
            failureReason: FailureReason.validation,
          ));

      final p = await repo.create(
          title: 'X', description: 'Y', price: 1, categoryId: 1);
      await settle(150);

      expect(cache.byLocalId(p.localId)!.syncState, ProductSyncState.failed);
      expect(api.calls.single.endpoint, '/products');
    });

    test('delete of a never-synced product purges its queued jobs', () async {
      // autoSync off: the queued create stays pending, like a device that
      // never got a sync opportunity.
      await bootstrap(online: false, autoSync: false);

      final p = await repo.create(
          title: 'Ghost', description: 'never syncs', price: 5, categoryId: 1);
      await settle(50);
      expect(await engine.allJobs(), isNotEmpty);

      await repo.delete(p);
      await settle(50);

      expect(cache.byLocalId(p.localId), isNull);
      expect(await engine.allJobs(), isEmpty);
    });

    test('rename on a synced product goes out as PATCH', () async {
      await bootstrap();
      api.enqueue(const SyncResponse.success(
          statusCode: 201, body: {'id': 9})); // create
      final p = await repo.create(
          title: 'Old', description: 'd', price: 2, categoryId: 1);
      await settle(150);

      api.enqueueHandler((job) {
        expect(job.method, HttpMethod.patch);
        expect(job.endpoint, '/products/9');
        expect(job.payload['title'], 'New');
        return const SyncResponse.success(statusCode: 200, body: {});
      });
      await repo.renameTitle(cache.byLocalId(p.localId)!, 'New');
      await settle(150);

      expect(cache.byLocalId(p.localId)!.title, 'New');
      expect(cache.byLocalId(p.localId)!.syncState, ProductSyncState.synced);
      expect(api.calls.last.method, HttpMethod.patch);
    });
  });

  group('cold-start rehydration', () {
    test('pending queue jobs restore product sync states', () async {
      await bootstrap(online: false, autoSync: false);

      final p = await repo.create(
          title: 'Restartable',
          description: 'd',
          price: 3,
          categoryId: 2);
      await settle(50);

      // Simulate restart: new repository over the same cache + queue, with
      // the product's state wiped back to synced (as if only the cache row
      // survived without its transient status).
      await cache.upsert(cache
          .byLocalId(p.localId)!
          .copyWith(syncState: ProductSyncState.synced));
      final repo2 = ProductRepository(
          engine: engine, cache: cache, lab: LabSettings());
      await repo2.bootstrap();

      expect(cache.byLocalId(p.localId)!.syncState,
          ProductSyncState.pendingCreate);
      await repo2.dispose();
    });
  });
}
