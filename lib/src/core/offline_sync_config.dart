import 'package:meta/meta.dart';

import '../models/conflict_strategy.dart';
import '../sync/auth_refresher.dart';
import '../sync/retry_classifier.dart';

/// Tunable behavior of the offline sync engine.
///
/// All fields have sensible defaults. Pass an instance to `OfflineSync.initialize`.
@immutable
class OfflineSyncConfig {
  /// Hard cap on retry attempts AFTER the initial try. Default `5`.
  ///
  /// With the default exponential-backoff [retryDelay] of 2s, a fully failing
  /// job is given up after roughly 2 + 4 + 8 + 16 + 32 = 62 seconds.
  final int maxRetries;

  /// Base interval used in `delay = retryDelay * 2^retryCount`.
  final Duration retryDelay;

  /// When `true`, sync is triggered automatically after [enqueue] and
  /// connectivity transitions.
  final bool autoSync;

  /// When `true`, the engine triggers sync whenever connectivity is restored
  /// (only if [autoSync] is also `true`).
  final bool syncOnConnectivity;

  /// Verbose console logs. Off by default.
  final bool loggingEnabled;

  /// Strategy used when the server reports a conflict.
  final ConflictStrategy strategy;

  /// Decides which [FailureReason]s remain eligible for automatic retry.
  /// Defaults to [DefaultRetryClassifier].
  final RetryClassifier retryClassifier;

  /// When the device transitions offline → online, automatically retry every
  /// failed job whose last `failureReason` was a transient connectivity issue
  /// ([FailureReason.noConnection] or [FailureReason.timeout]). The retry
  /// counter is reset because the cause of failure is presumed resolved.
  final bool retryFailedOnReconnect;

  /// Optional hook for refreshing credentials when a job fails with
  /// [FailureReason.unauthorized]. If supplied and `refresh()` returns
  /// `true`, the engine retries the same request once without counting it
  /// against the retry budget.
  final AuthRefresher? authRefresher;

  const OfflineSyncConfig({
    this.maxRetries = 5,
    this.retryDelay = const Duration(seconds: 2),
    this.autoSync = true,
    this.syncOnConnectivity = true,
    this.loggingEnabled = false,
    this.strategy = ConflictStrategy.lastWriteWins,
    this.retryClassifier = const DefaultRetryClassifier(),
    this.retryFailedOnReconnect = true,
    this.authRefresher,
  }) : assert(maxRetries >= 0, 'maxRetries must be >= 0');

  OfflineSyncConfig copyWith({
    int? maxRetries,
    Duration? retryDelay,
    bool? autoSync,
    bool? syncOnConnectivity,
    bool? loggingEnabled,
    ConflictStrategy? strategy,
    RetryClassifier? retryClassifier,
    bool? retryFailedOnReconnect,
    AuthRefresher? authRefresher,
  }) {
    return OfflineSyncConfig(
      maxRetries: maxRetries ?? this.maxRetries,
      retryDelay: retryDelay ?? this.retryDelay,
      autoSync: autoSync ?? this.autoSync,
      syncOnConnectivity: syncOnConnectivity ?? this.syncOnConnectivity,
      loggingEnabled: loggingEnabled ?? this.loggingEnabled,
      strategy: strategy ?? this.strategy,
      retryClassifier: retryClassifier ?? this.retryClassifier,
      retryFailedOnReconnect:
          retryFailedOnReconnect ?? this.retryFailedOnReconnect,
      authRefresher: authRefresher ?? this.authRefresher,
    );
  }
}
