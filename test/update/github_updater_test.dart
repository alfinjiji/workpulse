import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/features/update/data/github_updater.dart';
import 'package:workpulse_core/workpulse_core.dart';

const _v = '1.0.0';
const _asset = 'workpulse-$_v-x86_64.AppImage';
final _payload = utf8.encode('new appimage bytes');

Map<String, Object?> _release({String tag = 'v$_v', bool prerelease = false}) => {
  'tag_name': tag,
  'prerelease': prerelease,
  'body': 'notes',
  'published_at': '2026-12-01T00:00:00Z',
  'assets': [
    {
      'name': 'workpulse-${tag.substring(1)}-x86_64.AppImage',
      'size': _payload.length,
      'url': 'https://api.github.com/repos/alfinjiji/workpulse/releases/assets/1',
      'browser_download_url': 'https://github.com/x/$_asset',
    },
    {
      'name': 'SHA256SUMS',
      'size': 100,
      'url': 'https://api.github.com/repos/alfinjiji/workpulse/releases/assets/2',
      'browser_download_url': 'https://github.com/x/SHA256SUMS',
    },
  ],
};

const _token = 'gho_test';

void main() {
  late Directory dir;
  late File appImage;
  late List<String> relaunched;
  var signedIn = true;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wp-update');
    appImage = File('${dir.path}/WorkPulse.AppImage')..writeAsStringSync('old');
    relaunched = [];
    signedIn = true;
  });
  tearDown(() => dir.delete(recursive: true));

  GitHubUpdater updater(
    http.Client client, {
    String current = '1.0.0-rc.1',
    InstallKind kind = InstallKind.appImage,
  }) => GitHubUpdater(
    http: client,
    currentVersion: current,
    installKind: kind,
    appImagePath: appImage.path,
    token: () async => signedIn ? _token : null,
    relaunch: (p) async => relaunched.add(p),
  );

  /// A private repository: API calls without the token get 404; assets
  /// redirect to signed storage URLs that must be fetched without it.
  late List<http.BaseRequest> seen;
  MockClient server({required String sums, Object? releases}) {
    seen = [];
    return MockClient((req) async {
      seen.add(req);
      final path = req.url.path;
      if (req.url.host == 'objects.githubusercontent.com') {
        if (req.headers.containsKey('Authorization')) return http.Response('two auth mechanisms', 400);
        if (path == '/sums') return http.Response(sums, 200);
        if (path == '/appimage') return http.Response.bytes(_payload, 200);
        return http.Response('', 404);
      }
      if (req.headers['Authorization'] != 'Bearer $_token') {
        return http.Response('{"message":"Not Found"}', 404);
      }
      if (path.endsWith('/releases/latest')) return http.Response(jsonEncode(releases ?? _release()), 200);
      if (path.endsWith('/releases')) return http.Response(jsonEncode(releases ?? [_release()]), 200);
      if (req.headers['Accept'] != 'application/octet-stream') return http.Response('json', 200);
      final to = switch (path.split('/').last) {
        '1' => 'https://objects.githubusercontent.com/appimage',
        '2' => 'https://objects.githubusercontent.com/sums',
        _ => null,
      };
      return to == null ? http.Response('', 404) : http.Response('', 302, headers: {'location': to});
    });
  }

  Future<String> goodSums() async => '${await sha256Hex(Stream.value(_payload))}  $_asset\n';

  test('latest: 1.0.0-rc.1 sees 1.0.0; 1.0.0 sees nothing', () async {
    final client = server(sums: '');
    expect((await updater(client).latest())!.version, _v);
    expect(await updater(client, current: _v).latest(), isNull);
  });

  test('latest with pre-releases lists /releases and picks the newest', () async {
    final client = server(
      sums: '',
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
      updater(server(sums: '')).latest(),
      throwsA(isA<AuthFailure>().having((f) => f.message, 'message', contains('Sign in to GitHub'))),
    );
  });

  test('a revoked token says so', () async {
    final client = MockClient((_) async => http.Response('{"message":"Bad credentials"}', 401));
    await expectLater(updater(client).latest(), throwsA(isA<AuthFailure>()));
  });

  test('download verifies, install replaces the AppImage and relaunches it', () async {
    final client = server(sums: await goodSums());
    final u = updater(client);
    final release = (await u.latest())!;
    final progress = await u.download(release).toList();
    expect(progress.last, 1.0);
    expect(appImage.readAsStringSync(), 'old'); // nothing replaced until install

    await u.install();
    expect(appImage.readAsBytesSync(), _payload);
    expect(relaunched, [appImage.path]);
    expect(appImage.statSync().modeString(), 'rwxr-xr-x');
    expect(dir.listSync().length, 1); // no leftover .part file

    // Assets went through the API with the token, then storage without it.
    final storage = seen.where((r) => r.url.host == 'objects.githubusercontent.com');
    expect(storage.map((r) => r.url.path), containsAll(['/sums', '/appimage']));
    expect(storage.every((r) => !r.headers.containsKey('Authorization')), isTrue);
  });

  test('restart after install(restart: false) relaunches the AppImage', () async {
    final u = updater(server(sums: await goodSums()));
    await u.download((await u.latest())!).drain<void>();
    await u.install(restart: false);
    await u.restart();
    expect(relaunched, [appImage.path]);
  });

  test('install on next launch replaces the file without relaunching', () async {
    final u = updater(server(sums: await goodSums()));
    await u.download((await u.latest())!).drain<void>();
    await u.install(restart: false);
    expect(appImage.readAsBytesSync(), _payload);
    expect(relaunched, isEmpty);
  });

  test('a bad checksum fails the download and deletes it', () async {
    final u = updater(server(sums: '${'0' * 64}  $_asset\n'));
    final release = (await u.latest())!;
    await expectLater(u.download(release).drain<void>(), throwsA(contains('Checksum mismatch')));
    expect(appImage.readAsStringSync(), 'old');
    expect(dir.listSync().length, 1);
    await expectLater(u.install(), throwsA(isA<UnknownFailure>()));
  });

  test('.deb installs never download', () async {
    final u = updater(server(sums: await goodSums()), kind: InstallKind.deb);
    await expectLater(u.download((await u.latest())!).drain<void>(), throwsA(contains('Only the AppImage')));
  });

  test('detectInstallKind', () {
    expect(
      detectInstallKind(
        env: {'APPIMAGE': '/home/me/WorkPulse.AppImage'},
        executable: '/tmp/.mount/workpulse',
      ),
      InstallKind.appImage,
    );
    expect(detectInstallKind(env: {}, executable: '/opt/workpulse/workpulse'), InstallKind.deb);
    expect(
      detectInstallKind(env: {}, executable: '/home/me/src/build/linux/x64/debug/bundle/workpulse'),
      InstallKind.dev,
    );
  });
}
