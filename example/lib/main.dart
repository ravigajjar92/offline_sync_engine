import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'features/auth/token_store.dart';
import 'features/product/data/product_cache.dart';
import 'features/product/product_providers.dart';
import 'shared/engine_service.dart';
import 'shared/lab_settings.dart';

/// SyncStore — offline-first inventory management demo for
/// `offline_sync_engine`.
///
/// Bootstrap creates the objects that must OUTLIVE engine rebuilds (product
/// cache, token store, lab settings); the engine itself is built lazily by
/// [EngineService] so Settings can dispose + re-initialize it at runtime.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final cache = ProductCache(
    path: kIsWeb
        ? null
        : '${(await getApplicationDocumentsDirectory()).path}'
            '/syncstore_products.json',
  );
  await cache.load();

  runApp(
    ProviderScope(
      overrides: [
        productCacheProvider.overrideWithValue(cache),
        tokenStoreProvider.overrideWithValue(TokenStore()),
        labSettingsProvider.overrideWithValue(LabSettings()),
      ],
      child: const SyncStoreApp(),
    ),
  );
}
