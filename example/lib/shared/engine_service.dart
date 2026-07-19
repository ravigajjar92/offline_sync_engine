import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';
import 'package:path_provider/path_provider.dart';

import '../features/auth/authed_client.dart';
import '../features/auth/platzi_auth.dart';
import '../features/auth/token_store.dart';
import 'lab_settings.dart';

const kPlatziBase = 'https://api.escuelajs.co/api/v1';

/// Everything the app needs from one engine generation.
class EngineBundle {
  EngineBundle({
    required this.engine,
    required this.config,
    required this.auth,
    required this.refresher,
  });

  final OfflineSyncEngine engine;
  final OfflineSyncConfig config;
  final PlatziAuthService auth;
  final PlatziAuthRefresher refresher;
}

/// User-tunable subset of [OfflineSyncConfig] shown in Settings. Changing
/// any of these requires an engine rebuild ([EngineService.rebuild]) because
/// config is bound at initialize time — the rebuild itself demonstrates the
/// dispose() → initialize() lifecycle.
class EngineSettings {
  const EngineSettings({
    this.maxRetries = 4,
    this.retryDelay = const Duration(milliseconds: 800),
    this.autoSync = true,
    this.syncOnConnectivity = true,
    this.retryFailedOnReconnect = true,
    this.loggingEnabled = true,
  });

  final int maxRetries;
  final Duration retryDelay;
  final bool autoSync;
  final bool syncOnConnectivity;
  final bool retryFailedOnReconnect;
  final bool loggingEnabled;

  EngineSettings copyWith({
    int? maxRetries,
    Duration? retryDelay,
    bool? autoSync,
    bool? syncOnConnectivity,
    bool? retryFailedOnReconnect,
    bool? loggingEnabled,
  }) =>
      EngineSettings(
        maxRetries: maxRetries ?? this.maxRetries,
        retryDelay: retryDelay ?? this.retryDelay,
        autoSync: autoSync ?? this.autoSync,
        syncOnConnectivity: syncOnConnectivity ?? this.syncOnConnectivity,
        retryFailedOnReconnect:
            retryFailedOnReconnect ?? this.retryFailedOnReconnect,
        loggingEnabled: loggingEnabled ?? this.loggingEnabled,
      );
}

/// Overridden in main().
final tokenStoreProvider = Provider<TokenStore>(
  (ref) => throw UnimplementedError('override in main'),
);
final labSettingsProvider = Provider<LabSettings>(
  (ref) => throw UnimplementedError('override in main'),
);

/// Test hook: when overridden, [EngineService] uses this storage factory
/// instead of Isar-on-documents-dir (which needs platform channels).
final storageFactoryProvider =
    Provider<Future<StorageProvider> Function()?>((ref) => null);

final engineSettingsProvider =
    NotifierProvider<EngineSettingsNotifier, EngineSettings>(
        EngineSettingsNotifier.new);

class EngineSettingsNotifier extends Notifier<EngineSettings> {
  @override
  EngineSettings build() => const EngineSettings();

  /// Update settings AND rebuild the engine with them.
  Future<void> apply(EngineSettings next) async {
    state = next;
    await ref.read(engineServiceProvider.notifier).rebuild();
  }
}

final engineServiceProvider =
    AsyncNotifierProvider<EngineService, EngineBundle>(EngineService.new);

class EngineService extends AsyncNotifier<EngineBundle> {
  @override
  Future<EngineBundle> build() => _create();

  Future<EngineBundle> _create() async {
    final lab = ref.read(labSettingsProvider);
    final tokens = ref.read(tokenStoreProvider);
    final settings = ref.read(engineSettingsProvider);

    final raw = HttpSyncClient(baseUrl: Uri.parse(kPlatziBase));
    final auth = PlatziAuthService(client: raw, tokens: tokens);
    final refresher = PlatziAuthRefresher(auth);
    final apiClient =
        AuthedApiClient(inner: raw, tokens: tokens, lab: lab);

    final storageFactory = ref.read(storageFactoryProvider);
    final StorageProvider storage = storageFactory != null
        ? await storageFactory()
        : kIsWeb
            ? InMemoryStorageProvider()
            : IsarStorageProvider(
                directory: (await getApplicationDocumentsDirectory()).path,
                name: 'syncstore',
              );

    final config = OfflineSyncConfig(
      maxRetries: settings.maxRetries,
      retryDelay: settings.retryDelay,
      autoSync: settings.autoSync,
      syncOnConnectivity: settings.syncOnConnectivity,
      retryFailedOnReconnect: settings.retryFailedOnReconnect,
      loggingEnabled: settings.loggingEnabled,
      retryClassifier: LabRetryClassifier(lab),
      conflictResolver: LabConflictResolver(lab),
      authRefresher: refresher,
    );

    final engine = await OfflineSyncEngine.initialize(
      config: config,
      storage: storage,
      apiClient: apiClient,
    );

    return EngineBundle(
      engine: engine,
      config: config,
      auth: auth,
      refresher: refresher,
    );
  }

  /// Live re-init: dispose the old engine (closes Isar, cancels
  /// subscriptions), then build a fresh one with the current settings.
  /// The persisted queue survives — it's on disk.
  Future<void> rebuild() async {
    final old = state.valueOrNull;
    state = const AsyncLoading();
    if (old != null) {
      await old.engine.dispose();
    }
    state = AsyncData(await _create());
  }
}