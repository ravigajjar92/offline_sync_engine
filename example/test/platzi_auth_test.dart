import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_sync_engine/offline_sync_engine.dart';
import 'package:syncstore/features/auth/platzi_auth.dart';
import 'package:syncstore/features/auth/token_store.dart';
import 'package:syncstore/shared/engine_service.dart';

/// Real-API auth round-trip (project convention: no HTTP mocks).
/// Skipped when Platzi is unreachable.
void main() {
  late bool reachable;

  setUpAll(() async {
    reachable = await _reachable('$kPlatziBase/products?offset=0&limit=1');
  });

  test('login → refresh round-trip against the real Platzi auth API',
      () async {
    if (!reachable) {
      markTestSkipped('api.escuelajs.co unreachable');
      return;
    }
    final tokens = TokenStore();
    final client = HttpSyncClient(baseUrl: Uri.parse(kPlatziBase));
    final auth = PlatziAuthService(client: client, tokens: tokens);

    final error = await auth.login('john@mail.com', 'changeme');
    expect(error, isNull);
    expect(tokens.isLoggedIn, isTrue);

    // Corrupt, then refresh — proves the refresher restores a WORKING pair.
    tokens.corruptAccessToken();
    expect(tokens.isCorrupted, isTrue);

    final refreshed = await PlatziAuthRefresher(auth).refresh();
    expect(refreshed, isTrue);
    expect(tokens.isCorrupted, isFalse);
    // Note: tokens minted within the same second are byte-identical JWTs
    // (iat resolution), so we assert validity, not inequality.
    expect(tokens.accessToken, isNotNull);
    expect(tokens.accessToken, isNot('expired.token.demo'));

    client.close();
  });

  test('login with bad credentials surfaces an error, not an exception',
      () async {
    if (!reachable) {
      markTestSkipped('api.escuelajs.co unreachable');
      return;
    }
    final tokens = TokenStore();
    final client = HttpSyncClient(baseUrl: Uri.parse(kPlatziBase));
    final auth = PlatziAuthService(client: client, tokens: tokens);

    final error = await auth.login('john@mail.com', 'wrong-password');
    expect(error, isNotNull);
    expect(tokens.isLoggedIn, isFalse);
    client.close();
  });
}

Future<bool> _reachable(String url) async {
  try {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    final req = await client.getUrl(Uri.parse(url));
    final res = await req.close().timeout(const Duration(seconds: 5));
    await res.drain<void>();
    client.close();
    return res.statusCode < 500;
  } catch (_) {
    return false;
  }
}
