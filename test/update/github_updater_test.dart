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
      'browser_download_url': 'https://dl/$_asset',
    },
    {'name': 'SHA256SUMS', 'size': 100, 'browser_download_url': 'https://dl/SHA256SUMS'},
  ],
};

void main() {
  late Directory dir;
  late File appImage;
  late List<String> relaunched;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wp-update');
    appImage = File('${dir.path}/WorkPulse.AppImage')..writeAsStringSync('old');
    relaunched = [];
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
    relaunch: (p) async => relaunched.add(p),
  );

  MockClient server({required String sums, Object? releases}) => MockClient((req) async {
    final path = req.url.path;
    if (path.endsWith('/releases/latest')) return http.Response(jsonEncode(releases ?? _release()), 200);
    if (path.endsWith('/releases')) return http.Response(jsonEncode(releases ?? [_release()]), 200);
    if (path == '/SHA256SUMS') return http.Response(sums, 200);
    if (path == '/$_asset') return http.Response.bytes(_payload, 200);
    return http.Response('', 404);
  });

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

  test('no releases yet → null', () async {
    final client = MockClient((_) async => http.Response('{"message":"Not Found"}', 404));
    expect(await updater(client).latest(), isNull);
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
