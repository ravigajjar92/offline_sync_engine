import 'dart:math';

import 'package:offline_sync_engine/offline_sync_engine.dart';

/// Wraps a real [SyncApiClient] so the demo can simulate going offline /
/// flaky without actually pulling down the network.
///
/// In production you would not need this — you'd just use [HttpSyncClient]
/// (or whichever transport you prefer) directly.
class ToggleableApiClient implements SyncApiClient {
  ToggleableApiClient(this._delegate);

  final SyncApiClient _delegate;
  final _rng = Random();

  /// When `false`, every call short-circuits to a "no connection" failure
  /// (mimics the device being offline).
  bool online = true;

  /// Probability that an online request fails with a transient 5xx-style
  /// error — lets you watch the retry/backoff machinery work without
  /// waiting for the real backend to misbehave.
  double flakeRate = 0.0;

  @override
  Future<SyncResponse> execute(SyncJob job) async {
    if (!online) {
      // Pretend the request never left the device.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      return const SyncResponse.failure(error: 'Offline (simulated)');
    }
    if (flakeRate > 0 && _rng.nextDouble() < flakeRate) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      return const SyncResponse.failure(
        error: 'Simulated transient 500',
        statusCode: 500,
      );
    }
    return _delegate.execute(job);
  }
}
