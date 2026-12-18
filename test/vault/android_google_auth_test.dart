import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/secure_storage.dart';
import 'package:workpulse/features/vault/data/android_google_auth.dart';
import 'package:workpulse/features/vault/data/google_auth.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// The system sheet: hands out numbered tokens and records each request.
class _Tokens {
  final calls = <({List<String> scopes, String? email, bool prompt})>[];
  final cleared = <String>[];
  bool granted = true;
  var _n = 0;

  Future<String?> call({required List<String> scopes, String? email, required bool prompt}) async {
    calls.add((scopes: scopes, email: email, prompt: prompt));
    if (!granted && !prompt) return null;
    return 'token-${++_n}';
  }

  Future<void> clear(String token) async => cleared.add(token);
}

void main() {
  late _Tokens tokens;
  late MemorySecureStore store;
  late DateTime now;
  late List<http.Request> requests;
  var driveStatus = 200;

  AndroidGoogleAuth auth() => AndroidGoogleAuth(
    http: MockClient((r) async {
      requests.add(r);
      if (r.url.path == '/oauth2/v3/userinfo') {
        return http.Response(jsonEncode({'email': 'me@example.com'}), 200);
      }
      if (r.url.host == 'www.googleapis.com' && r.url.path.startsWith('/drive')) {
        final status = driveStatus;
        driveStatus = 200;
        return http.Response('{}', status);
      }
      return http.Response('{}', 200);
    }),
    store: store,
    tokens: tokens.call,
    clearToken: tokens.clear,
    clock: () => now,
  );

  setUp(() {
    tokens = _Tokens();
    store = MemorySecureStore();
    now = DateTime(2026, 12, 18, 9);
    requests = [];
    driveStatus = 200;
  });

  test('connect asks once with the vault, app-data and email scopes and keeps the account', () async {
    final a = auth();
    expect(await a.connect(), isA<Ok<void, AppFailure>>());
    expect(tokens.calls.single.prompt, isTrue);
    expect(tokens.calls.single.scopes, containsAll([...GoogleAuth.scopes, AndroidGoogleAuth.emailScope]));
    expect(await a.hasScope(GoogleAuth.driveAppData), isTrue);
    expect(await a.watchConnected().first, isTrue);

    // A new process (or the background check) restores it without asking.
    final again = auth();
    expect(await again.watchConnected().first, isTrue);
    final client = await again.client();
    await client.get(Uri.https('www.googleapis.com', '/drive/v3/files'));
    expect(tokens.calls.last.email, 'me@example.com');
    expect(tokens.calls.last.prompt, isFalse);
    expect(tokens.calls.last.scopes, tokens.calls.first.scopes);
    expect(requests.last.headers['Authorization'], 'Bearer token-2');
  });

  test('reuses a token for 50 minutes, then takes a new one silently', () async {
    final a = auth();
    await a.connect();
    final client = await a.client();
    await client.get(Uri.https('www.googleapis.com', '/drive/v3/files'));
    now = now.add(const Duration(minutes: 49));
    await client.get(Uri.https('www.googleapis.com', '/drive/v3/files'));
    expect(tokens.calls, hasLength(1));
    now = now.add(const Duration(minutes: 2));
    await client.get(Uri.https('www.googleapis.com', '/drive/v3/files'));
    expect(tokens.calls, hasLength(2));
    expect(requests.last.headers['Authorization'], 'Bearer token-2');
  });

  test('a 401 clears the token and retries once with a fresh one', () async {
    final a = auth();
    await a.connect();
    driveStatus = 401;
    final r = await (await a.client()).get(Uri.https('www.googleapis.com', '/drive/v3/files'));
    expect(r.statusCode, 200);
    expect(tokens.cleared, ['token-1']);
    expect(requests.last.headers['Authorization'], 'Bearer token-2');
  });

  test('access removed elsewhere fails with a reconnect hint instead of a prompt', () async {
    final a = auth();
    await a.connect();
    now = now.add(const Duration(hours: 2));
    tokens.granted = false;
    final client = await a.client();
    await expectLater(
      client.get(Uri.https('www.googleapis.com', '/drive/v3/files')),
      throwsA(isA<AuthFailure>().having((f) => f.message, 'message', contains('Reconnect Google'))),
    );
    expect(tokens.calls.last.prompt, isFalse);
  });

  test('disconnect forgets the grant and revokes the token', () async {
    final a = auth();
    await a.connect();
    await a.disconnect();
    expect(await store.read(SecureKeys.googleToken), isNull);
    expect(await a.hasScope(GoogleAuth.driveAppData), isFalse);
    expect(requests.last.url.path, '/revoke');
    await expectLater(a.client(), throwsA(isA<AuthFailure>()));
  });
}
