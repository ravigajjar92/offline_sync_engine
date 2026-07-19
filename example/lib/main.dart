import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'features/contacts/data/contact_repository.dart';
import 'features/contacts/providers/contact_providers.dart';
import 'shared/providers.dart';
import 'toggleable_api_client.dart';

/// Bootstrap: spin up the engine, hand it to a [ContactRepository] that uses
/// **only** the offline_sync_engine package, then expose everything to the
/// app via Riverpod.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final api = ToggleableApiClient(
    HttpSyncClient(baseUrl: Uri.parse('https://jsonplaceholder.typicode.com')),
  );

  // Queue persistence: Isar on every platform that ships the native binary
  // (Android, iOS, macOS, Windows, Linux). Web falls back to in-memory.
  final StorageProvider queueStorage = kIsWeb
      ? InMemoryStorageProvider()
      : IsarStorageProvider(
          directory: (await getApplicationDocumentsDirectory()).path,
        );

  // No `connectivity:` arg → engine builds the default ConnectivityPlusMonitor
  // which watches the real OS connectivity state. Banner reflects actual
  // wifi / cellular status; reconnect-retry fires on real transitions.
  final engine = await OfflineSyncEngine.initialize(
    config: const OfflineSyncConfig(
      maxRetries: 4,
      retryDelay: Duration(milliseconds: 800),
      autoSync: true,
      syncOnConnectivity: true,
      loggingEnabled: true,
      strategy: ConflictStrategy.lastWriteWins,
    ),
    storage: queueStorage,
    apiClient: api,
  );

  final repo = ContactRepository(engine: engine);
  await repo.bootstrap();

  runApp(
    ProviderScope(
      overrides: [
        engineHandlesProvider.overrideWithValue(
          EngineHandles(api: api, engine: engine),
        ),
        contactRepositoryProvider.overrideWithValue(repo),
      ],
      child: const CrmApp(),
    ),
  );
}
