import 'dart:async';

import 'package:offline_sync_engine/offline_sync_engine.dart';

import '../domain/contact.dart';

/// Payload keys we embed in every queued [SyncJob] so the engine's events
/// can be reconciled back to the local contact record.
class _Keys {
  static const localId = '__localId';
  static const op = '__op';
  static const opCreate = 'create';
  static const opUpdate = 'update';
  static const opDelete = 'delete';
}

/// Domain-level contact CRUD that uses **only** the offline_sync_engine
/// package — no separate local database, no separate HTTP client.
///
/// How it works:
///
///  * **Writes** go through `engine.enqueue(...)`. The engine sends the
///    request immediately when online and queues it (with retries / backoff /
///    reconnect-retry) when offline.
///
///  * **Reads** call `engine.apiClient.execute(...)` directly with a GET
///    `SyncJob`. We reuse the same `SyncApiClient` the engine uses for
///    queued writes — no separate transport.
///
///  * **Persistence** is delegated entirely to the engine's queue. Pending
///    creates / updates / deletes survive app restarts because the queue
///    does. On startup we rehydrate the in-memory contact list from any
///    queued job that hasn't been completed yet.
///
///  * **Server-synced contacts** are held in memory only; they are refreshed
///    on demand via [refresh] (which the app triggers at startup and on
///    every reconnect).
class ContactRepository {
  ContactRepository({required OfflineSyncEngine engine}) : _engine = engine {
    _eventsSub = _engine.events.listen(_onSyncEvent);
  }

  final OfflineSyncEngine _engine;
  late final StreamSubscription<SyncEvent> _eventsSub;

  final Map<String, Contact> _byId = {};
  final StreamController<List<Contact>> _stream =
      StreamController<List<Contact>>.broadcast();

  Stream<List<Contact>> watch() async* {
    yield _snapshot();
    yield* _stream.stream;
  }

  List<Contact> _snapshot() {
    final list = _byId.values.toList();
    list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  void _publish() {
    if (!_stream.isClosed) _stream.add(_snapshot());
  }

  Future<void> dispose() async {
    await _eventsSub.cancel();
    await _stream.close();
  }

  // ─── Bootstrap ──────────────────────────────────────────────────────

  /// 1. Rehydrate pending contacts from the persisted queue (works offline).
  /// 2. Best-effort refresh from the server (skipped if the engine reports
  ///    the device offline).
  Future<void> bootstrap() async {
    await _rehydrateFromQueue();
    final online = await _engine.connectivity.isOnline();
    if (online) await refresh();
  }

  /// Read every queued job and reconstruct the contacts they represent.
  /// This is what makes "create offline, kill app, reopen" still display the
  /// pending contact card — without us writing a single line of separate
  /// persistence code.
  Future<void> _rehydrateFromQueue() async {
    final jobs = await _engine.allJobs();
    for (final job in jobs) {
      if (job.status == SyncJobStatus.completed) continue;
      final localId = job.payload[_Keys.localId] as String?;
      final op = job.payload[_Keys.op] as String?;
      if (localId == null || op == null) continue;

      switch (op) {
        case _Keys.opCreate:
          _byId[localId] = _contactFromPayload(
            job.payload,
            localId: localId,
            state: _stateFromJobStatus(job.status, ContactSyncState.pendingCreate),
          );
        case _Keys.opUpdate:
          // Preserve serverId from job endpoint if present (/users/{id}).
          final serverId = _parseServerId(job.endpoint);
          _byId[localId] = _contactFromPayload(
            job.payload,
            localId: localId,
            serverId: serverId,
            state: _stateFromJobStatus(job.status, ContactSyncState.pendingUpdate),
          );
        case _Keys.opDelete:
          final serverId = _parseServerId(job.endpoint);
          _byId[localId] = Contact(
            id: localId,
            serverId: serverId,
            name: '(pending delete)',
            email: '',
            syncState: _stateFromJobStatus(job.status, ContactSyncState.pendingDelete),
          );
      }
    }
    _publish();
  }

  // ─── Reads ──────────────────────────────────────────────────────────

  /// Pull the user list from the server using the same `SyncApiClient` the
  /// engine uses for queued writes.
  Future<void> refresh() async {
    final response = await _engine.apiClient.execute(SyncJob(
      id: 'transient-read',
      method: HttpMethod.get,
      endpoint: '/users',
      payload: const {},
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    ));
    if (!response.isSuccess) return;
    final body = response.body;
    if (body is! List) return;
    for (final entry in body) {
      if (entry is! Map) continue;
      final c = Contact.fromApiBody(Map<String, dynamic>.from(entry));
      // Don't clobber a local pending edit / delete with the server copy.
      final existing = _byId[c.id];
      if (existing != null && existing.isPending) continue;
      _byId[c.id] = c;
    }
    _publish();
  }

  // ─── Writes (all go through the engine) ─────────────────────────────

  Future<Contact> create({
    required String name,
    required String email,
    String? phone,
    String? website,
  }) async {
    final draft = Contact(
      id: _newLocalId(),
      name: name,
      email: email,
      phone: phone,
      website: website,
      syncState: ContactSyncState.pendingCreate,
    );
    _byId[draft.id] = draft;
    _publish();

    await _engine.enqueue(
      method: HttpMethod.post,
      endpoint: '/users',
      payload: {
        ...draft.toApiPayload(),
        _Keys.localId: draft.id,
        _Keys.op: _Keys.opCreate,
      },
    );
    return draft;
  }

  Future<Contact> update(Contact updated) async {
    final marked = updated.copyWith(syncState: ContactSyncState.pendingUpdate);
    _byId[marked.id] = marked;
    _publish();

    await _engine.enqueue(
      method: HttpMethod.put,
      endpoint: updated.serverId != null
          ? '/users/${updated.serverId}'
          : '/users',
      payload: {
        ...updated.toApiPayload(),
        _Keys.localId: updated.id,
        _Keys.op: _Keys.opUpdate,
      },
    );
    return marked;
  }

  Future<void> delete(Contact contact) async {
    if (contact.serverId == null) {
      // Never made it to the server — drop locally and remove any
      // pending create-job for it.
      _byId.remove(contact.id);
      _publish();
      final jobs = await _engine.allJobs();
      for (final job in jobs) {
        if (job.payload[_Keys.localId] == contact.id) {
          await _engine.remove(job.id);
        }
      }
      return;
    }

    _byId[contact.id] =
        contact.copyWith(syncState: ContactSyncState.pendingDelete);
    _publish();

    await _engine.enqueue(
      method: HttpMethod.delete,
      endpoint: '/users/${contact.serverId}',
      payload: {
        _Keys.localId: contact.id,
        _Keys.op: _Keys.opDelete,
      },
    );
  }

  // ─── Sync-event reconciliation ──────────────────────────────────────

  Future<void> _onSyncEvent(SyncEvent event) async {
    switch (event) {
      case JobSucceeded(:final job):
        final localId = job.payload[_Keys.localId] as String?;
        final op = job.payload[_Keys.op] as String?;
        if (localId == null || op == null) return;

        if (op == _Keys.opDelete) {
          _byId.remove(localId);
        } else {
          final local = _byId[localId];
          if (local != null) {
            _byId[localId] = local.copyWith(syncState: ContactSyncState.synced);
          }
        }
        _publish();

      case JobFailed(:final job, :final willRetry):
        if (willRetry) return;
        final localId = job.payload[_Keys.localId] as String?;
        if (localId == null) return;
        final local = _byId[localId];
        if (local == null) return;
        _byId[localId] = local.copyWith(syncState: ContactSyncState.failed);
        _publish();

      case ConnectivityRestored():
        // Pull fresh server data — the engine has already auto-rearmed any
        // failed-because-offline jobs.
        unawaited(refresh());

      default:
        return;
    }
  }

  // ─── Helpers ────────────────────────────────────────────────────────

  /// Client-side id generator. Microsecond timestamp + counter is plenty
  /// for a demo and keeps the example free of extra dependencies.
  static int _idCounter = 0;
  String _newLocalId() =>
      'local-${DateTime.now().microsecondsSinceEpoch}-${_idCounter++}';

  Contact _contactFromPayload(
    Map<String, dynamic> payload, {
    required String localId,
    int? serverId,
    required ContactSyncState state,
  }) {
    return Contact(
      id: localId,
      serverId: serverId ?? (payload['id'] as num?)?.toInt(),
      name: payload['name'] as String? ?? '',
      username: payload['username'] as String?,
      email: payload['email'] as String? ?? '',
      phone: payload['phone'] as String?,
      website: payload['website'] as String?,
      syncState: state,
    );
  }

  int? _parseServerId(String endpoint) {
    // /users/{id}
    final parts = endpoint.split('/');
    if (parts.length < 3) return null;
    return int.tryParse(parts.last);
  }

  ContactSyncState _stateFromJobStatus(
    SyncJobStatus status,
    ContactSyncState pendingDefault,
  ) {
    return switch (status) {
      SyncJobStatus.failed => ContactSyncState.failed,
      SyncJobStatus.conflict => ContactSyncState.failed,
      _ => pendingDefault,
    };
  }
}
