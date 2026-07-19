import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/engine_service.dart';
import 'data/product_cache.dart';
import 'data/product_repository.dart';
import 'domain/product.dart';

/// Overridden in main() — the cache outlives engine rebuilds.
final productCacheProvider = Provider<ProductCache>(
  (ref) => throw UnimplementedError('override in main'),
);

/// Recreated whenever the engine is rebuilt (Settings → apply); the cache
/// and its data persist across generations.
final productRepositoryProvider = Provider<ProductRepository?>((ref) {
  final bundle = ref.watch(engineServiceProvider).valueOrNull;
  if (bundle == null) return null;
  final repo = ProductRepository(
    engine: bundle.engine,
    cache: ref.watch(productCacheProvider),
    lab: ref.watch(labSettingsProvider),
  );
  ref.onDispose(repo.dispose);
  // Fire-and-forget: rehydrate + initial fetch.
  Future.microtask(repo.bootstrap);
  return repo;
});

final productsProvider = StreamProvider<List<Product>>((ref) {
  final repo = ref.watch(productRepositoryProvider);
  if (repo == null) return const Stream.empty();
  return repo.watch();
});
