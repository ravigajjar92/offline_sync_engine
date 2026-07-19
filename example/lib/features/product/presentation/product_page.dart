import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/snack.dart';
import '../domain/product.dart';
import '../product_providers.dart';
import 'widgets/sync_badge.dart';

class ProductPage extends ConsumerWidget {
  const ProductPage({super.key, required this.localId});
  final String localId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final products =
        ref.watch(productsProvider).valueOrNull ?? const <Product>[];
    final product = products.where((p) => p.localId == localId).firstOrNull;

    if (product == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Product no longer exists.')),
      );
    }

    final df = DateFormat('d MMM y, HH:mm');
    final repo = ref.read(productRepositoryProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(product.title, maxLines: 1),
        actions: [
          IconButton(
            tooltip: 'Rename (PATCH)',
            icon: const Icon(Icons.drive_file_rename_outline),
            onPressed: () => _renameDialog(context, ref, product),
          ),
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => context.push('/product/${product.localId}/edit'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (product.imageUrl != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: CachedNetworkImage(
                imageUrl: product.imageUrl!,
                height: 220,
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) =>
                    const SizedBox(height: 120, child: Icon(Icons.broken_image)),
              ),
            ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text(product.title,
                    style: Theme.of(context).textTheme.titleLarge),
              ),
              SyncBadge(state: product.syncState),
            ],
          ),
          const SizedBox(height: 6),
          Text('\$${product.price.toStringAsFixed(2)} · ${product.categoryName}',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(color: Theme.of(context).colorScheme.primary)),
          const SizedBox(height: 12),
          Text(product.description),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _meta('Local id', product.localId),
                  _meta('Server id', '${product.serverId ?? '— not synced yet'}'),
                  _meta('Created', df.format(product.createdAt)),
                  _meta('Updated', df.format(product.updatedAt)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  title: const Text('Delete product?'),
                  content: Text(
                      '"${product.title}" will be removed and a DELETE '
                      'request queued for the server.'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dialogContext, false),
                        child: const Text('Cancel')),
                    FilledButton.tonal(
                        onPressed: () => Navigator.pop(dialogContext, true),
                        child: const Text('Delete')),
                  ],
                ),
              );
              if (ok != true || !context.mounted) return;
              await repo?.delete(product);
              if (context.mounted) {
                Snack.warning(context, 'Deleted — DELETE queued');
                context.pop();
              }
            },
            icon: const Icon(Icons.delete_outline),
            label: const Text('Delete product'),
          ),
        ],
      ),
    );
  }

  Widget _meta(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
                width: 90,
                child: Text(label,
                    style:
                        const TextStyle(fontSize: 12, color: Colors.black54))),
            Expanded(child: Text(value, style: const TextStyle(fontSize: 13))),
          ],
        ),
      );

  Future<void> _renameDialog(
      BuildContext context, WidgetRef ref, Product product) async {
    final controller = TextEditingController(text: product.title);
    final newTitle = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Rename product'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            helperText: 'Sent as an HTTP PATCH (partial update)',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('Rename')),
        ],
      ),
    );
    if (newTitle == null || newTitle.isEmpty || newTitle == product.title) {
      return;
    }
    await ref.read(productRepositoryProvider)?.renameTitle(product, newTitle);
    if (context.mounted) Snack.info(context, 'PATCH queued');
  }
}
