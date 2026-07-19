import 'package:flutter/material.dart';

import '../../../../core/theme.dart';
import '../../domain/product.dart';

class SyncBadge extends StatelessWidget {
  const SyncBadge({super.key, required this.state});
  final ProductSyncState state;

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = switch (state) {
      ProductSyncState.synced =>
        ('Synced', StatusPalette.success, Icons.cloud_done),
      ProductSyncState.waitingUpload => (
          'Uploading image',
          StatusPalette.processing,
          Icons.cloud_upload
        ),
      ProductSyncState.pendingCreate =>
        ('Pending sync', StatusPalette.pending, Icons.schedule),
      ProductSyncState.pendingUpdate =>
        ('Pending update', StatusPalette.pending, Icons.edit_note),
      ProductSyncState.pendingDelete =>
        ('Pending delete', StatusPalette.pending, Icons.delete_sweep),
      ProductSyncState.failed =>
        ('Failed', StatusPalette.failed, Icons.error_outline),
    };

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: Container(
        key: ValueKey(state),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 11, color: color),
            const SizedBox(width: 4),
            Text(label,
                style: TextStyle(
                    color: color, fontSize: 10.5, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}
