import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';
import 'package:syncstore/app.dart';
import 'package:syncstore/features/auth/token_store.dart';
import 'package:syncstore/features/product/data/product_cache.dart';
import 'package:syncstore/features/product/product_providers.dart';
import 'package:syncstore/shared/engine_service.dart';
import 'package:syncstore/shared/lab_settings.dart';

void main() {
  testWidgets('app boots; all four tabs render', (tester) async {
    final cache = ProductCache(path: null);
    await cache.load();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          productCacheProvider.overrideWithValue(cache),
          tokenStoreProvider.overrideWithValue(TokenStore()),
          labSettingsProvider.overrideWithValue(LabSettings()),
          // Avoid Isar + path_provider in widget tests.
          storageFactoryProvider.overrideWithValue(
              () async => InMemoryStorageProvider()),
        ],
        child: const SyncStoreApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Products'), findsOneWidget);
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Queue'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);

    // Navigate to Dashboard.
    await tester.tap(find.text('Dashboard'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Sync Dashboard'), findsOneWidget);

    // Queue Inspector.
    await tester.tap(find.text('Queue'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Queue Inspector'), findsOneWidget);
  });
}
