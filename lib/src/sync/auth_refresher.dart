/// Optional hook the engine calls when a job fails with
/// [FailureReason.unauthorized].
///
/// Implement this to wire token-refresh into the sync loop: when a queued
/// request gets a 401, the engine calls [refresh]. If you successfully
/// renewed the token, return `true` — the engine retries the same request
/// once without counting against the retry budget. Returning `false` leaves
/// the job in `failed` status (caller must re-login and explicitly retry).
abstract class AuthRefresher {
  /// Attempt to refresh credentials. Must not throw — return `false` on
  /// any failure path so the engine can mark the job failed cleanly.
  Future<bool> refresh();
}
