import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/features/update/data/github_updater.dart';
import 'package:workpulse_core/workpulse_core.dart';

const _token = 'gho_test';

Map<String, Object?> _release({String tag = 'v1.0.0', bool prerelease = false}) {
  final v = tag.substring(1);
  return {
    'tag_name': tag,
    'prerelease': prerelease,
    'body': 'notes',
    'published_at': '2026-12-01T00:00:00Z',
    'assets': [
      {
        'name': 'workpulse_${v}_amd64.deb',
        'size': 1234,
        'browser_download_url': 'https://github.com/x/workpulse_${v}_amd64.deb',
      },
    ],
  };
}

void main() {
  var signedIn = true;
  setUp(() => signedIn = true);

  GitHubUpdater updater(http.Client client, {String current = '1.0.0-rc.1'}) => GitHubUpdater(
    http: client,
    currentVersion: current,
    installKind: InstallKind.deb,
    token: () async => signedIn ? _token : null,
  );

  /// A private repository: requests without the token get 404.
  MockClient server({Object? releases}) => MockClient((req) async {
    if (req.headers['Authorization'] != 'Bearer $_token') {
      return http.Response('{"message":"Not Found"}', 404);
    }
    final path = req.url.path;
    if (path.endsWith('/releases/latest')) return http.Response(jsonEncode(releases ?? _release()), 200);
    if (path.endsWith('/releases')) return http.Response(jsonEncode(releases ?? [_release()]), 200);
    return http.Response('', 404);
  });

  test('latest: 1.0.0-rc.1 sees 1.0.0 and its .deb; 1.0.0 sees nothing', () async {
    final r = (await updater(server()).latest())!;
    expect(r.version, '1.0.0');
    expect(r.assetUrl!.path, endsWith('workpulse_1.0.0_amd64.deb'));
    expect(await updater(server(), current: '1.0.0').latest(), isNull);
  });

  test('latest with pre-releases lists /releases and picks the newest', () async {
    final client = server(
      releases: [
        _release(),
        _release(tag: 'v1.1.0-rc.1', prerelease: true),
      ],
    );
    expect((await updater(client).latest(prerelease: true))!.version, '1.1.0-rc.1');
  });

  test('signed in, no releases yet → null', () async {
    final client = MockClient((_) async => http.Response('{"message":"Not Found"}', 404));
    expect(await updater(client).latest(), isNull);
  });

  test('signed out, the private repository hides releases → asks to sign in', () async {
    signedIn = false;
    await expectLater(
      updater(server()).latest(),
      throwsA(isA<AuthFailure>().having((f) => f.message, 'message', contains('Sign in to GitHub'))),
    );
  });

  test('a revoked token says so', () async {
    final client = MockClient((_) async => http.Response('{"message":"Bad credentials"}', 401));
    await expectLater(updater(client).latest(), throwsA(isA<AuthFailure>()));
  });

  test('detectInstallKind', () {
    expect(detectInstallKind(executable: '/opt/workpulse/workpulse'), InstallKind.deb);
    expect(
      detectInstallKind(executable: '/home/me/src/build/linux/x64/debug/bundle/workpulse'),
      InstallKind.dev,
    );
  });
}
