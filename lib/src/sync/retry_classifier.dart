import 'package:meta/meta.dart';

import '../models/failure_reason.dart';

/// Decides whether a job that failed for a given [FailureReason] should
/// remain eligible for further automatic retries.
///
/// The contract is intentionally minimal: one boolean per reason. For more
/// nuanced policies (e.g. "retry 401 once after a token refresh"), wrap the
/// classifier in your own implementation.
abstract class RetryClassifier {
  bool canAutoRetry(FailureReason reason);
}

/// Default policy used by [OfflineSyncConfig]. Mirrors the table:
///
/// | Reason          | Auto retry? |
/// |-----------------|-------------|
/// | noConnection    | yes         |
/// | timeout         | yes         |
/// | serverError     | yes         |
/// | rateLimited     | yes         |
/// | unauthorized    | no — needs token refresh                                |
/// | forbidden       | no                                                      |
/// | notFound        | no                                                      |
/// | validation      | no                                                      |
/// | conflict        | no — handled by [ConflictResolver]                      |
/// | unknown         | no — caller can opt in via a custom classifier          |
@immutable
class DefaultRetryClassifier implements RetryClassifier {
  const DefaultRetryClassifier();

  @override
  bool canAutoRetry(FailureReason reason) => switch (reason) {
        FailureReason.noConnection ||
        FailureReason.timeout ||
        FailureReason.serverError ||
        FailureReason.rateLimited =>
          true,
        FailureReason.unauthorized ||
        FailureReason.forbidden ||
        FailureReason.notFound ||
        FailureReason.validation ||
        FailureReason.conflict ||
        FailureReason.unknown =>
          false,
      };
}

/// Function-based classifier — handy for one-off overrides in tests / app
/// code without subclassing.
class CallbackRetryClassifier implements RetryClassifier {
  CallbackRetryClassifier(this._fn);
  final bool Function(FailureReason) _fn;

  @override
  bool canAutoRetry(FailureReason reason) => _fn(reason);
}
