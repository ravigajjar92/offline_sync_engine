/// Why a [SyncJob] last failed.
///
/// Captured by the engine so retry decisions can be made intelligently:
/// transient network failures are worth retrying; an HTTP 400 (bad payload)
/// is not. Consult [RetryClassifier] for the policy that maps reasons to
/// retry eligibility.
enum FailureReason {
  /// Device has no network connectivity, or the request never reached the
  /// server (socket exception, DNS failure, etc.).
  noConnection,

  /// Request was sent but the response never arrived in time.
  timeout,

  /// HTTP 5xx — server fault, almost always transient.
  serverError,

  /// HTTP 429 — server asked us to slow down.
  rateLimited,

  /// HTTP 401 — credentials are missing or expired.
  unauthorized,

  /// HTTP 403 — the user is authenticated but not permitted.
  forbidden,

  /// HTTP 404 — the target resource is gone.
  notFound,

  /// HTTP 400 / 422 — payload was rejected as invalid.
  validation,

  /// HTTP 409 — server detected a state conflict. Usually handled by the
  /// [ConflictResolver] flow, not by retry.
  conflict,

  /// Catch-all for failures that don't map cleanly to any of the above.
  unknown;

  static FailureReason fromName(String value) =>
      FailureReason.values.firstWhere(
        (r) => r.name == value,
        orElse: () => FailureReason.unknown,
      );

  /// Best-effort mapping from an HTTP status code. Used by [HttpSyncClient]
  /// and may be reused by custom transports.
  static FailureReason fromStatusCode(int code) {
    if (code == 408) return FailureReason.timeout;
    if (code == 429) return FailureReason.rateLimited;
    if (code == 401) return FailureReason.unauthorized;
    if (code == 403) return FailureReason.forbidden;
    if (code == 404) return FailureReason.notFound;
    if (code == 409) return FailureReason.conflict;
    if (code >= 500 && code < 600) return FailureReason.serverError;
    if (code >= 400 && code < 500) return FailureReason.validation;
    return FailureReason.unknown;
  }
}
