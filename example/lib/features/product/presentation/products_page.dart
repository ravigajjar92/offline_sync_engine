import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme.dart';
import '../domain/product.dart';
import '../product_providers.dart';
import 'widgets/product_card.dart';

/// Status filter chips shown above the list.
enum ProductFilter { all, pending, uploading, retryingOrFailed, completed }

final _searchProvider = StateProvider<String>((ref) => '');
final _filterProvider =
    StateProvider<ProductFilter>((ref) => ProductFilter.all);

class ProductsPage extends ConsumerWidget {
  const ProductsPage({super.key});

  bool _matches(Product p, String query, ProductFilter filter) {
    final q = query.trim().toLowerCase();
    final matchesQuery = q.isEmpty ||
        p.title.toLowerCase().contains(q) ||
        p.categoryName.toLowerCase().contains(q) ||
        p.price.toStringAsFixed(2).contains(q);
    final matchesFilter = switch (filter) {
      ProductFilter.all => true,
      ProductFilter.pending => p.isPending,
      ProductFilter.uploading =>
        p.syncState == ProductSyncState.waitingUpload,
      ProductFilter.retryingOrFailed =>
        p.syncState == ProductSyncState.failed,
      ProductFilter.completed => p.syncState == ProductSyncState.synced,
    };
    return matchesQuery && matchesFilter;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final productsAsync = ref.watch(productsProvider);
    final repo = ref.watch(productRepositoryProvider);
    final query = ref.watch(_searchProvider);
    final filter = ref.watch(_filterProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('SyncStore')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'add-product',
        onPressed: () => context.push('/product/add'),
        icon: const Icon(Icons.add),
        label: const Text('Product'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: TextField(
              onChanged: (v) => ref.read(_searchProvider.notifier).state = v,
              decoration: InputDecoration(
                hintText: 'Search title, category, price…',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 46,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: [
                for (final f in ProductFilter.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      label: Text(switch (f) {
                        ProductFilter.all => 'All',
                        ProductFilter.pending => 'Pending',
                        ProductFilter.uploading => 'Uploading',
                        ProductFilter.retryingOrFailed => 'Failed',
                        ProductFilter.completed => 'Synced',
                      }),
                      selected: filter == f,
                      onSelected: (_) =>
                          ref.read(_filterProvider.notifier).state = f,
                    ),
                  ),
              ],
            ),
          ),
          if (repo != null)
            ValueListenableBuilder<String?>(
              valueListenable: repo.refreshError,
              builder: (_, error, __) => error == null
                  ? const SizedBox.shrink()
                  : MaterialBanner(
                      backgroundColor:
                          StatusPalette.failed.withValues(alpha: 0.1),
                      content: Text(
                        'Could not load products: $error',
                        style: const TextStyle(fontSize: 13),
                      ),
                      leading: const Icon(Icons.error_outline,
                          color: StatusPalette.failed),
                      actions: [
                        TextButton(
                          onPressed: repo.refresh,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
            ),
          Expanded(
            child: productsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
              data: (products) {
                final visible = products
                    .where((p) => _matches(p, query, filter))
                    .toList();
                if (visible.isEmpty) {
                  return const _EmptyState();
                }
                return RefreshIndicator(
                  onRefresh: () async => repo?.refresh(),
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: visible.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) => ProductCard(product: visible[i])
                        .animate()
                        .fadeIn(duration: 200.ms, delay: (i * 25).ms),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        const SizedBox(height: 80),
        Icon(Icons.inventory_2_outlined,
            size: 84, color: Colors.black.withValues(alpha: 0.2)),
        const SizedBox(height: 16),
        Text('No products',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        const Text(
          'Add a product — try it offline to watch the queue work.\n'
          'Pull down to refresh from the server.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.black54),
        ),
      ],
    );
  }
}
