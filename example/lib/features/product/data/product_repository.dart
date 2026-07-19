import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

import '../../../shared/lab_settings.dart';
import '../domain/product.dart';
import 'product_cache.dart';

/// Job-payload markers linking queue jobs back to products. Prefixed `__`
/// so the server ignores them.
class Ops {
  static const key = '__op';
  static const localId = '__localId';

  /// What to enqueue after a successful image upload: 'create' or 'update'.
  static const next = '__next';

  static const upload = 'upload';
  static const create = 'create';
  static const update = 'update';
  static const patch = 'patch';
  static const delete = 'delete';
}

/// All product operations flow through the engine:
///
///  * **Reads** — transient GET via `engine.apiClient` (same transport as
///    queued writes).
///  * **Writes** — `engine.enqueue(...)`; the engine delivers now (online)
///    or queues durably (offline).
///  * **Chained jobs** — image uploads run first; when `JobSucceeded`
///    delivers the hosted URL (via `event.response`), the dependent
///    create/update job is enqueued with it. See `_onEvent`.
///  * **Reconciliation** — engine events flip product sync states; server
///    ids are captured from create responses.
class ProductRepository {
  ProductRepository({
    required OfflineSyncEngine engine,
    required ProductCache cache,
    required LabSettings lab,
  })  : _engine = engine,
        _cache = cache,
        _lab = lab {
    _sub = _engine.events.listen(_onEvent);
  }

  final OfflineSyncEngine _engine;
  final ProductCache _cache;
  final LabSettings _lab;
  late final StreamSubscription<SyncEvent> _sub;

  final _products = StreamController<List<Product>>.broadcast();

  /// Last refresh() failure, surfaced to the UI (null = ok).
  final ValueNotifier<String?> refreshError = ValueNotifier(null);

  Stream<List<Product>> watch() async* {
    yield _cache.getAll();
    yield* _products.stream;
  }

  List<Product> get current => _cache.getAll();

  void _publish() {
    if (!_products.isClosed) _products.add(_cache.getAll());
  }

  Future<void> dispose() async {
    await _sub.cancel();
    await _products.close();
    refreshError.dispose();
  }

  // ─── Bootstrap ─────────────────────────────────────────────────────────

  Future<void> bootstrap() async {
    await _rehydrateFromQueue();
    if (await _engine.connectivity.isOnline()) {
      await refresh();
    }
  }

  /// Re-derive pending states from the persisted queue (cold start).
  Future<void> _rehydrateFromQueue() async {
    final jobs = await _engine.allJobs();
    for (final job in jobs) {
      if (job.status.isTerminal && job.status != SyncJobStatus.failed) {
        continue;
      }
      final localId = job.payload[Ops.localId] as String?;
      final op = job.payload[Ops.key] as String?;
      if (localId == null || op == null) continue;
      final product = _cache.byLocalId(localId);
      if (product == null) continue;

      final failed = job.status == SyncJobStatus.failed ||
          job.status == SyncJobStatus.conflict;
      final state = failed
          ? ProductSyncState.failed
          : switch (op) {
              Ops.upload => ProductSyncState.waitingUpload,
              Ops.create => ProductSyncState.pendingCreate,
              Ops.update || Ops.patch => ProductSyncState.pendingUpdate,
              Ops.delete => ProductSyncState.pendingDelete,
              _ => product.syncState,
            };
      await _cache.upsert(product.copyWith(syncState: state));
    }
    _publish();
  }

  // ─── Reads ─────────────────────────────────────────────────────────────

  Future<void> refresh() async {
    final response = await _engine.apiClient.execute(SyncJob(
      id: 'transient-products-read',
      endpoint: '/products?offset=0&limit=20',
      method: HttpMethod.get,
      payload: const {},
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    ));
    if (!response.isSuccess) {
      refreshError.value =
          response.error ?? 'Failed to load products (${response.statusCode})';
      return;
    }
    refreshError.value = null;
    final body = response.body;
    if (body is! List) return;

    for (final e in body) {
      if (e is! Map) continue;
      final remote = Product.fromApi(Map<String, dynamic>.from(e));
      // A local record for the same server id may carry pending edits —
      // never clobber pending local state with server data.
      final local = _cache.byServerId(remote.serverId!);
      if (local != null && local.isPending) continue;
      await _cache.upsert(
          local == null ? remote : _mergeKeepingLocalId(local, remote));
    }
    _publish();
  }

  Product _mergeKeepingLocalId(Product local, Product remote) => Product(
        localId: local.localId,
        serverId: remote.serverId,
        title: remote.title,
        description: remote.description,
        price: remote.price,
        categoryId: remote.categoryId,
        imageUrl: remote.imageUrl,
        syncState: ProductSyncState.synced,
        createdAt: local.createdAt,
        updatedAt: remote.updatedAt,
      );

  // ─── Writes ────────────────────────────────────────────────────────────

  Map<String, dynamic> _apiBody(Product p, {String? imageUrl}) => {
        'title': p.title,
        'price': p.price,
        'description': p.description,
        'categoryId': p.categoryId,
        'images': [
          imageUrl ?? p.imageUrl ?? 'https://placehold.co/600x400.png',
        ],
      };

  Future<String?> _sha256Of(String path) async {
    if (!_lab.sha256Enabled) return null;
    final bytes = await File(path).readAsBytes();
    return crypto.sha256.convert(bytes).toString();
  }

  Future<Product> create({
    required String title,
    required String description,
    required double price,
    required int categoryId,
    String? imagePath,
  }) async {
    final now = DateTime.now();
    var product = Product(
      localId: 'local-${now.microsecondsSinceEpoch}',
      title: title,
      description: description,
      price: price,
      categoryId: categoryId,
      localImagePath: imagePath,
      syncState: imagePath != null
          ? ProductSyncState.waitingUpload
          : ProductSyncState.pendingCreate,
      createdAt: now,
      updatedAt: now,
    );
    await _cache.upsert(product);
    _publish();

    if (imagePath != null) {
      await _enqueueUpload(product, imagePath, next: Ops.create);
    } else {
      await _enqueueCreate(product);
    }
    return product;
  }

  Future<void> _enqueueUpload(Product p, String path,
      {required String next}) async {
    await _engine.enqueue(
      method: HttpMethod.post,
      endpoint: '/files/upload',
      format: SyncPayloadFormat.multipart,
      payload: {
        'file': SyncFileRef(path: path, sha256: await _sha256Of(path)),
        Ops.key: Ops.upload,
        Ops.localId: p.localId,
        Ops.next: next,
      },
    );
  }

  Future<void> _enqueueCreate(Product p, {String? imageUrl}) async {
    await _engine.enqueue(
      method: HttpMethod.post,
      endpoint: '/products',
      payload: {
        ..._apiBody(p, imageUrl: imageUrl),
        Ops.key: Ops.create,
        Ops.localId: p.localId,
      },
    );
  }

  Future<void> update(
    Product updated, {
    String? newImagePath,
  }) async {
    var product = updated.copyWith(
      localImagePath: newImagePath ?? updated.localImagePath,
      syncState: newImagePath != null
          ? ProductSyncState.waitingUpload
          : ProductSyncState.pendingUpdate,
      updatedAt: DateTime.now(),
    );
    await _cache.upsert(product);
    _publish();

    // Never synced yet → replace its queued create instead of a PUT.
    if (product.serverId == null) {
      await _removeJobsFor(product.localId);
      if (newImagePath != null) {
        await _enqueueUpload(product, newImagePath, next: Ops.create);
      } else if (product.localImagePath != null &&
          product.imageUrl == null) {
        await _enqueueUpload(product, product.localImagePath!,
            next: Ops.create);
      } else {
        await _cache.upsert(
            product = product.copyWith(syncState: ProductSyncState.pendingCreate));
        _publish();
        await _enqueueCreate(product);
      }
      return;
    }

    if (newImagePath != null) {
      await _enqueueUpload(product, newImagePath, next: Ops.update);
    } else {
      await _enqueuePut(product);
    }
  }

  Future<void> _enqueuePut(Product p, {String? imageUrl}) async {
    await _engine.enqueue(
      method: HttpMethod.put,
      endpoint: '/products/${p.serverId}',
      payload: {
        ..._apiBody(p, imageUrl: imageUrl),
        Ops.key: Ops.update,
        Ops.localId: p.localId,
      },
    );
  }

  /// Quick single-field update — demonstrates HTTP PATCH.
  Future<void> renameTitle(Product p, String newTitle) async {
    final product = p.copyWith(
      title: newTitle,
      syncState:
          p.serverId == null ? p.syncState : ProductSyncState.pendingUpdate,
      updatedAt: DateTime.now(),
    );
    await _cache.upsert(product);
    _publish();

    if (product.serverId == null) {
      // Pending create — refresh the queued payload instead.
      await update(product);
      return;
    }
    await _engine.enqueue(
      method: HttpMethod.patch,
      endpoint: '/products/${product.serverId}',
      payload: {
        'title': newTitle,
        Ops.key: Ops.patch,
        Ops.localId: product.localId,
      },
    );
  }

  Future<void> delete(Product p) async {
    if (p.serverId == null) {
      // Never reached the server: drop locally + purge its queued jobs.
      await _removeJobsFor(p.localId);
      await _cache.remove(p.localId);
      _publish();
      return;
    }
    await _cache
        .upsert(p.copyWith(syncState: ProductSyncState.pendingDelete));
    _publish();
    await _engine.enqueue(
      method: HttpMethod.delete,
      endpoint: '/products/${p.serverId}',
      payload: {
        Ops.key: Ops.delete,
        Ops.localId: p.localId,
      },
    );
  }

  Future<void> _removeJobsFor(String localId) async {
    // Purge regardless of status — a FAILED create for a deleted product
    // must not linger (it would re-arm on reconnect and resurrect the
    // product server-side).
    for (final job in await _engine.allJobs()) {
      if (job.payload[Ops.localId] == localId) {
        await _engine.remove(job.id);
      }
    }
  }

  // ─── Event reconciliation (the chaining state machine) ────────────────

  Future<void> _onEvent(SyncEvent event) async {
    switch (event) {
      case JobSucceeded(:final job, :final response):
        await _onJobSucceeded(job, response);
      case JobFailed(:final job, :final willRetry):
        if (willRetry) return;
        final localId = job.payload[Ops.localId] as String?;
        final product = localId == null ? null : _cache.byLocalId(localId);
        if (product == null) return;
        await _cache
            .upsert(product.copyWith(syncState: ProductSyncState.failed));
        _publish();
      case ConnectivityRestored():
        unawaited(refresh());
      default:
        return;
    }
  }

  Future<void> _onJobSucceeded(SyncJob job, SyncResponse response) async {
    final op = job.payload[Ops.key] as String?;
    final localId = job.payload[Ops.localId] as String?;
    if (op == null || localId == null) return;
    final product = _cache.byLocalId(localId);

    switch (op) {
      case Ops.upload:
        if (product == null) return;
        final body = response.body;
        final url = body is Map ? body['location']?.toString() : null;
        final next = job.payload[Ops.next] as String?;
        var updated = product.copyWith(
          imageUrl: url,
          clearLocalImage: true,
          syncState: next == Ops.update
              ? ProductSyncState.pendingUpdate
              : ProductSyncState.pendingCreate,
          updatedAt: DateTime.now(),
        );
        await _cache.upsert(updated);
        _publish();
        // The dependent job — enqueued only now that we have the URL.
        if (next == Ops.update) {
          await _enqueuePut(updated, imageUrl: url);
        } else {
          await _enqueueCreate(updated, imageUrl: url);
        }

      case Ops.create:
        if (product == null) return;
        final body = response.body;
        final serverId =
            body is Map ? (body['id'] as num?)?.toInt() : null;
        await _cache.upsert(product.copyWith(
          serverId: serverId,
          syncState: ProductSyncState.synced,
          updatedAt: DateTime.now(),
        ));
        _publish();

      case Ops.update || Ops.patch:
        if (product == null) return;
        await _cache.upsert(product.copyWith(
          syncState: ProductSyncState.synced,
          updatedAt: DateTime.now(),
        ));
        _publish();

      case Ops.delete:
        await _cache.remove(localId);
        _publish();
    }
  }
}
