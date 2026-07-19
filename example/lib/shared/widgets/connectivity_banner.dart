import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../providers.dart';

/// Four-state banner: Offline (red) / Synchronizing (blue) /
/// Retrying (orange) / Online (green).
class ConnectivityBanner extends ConsumerWidget {
  const ConnectivityBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(isOnlineProvider);
    final syncing = ref.watch(isSyncingProvider);
    final retrying = ref.watch(queueStatsProvider).anyRetrying;

    final (label, color, icon) = !online
        ? (
            'Offline — changes queue and sync on reconnect',
            StatusPalette.offline,
            Icons.cloud_off_outlined
          )
        : syncing
            ? ('Synchronizing…', StatusPalette.syncing, Icons.sync)
            : retrying
                ? (
                    'Retrying failed requests…',
                    StatusPalette.pending,
                    Icons.replay
                  )
                : ('Online', StatusPalette.online, Icons.cloud_done_outlined);

    return Material(
      color: color.withValues(alpha: 0.14),
      child: SafeArea(
        bottom: false,
        child: AnimatedSize(
          duration: const Duration(milliseconds: 220),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: color,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
