import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';

/// Live demo knobs. The engine holds delegating classifier / resolver
/// instances that consult this object on every decision, so flipping a
/// switch here changes engine behavior instantly — no engine rebuild.
class LabSettings extends ChangeNotifier {
  bool _aggressiveRetries = false;
  ConflictStrategy _conflictStrategy = ConflictStrategy.lastWriteWins;
  bool _manualConflicts = false;
  bool _sha256Enabled = false;
  double _flakeRate = 0;

  /// When true, EVERY failure reason is retried (even validation / 401) —
  /// demonstrates swapping the RetryClassifier policy at runtime.
  bool get aggressiveRetries => _aggressiveRetries;
  set aggressiveRetries(bool v) {
    _aggressiveRetries = v;
    notifyListeners();
  }

  /// Which built-in strategy the delegating resolver applies.
  ConflictStrategy get conflictStrategy => _conflictStrategy;
  set conflictStrategy(ConflictStrategy v) {
    _conflictStrategy = v;
    _manualConflicts = false;
    notifyListeners();
  }

  /// When true the resolver returns [ConflictDecision.manual] — jobs park in
  /// `conflict` status awaiting the app.
  bool get manualConflicts => _manualConflicts;
  set manualConflicts(bool v) {
    _manualConflicts = v;
    notifyListeners();
  }

  /// Attach a SHA-256 integrity hash to image uploads.
  bool get sha256Enabled => _sha256Enabled;
  set sha256Enabled(bool v) {
    _sha256Enabled = v;
    notifyListeners();
  }

  /// Probability [0..1] that an outbound request fails with a simulated 500.
  double get flakeRate => _flakeRate;
  set flakeRate(double v) {
    _flakeRate = v;
    notifyListeners();
  }
}

/// RetryClassifier that consults [LabSettings.aggressiveRetries] live.
class LabRetryClassifier implements RetryClassifier {
  LabRetryClassifier(this._lab);
  final LabSettings _lab;
  static const _base = DefaultRetryClassifier();

  @override
  bool canAutoRetry(FailureReason reason) =>
      _lab.aggressiveRetries || _base.canAutoRetry(reason);
}

/// ConflictResolver that consults [LabSettings] live: either one of the
/// three built-in strategies, or `manual` to park jobs in conflict status.
class LabConflictResolver implements ConflictResolver {
  LabConflictResolver(this._lab);
  final LabSettings _lab;

  @override
  ConflictDecision resolve({
    required SyncJob localJob,
    required Map<String, dynamic>? serverState,
  }) {
    if (_lab.manualConflicts) return ConflictDecision.manual;
    return ConflictResolver.fromStrategy(_lab.conflictStrategy)
        .resolve(localJob: localJob, serverState: serverState);
  }
}

/// Injects simulated flakiness ahead of the real transport.
class FlakyClientDecorator {
  FlakyClientDecorator(this._lab);
  final LabSettings _lab;
  final _rng = Random();

  SyncResponse? maybeFail() {
    if (_lab.flakeRate > 0 && _rng.nextDouble() < _lab.flakeRate) {
      return const SyncResponse.failure(
        error: 'Simulated transient 500 (flakiness lab)',
        statusCode: 500,
        failureReason: FailureReason.serverError,
      );
    }
    return null;
  }
}
