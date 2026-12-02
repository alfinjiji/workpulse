import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/features/update/data/github_updater.dart';
import 'package:workpulse_core/workpulse_core.dart';

const _token = 'gho_test';
final _payload = utf8.encode('deb bytes');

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
        'size': _payload.length,
        'url': 'https://api.github.com/repos/alfinjiji/workpulse/releases/assets/1',
        'browser_download_url': 'https://github.com/x/workpulse_${v}_amd64.deb',
      },
      {
        'name': 'SHA256SUMS',
        'size': 100,
        'url': 'https://api.github.com/repos/alfinjiji/workpulse/releases/assets/2',
        'browser_download_url': 'https://github.com/x/SHA256SUMS',
      },
    ],
  };
}

void main() {
  var signedIn = true;
  late Directory dir;
  late List<List<String>> ran;
  late int pkexecExit;
  var relaunched = 0;

  setUp(() async {
    signedIn = true;
    dir = await Directory.systemTemp.createTemp('wp-update');
    ran = [];
    pkexecExit = 0;
    relaunched = 0;
  });
  tearDown(() => dir.delete(recursive: true));

  GitHubUpdater updater(
    http.Client client, {
    String current = '1.0.0-rc.1',
    InstallKind kind = InstallKind.deb,
  }) => GitHubUpdater(
    http: client,
    currentVersion: current,
    installKind: kind,
    token: () async => signedIn ? _token : null,
    downloadDir: () async => dir,
    run: (exe, args) async {
      ran.add([exe, ...args]);
      return ProcessResult(
        1,
        pkexecExit,
        '',
        pkexecExit == 100 ? 'E: Sub-process /usr/bin/dpkg returned an error code (1)\n' : '',
      );
    },
    relaunch: () async => relaunched++,
  );

  /// A private repository: API calls without the token get 404; assets
  /// redirect to signed storage URLs that must be fetched without it.
  late List<http.BaseRequest> seen;
  MockClient server({String sums = '', Object? releases}) {
    seen = [];
    return MockClient((req) async {
      seen.add(req);
      final path = req.url.path;
      if (req.url.host == 'objects.githubusercontent.com') {
        if (req.headers.containsKey('Authorization')) return http.Response('two auth mechanisms', 400);
        if (path == '/sums') return http.Response(sums, 200);
        if (path == '/deb') return http.Response.bytes(_payload, 200);
        return http.Response('', 404);
      }
      if (req.headers['Authorization'] != 'Bearer $_token') {
        return http.Response('{"message":"Not Found"}', 404);
      }
      if (path.endsWith('/releases/latest')) return http.Response(jsonEncode(releases ?? _release()), 200);
      if (path.endsWith('/releases')) return http.Response(jsonEncode(releases ?? [_release()]), 200);
      final to = switch (path.split('/').last) {
        '1' => 'https://objects.githubusercontent.com/deb',
        '2' => 'https://objects.githubusercontent.com/sums',
        _ => null,
      };
      return to == null ? http.Response('', 404) : http.Response('', 302, headers: {'location': to});
    });
  }

  Future<String> goodSums() async =>
      '${await sha256Hex(Stream.value(_payload))}  workpulse_1.0.0_amd64.deb\n';

  test('download checks the .deb, install runs apt through pkexec, restart relaunches', () async {
    final u = updater(server(sums: await goodSums()));
    final r = (await u.latest())!;
    final progress = await u.download(r).toList();
    expect(progress.last, 1.0);
    expect(File('${dir.path}/workpulse_1.0.0_amd64.deb').readAsBytesSync(), _payload);

    await u.install(r);
    expect(ran.single, [
      'pkexec',
      '/usr/bin/env',
      'DEBIAN_FRONTEND=noninteractive',
      'apt-get',
      'install',
      '-y',
      '--allow-downgrades',
      '${dir.path}/workpulse_1.0.0_amd64.deb',
    ]);
    expect(File('${dir.path}/workpulse_1.0.0_amd64.deb').existsSync(), isFalse); // cleaned up

    await u.restart();
    expect(relaunched, 1);

    // Assets went through the API with the token, then storage without it.
    final storage = seen.where((r) => r.url.host == 'objects.githubusercontent.com');
    expect(storage.map((r) => r.url.path), containsAll(['/sums', '/deb']));
    expect(storage.every((r) => !r.headers.containsKey('Authorization')), isTrue);
  });

  test('a bad checksum fails the download, deletes it, and nothing installs', () async {
    final u = updater(server(sums: '${'0' * 64}  workpulse_1.0.0_amd64.deb\n'));
    final r = (await u.latest())!;
    await expectLater(
      u.download(r).drain<void>(),
      throwsA(isA<AppFailure>().having((f) => f.message, 'message', contains('Checksum mismatch'))),
    );
    expect(dir.listSync(), isEmpty);
    await expectLater(u.install(r), throwsA(isA<UnknownFailure>()));
    expect(ran, isEmpty);
  });

  test('pkexec: a closed prompt, a refused password and an apt error each say so', () async {
    final u = updater(server(sums: await goodSums()));
    final r = (await u.latest())!;
    await u.download(r).drain<void>();
    for (final (code, text) in [
      (126, 'password prompt was closed'),
      (127, 'not accepted'),
      (100, 'dpkg returned an error'),
    ]) {
      pkexecExit = code;
      await expectLater(
        u.install(r),
        throwsA(isA<AppFailure>().having((f) => f.message, 'message', contains(text))),
      );
    }
    // Still downloaded: Try again does not need a new download.
    pkexecExit = 0;
    await u.install(r);
  });

  test('development builds do not download', () async {
    final u = updater(server(sums: await goodSums()), kind: InstallKind.dev);
    await expectLater(u.download((await u.latest())!).drain<void>(), throwsA(isA<AppFailure>()));
  });

  test('latest: 1.0.0-rc.1 sees 1.0.0 and its .deb; 1.0.0 sees nothing', () async {
    final r = (await updater(server()).latest())!;
    expect(r.version, '1.0.0');
    expect(r.assetUrl.toString(), endsWith('/releases/assets/1'));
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
