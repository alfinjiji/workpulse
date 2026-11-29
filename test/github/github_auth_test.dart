import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/core/secure_storage.dart';
import 'package:workpulse/features/auth/data/github_auth.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'fixtures.dart';

void main() {
  late MemorySecureStore store;
  late List<Duration> sleeps;

  GitHubDeviceFlowAuth auth(Map<String, List<http.Response> Function()> routes, {String clientId = 'cid'}) {
    final mock = mockGitHub(routes);
    return GitHubDeviceFlowAuth(
      clientId: clientId,
      http: mock,
      store: store,
      api: GitHubClient(http: mock, token: () => store.read(SecureKeys.githubToken)),
      sleep: (d) async => sleeps.add(d),
    );
  }

  setUp(() {
    store = MemorySecureStore();
    sleeps = [];
  });

  final user = {
    '/user': () => [
      json({'login': 'alfinjiji', 'name': 'Alfin Jiji'}),
    ],
  };
  final code = {
    '/login/device/code': () => [
      json({
        'device_code': 'dc',
        'user_code': 'ABCD-1234',
        'verification_uri': 'https://github.com/login/device',
        'expires_in': 900,
        'interval': 5,
      }),
    ],
  };

  test('device flow: pending, slow_down, then a token', () async {
    final a = auth({
      ...code,
      ...user,
      '/login/oauth/access_token': () => [
        json({'error': 'authorization_pending'}),
        json({'error': 'slow_down'}),
        json({'access_token': 'gho_token', 'token_type': 'bearer'}),
      ],
    });
    final dc = (await a.startDeviceFlow()).valueOrNull!;
    expect(dc.userCode, 'ABCD-1234');
    final r = await a.completeDeviceFlow(dc);
    expect(r.valueOrNull?.login, 'alfinjiji');
    expect(await store.read(SecureKeys.githubToken), 'gho_token');
    expect(sleeps, [const Duration(seconds: 5), const Duration(seconds: 5), const Duration(seconds: 10)]);
  });

  test('denied and cancelled flows do not sign in', () async {
    final a = auth({
      ...code,
      '/login/oauth/access_token': () => [
        json({'error': 'access_denied'}),
      ],
    });
    final dc = (await a.startDeviceFlow()).valueOrNull!;
    expect((await a.completeDeviceFlow(dc)).errorOrNull?.message, 'Sign-in was denied on GitHub');
    a.cancelDeviceFlow(dc);
    expect((await a.completeDeviceFlow(dc)).errorOrNull?.message, 'Sign-in was cancelled');
    expect(await store.read(SecureKeys.githubToken), isNull);
  });

  test('no client id → explains how to sign in', () async {
    final r = await auth({}, clientId: '').startDeviceFlow();
    expect(r.errorOrNull?.message, contains('personal access token'));
  });

  test('a bad token is rejected and not stored', () async {
    final a = auth({
      '/user': () => [
        json({'message': 'Bad credentials'}, status: 401),
      ],
    });
    expect((await a.signInWithToken('ghp_bad')).errorOrNull, isA<AuthFailure>());
    expect(await store.read(SecureKeys.githubToken), isNull);
  });

  test('a stored token signs in at start; sign-out clears it', () async {
    await store.write(SecureKeys.githubToken, 'gho_saved');
    final a = auth(user);
    expect((await a.watchAccount().first)?.login, 'alfinjiji');
    await a.signOut();
    expect(await store.read(SecureKeys.githubToken), isNull);
  });
}
