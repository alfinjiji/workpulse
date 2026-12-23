import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

const _manifest = '''
{
  "id": "social-connector", "name": "Social connector", "composeProject": "social-connector",
  "composeFile": "compose.yaml", "profiles": ["tunnel"], "port": 8787, "statusPath": "/status",
  "statusTokenFile": "status_token", "publicUrlSetting": "PUBLIC_URL",
  "settings": [{"key": "PUBLIC_URL", "label": "Public address"}],
  "secrets": [{"file": "tunnel_token", "label": "Tunnel token"}],
  "generated": ["token_key", "status_token"]
}
''';

void main() {
  group('manifest', () {
    test('reads what an installer needs', () {
      final m = HostedAppManifest.parse(_manifest).valueOrNull!;
      expect(m.composeProject, 'social-connector');
      expect(m.profiles, ['tunnel']);
      expect(m.secrets.single.file, 'tunnel_token');
      expect(m.generated, ['token_key', 'status_token']);
      expect(m.healthPath, '/healthz');
    });

    for (final (why, from, to) in [
      ('a secret outside secrets/', '"tunnel_token"', '"../../.ssh/authorized_keys"'),
      ('a compose file outside the folder', '"compose.yaml"', '"../other/compose.yaml"'),
      ('a setting that would break .env', '"key": "PUBLIC_URL"', '"key": "A=1\\nB"'),
      ('a project name compose rejects', '"composeProject": "social-connector"', '"composeProject": "A b"'),
      ('a missing port', '"port": 8787,', ''),
      ('an absolute health path', '"port": 8787', '"port": 8787, "healthPath": "http://evil"'),
    ]) {
      test('refuses $why', () {
        final r = HostedAppManifest.parse(_manifest.replaceFirst(from, to));
        expect(r.isOk, isFalse);
        expect(r.errorOrNull!.message, startsWith(kHostedManifestPath));
      });
    }

    test('refuses text that is not JSON', () => expect(HostedAppManifest.parse('nope').isOk, isFalse));
  });

  group('installs', () {
    const install = HostedInstall(
      appId: 'demo',
      composeProject: 'demo-app',
      folder: '/w/demo',
      settings: {'PUBLIC_URL': 'https://x.test'},
      secretEntries: {'tunnel_token': 'entry-1'},
    );

    test('round-trip, replace and remove', () async {
      final installs = HostedInstalls(FakeRuntimeStore());
      await installs.save(install);
      await installs.save(install);
      final back = (await installs.all()).single;
      expect(back.toJson(), install.toJson());
      await installs.remove('demo');
      expect(await installs.all(), isEmpty);
    });

    test('protects installed apps and the built-in ones', () async {
      final store = FakeRuntimeStore();
      expect(await HostedInstalls(store).protectedProjects(), {'social-connector'});
      await HostedInstalls(store).save(install);
      expect(await HostedInstalls(store).protectedProjects(), {'social-connector', 'demo-app'});
    });

    test('an unreadable record is ignored', () async {
      final store = FakeRuntimeStore()..values[HostedInstalls.key] = '{broken';
      expect(await HostedInstalls(store).protectedProjects(), {'social-connector'});
    });
  });

  test('the fake installs, stops and starts', () async {
    final repo = FakeHostedAppRepo();
    final m = (await repo.manifest('/w/demo')).valueOrNull!;
    const install = HostedInstall(appId: 'demo', composeProject: 'demo', folder: '/w/demo');
    expect((await repo.start(m, install)).isOk, isFalse);
    await repo.install(m, install, secrets: {'tunnel_token': 't'});
    await repo.stop(m, install);
    expect((await repo.status(m, install)).state, HostedState.stopped);
    await repo.start(m, install);
    expect((await repo.status(m, install)).state, HostedState.running);
  });
}
