import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../domain/product.dart';
import 'sync_badge.dart';

class ProductCard extends StatelessWidget {
  const ProductCard({super.key, required this.product});
  final Product product;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final deleting = product.syncState == ProductSyncState.pendingDelete;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Opacity(
        opacity: deleting ? 0.5 : 1,
        child: InkWell(
          onTap: () => context.push('/product/${product.localId}'),
          child: Row(
            children: [
              _Thumb(product: product),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        product.categoryName,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: Colors.grey.shade600),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Text(
                            '\$${product.price.toStringAsFixed(2)}',
                            style: theme.textTheme.titleSmall?.copyWith(
                                color: theme.colorScheme.primary,
                                fontWeight: FontWeight.w700),
                          ),
                          const Spacer(),
                          SyncBadge(state: product.syncState),
                          const SizedBox(width: 10),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.product});
  final Product product;

  @override
  Widget build(BuildContext context) {
    const size = 76.0;
    Widget placeholder(IconData icon) => Container(
          width: size,
          height: size,
          color: Colors.grey.shade200,
          child: Icon(icon, color: Colors.grey.shade500),
        );

    if (product.localImagePath != null) {
      return Image.file(
        File(product.localImagePath!),
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => placeholder(Icons.broken_image_outlined),
      );
    }
    if (product.imageUrl != null) {
      return CachedNetworkImage(
        imageUrl: product.imageUrl!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        placeholder: (_, __) => placeholder(Icons.image_outlined),
        errorWidget: (_, __, ___) => placeholder(Icons.broken_image_outlined),
      );
    }
    return placeholder(Icons.inventory_2_outlined);
  }
}
