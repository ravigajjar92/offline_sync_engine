import 'package:offline_sync_engine/offline_sync_engine.dart';

import 'token_store.dart';

/// Talks to Platzi Fake Store's real auth endpoints using the package's own
/// transport ([HttpSyncClient]) via transient jobs — no extra HTTP library.
///
/// Demo account (provided by Platzi): `john@mail.com` / `changeme`.
class PlatziAuthService {
  PlatziAuthService({required HttpSyncClient client, required this.tokens})
      : _client = client;

  final HttpSyncClient _client;
  final TokenStore tokens;

  SyncJob _job(String endpoint, Map<String, dynamic> payload) => SyncJob(
        id: 'transient-auth',
        endpoint: endpoint,
        method: HttpMethod.post,
        payload: payload,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

  /// Real login. Returns an error message, or null on success.
  Future<String?> login(String email, String password) async {
    final res = await _client
        .execute(_job('/auth/login', {'email': email, 'password': password}));
    if (!res.isSuccess) {
      return res.statusCode == 401
          ? 'Invalid credentials'
          : (res.error ?? 'Login failed');
    }
    final body = res.body;
    if (body is! Map || body['access_token'] == null) {
      return 'Unexpected login response';
    }
    tokens.save(
      accessToken: body['access_token'] as String,
      refreshToken: body['refresh_token'] as String,
      email: email,
    );
    return null;
  }

  /// Exchange the refresh token for a new pair. Returns success.
  Future<bool> refreshTokens() async {
    final refresh = tokens.refreshToken;
    if (refresh == null) return false;
    final res = await _client
        .execute(_job('/auth/refresh-token', {'refreshToken': refresh}));
    final body = res.body;
    if (!res.isSuccess || body is! Map || body['access_token'] == null) {
      return false;
    }
    tokens.save(
      accessToken: body['access_token'] as String,
      refreshToken: body['refresh_token'] as String,
    );
    return true;
  }
}

/// The package hook: when a queued job fails with `unauthorized`, the engine
/// calls [refresh]. Success → the engine retries the same request once
/// without burning its retry budget.
class PlatziAuthRefresher implements AuthRefresher {
  PlatziAuthRefresher(this._auth);
  final PlatziAuthService _auth;

  int callCount = 0;

  @override
  Future<bool> refresh() async {
    callCount++;
    try {
      return await _auth.refreshTokens();
    } catch (_) {
      return false; // contract: never throw
    }
  }
}