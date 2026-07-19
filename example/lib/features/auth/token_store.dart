import 'package:flutter/foundation.dart';

/// In-memory token holder.
///
/// Deliberately NOT persisted: per the package's security guidance, tokens
/// are injected into requests at execute time (see [AuthedApiClient]) and
/// never written into queued jobs. Restarting the app logs you out — fine
/// for a demo; a real app would keep the refresh token in
/// flutter_secure_storage.
class TokenStore extends ChangeNotifier {
  String? _accessToken;
  String? _refreshToken;
  String? _email;

  String? get accessToken => _accessToken;
  String? get refreshToken => _refreshToken;
  String? get email => _email;
  bool get isLoggedIn => _accessToken != null;

  /// True after [corruptAccessToken] until the next successful refresh /
  /// login — lets the UI show "token expired" state.
  bool _corrupted = false;
  bool get isCorrupted => _corrupted;

  void save({
    required String accessToken,
    required String refreshToken,
    String? email,
  }) {
    _accessToken = accessToken;
    _refreshToken = refreshToken;
    if (email != null) _email = email;
    _corrupted = false;
    notifyListeners();
  }

  /// Demo helper: replace the access token with garbage so the next
  /// authenticated request 401s — showing the AuthRefresher recovery flow.
  void corruptAccessToken() {
    if (_accessToken == null) return;
    _accessToken = 'expired.token.demo';
    _corrupted = true;
    notifyListeners();
  }

  void clear() {
    _accessToken = null;
    _refreshToken = null;
    _email = null;
    _corrupted = false;
    notifyListeners();
  }
}
