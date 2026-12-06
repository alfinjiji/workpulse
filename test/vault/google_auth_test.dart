import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/secure_storage.dart';
import 'package:workpulse/features/vault/data/google_auth.dart';

/// The app-wide client: records whether anyone closed it.
class _SharedClient extends http.BaseClient {
  final _inner = MockClient((_) async => http.Response('{}', 200));
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (closed) throw http.ClientException('Client is already closed.', request.url);
    return _inner.send(request);
  }

  @override
  void close() => closed = true;
}

void main() {
  test('disconnecting Google does not close the shared HTTP client', () async {
    final shared = _SharedClient();
    final store = MemorySecureStore();
    final creds = AccessCredentials(
      AccessToken('Bearer', 'access', DateTime.now().toUtc().add(const Duration(hours: 1))),
      'refresh',
      GoogleAuth.scopes,
    );
    await store.write(SecureKeys.googleToken, jsonEncode(creds.toJson()));
    final auth = GoogleAuth(
      clientId: 'id',
      clientSecret: '',
      http: shared,
      store: store,
      openBrowser: (_) async {},
    );

    await auth.client(); // restores the saved token
    await auth.disconnect(); // closes the auth client

    expect(shared.closed, isFalse);
    // GitHub and the updater share it: it still works.
    expect((await shared.get(Uri.https('api.github.com', '/'))).statusCode, 200);
  });

  test('a saved token reports connected without ever reporting not connected', () async {
    final store = MemorySecureStore();
    final creds = AccessCredentials(
      AccessToken('Bearer', 'access', DateTime.now().toUtc().add(const Duration(hours: 1))),
      'refresh',
      GoogleAuth.scopes,
    );
    await store.write(SecureKeys.googleToken, jsonEncode(creds.toJson()));
    final auth = GoogleAuth(
      clientId: 'id',
      clientSecret: '',
      http: _SharedClient(),
      store: store,
      openBrowser: (_) async => fail('must not ask to sign in again'),
    );
    expect(await auth.watchConnected().first, isTrue);
  });

  test('no saved token reports not connected', () async {
    final auth = GoogleAuth(
      clientId: 'id',
      clientSecret: '',
      http: _SharedClient(),
      store: MemorySecureStore(),
      openBrowser: (_) async {},
    );
    expect(await auth.watchConnected().first, isFalse);
  });
}
