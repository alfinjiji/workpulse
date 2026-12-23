import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:workpulse/features/hosted/data/docker_hosted_app_repo.dart';
import 'package:workpulse/features/hosted/data/systemd_keep_awake.dart';
import 'package:workpulse_core/workpulse_core.dart';

const _manifest = HostedAppManifest(
  id: 'demo',
  name: 'Demo',
  composeProject: 'demo',
  composeFile: 'compose.yaml',
  port: 8787,
  statusPath: '/status',
  statusTokenFile: 'status_token',
  publicUrlSetting: 'PUBLIC_URL',
  secrets: [HostedSecret(file: 'api_secret', label: 'API')],
  generated: ['token_key', 'status_token'],
  startLast: ['worker'],
);

void main() {
  late Directory dir;
  late List<String> calls;
  var healthy = true;
  var dirty = '';
  var buildFails = false;
  var backupFails = false;

  Future<ToolResult> run(
    String exe,
    List<String> args, {
    String? workingDirectory,
    void Function(String)? onLine,
  }) async {
    final line = '$exe ${args.join(' ')}';
    calls.add(line);
    if (line.startsWith('git status')) return (code: 0, out: dirty);
    if (line.startsWith('git rev-parse')) return (code: 0, out: 'abc123\n');
    if (line.contains(' config --format json')) {
      return (
        code: 0,
        out: jsonEncode({
          'services': {
            'app': {'image': 'demo:local'},
            'worker': {'image': 'demo:local'},
          },
          'volumes': {
            'data': {'name': 'demo_data'},
          },
        }),
      );
    }
    if (line.contains('tar czf') && backupFails) return (code: 1, out: 'no space');
    if (line.contains(' build --pull') && buildFails) return (code: 1, out: 'build broke');
    if (line.contains(' ps -a ')) {
      return (
        code: 0,
        out: '{"Service":"app","State":"running","Health":"healthy"}\n{"Service":"worker","State":"running","Health":""}',
      );
    }
    return (code: 0, out: '');
  }

  DockerHostedAppRepo repo() => DockerHostedAppRepo(
    backupRoot: p.join(dir.path, 'backups'),
    run: run,
    probe: (url, headers) async => url.path == '/status'
        ? (status: 200, body: '{"health":"ok","pendingApprovals":2,"instagram":{"username":"pip"}}')
        : (status: healthy ? 200 : 500, body: ''),
    healthTries: 2,
    healthDelay: Duration.zero,
  );

  HostedInstall install([Map<String, String> settings = const {}]) =>
      HostedInstall(appId: 'demo', composeProject: 'demo', folder: dir.path, settings: settings);

  String read(String path) => File(p.join(dir.path, path)).readAsStringSync();
  String mode(String path) => (FileStat.statSync(p.join(dir.path, path)).mode & 0x1ff).toRadixString(8);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hosted');
    calls = [];
    healthy = true;
    dirty = '';
    buildFails = false;
    backupFails = false;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('install writes owner-only files, keeps what was there and never removes data', () async {
    File(p.join(dir.path, '.env')).writeAsStringSync('# note\nKEPT=yes\nPUBLIC_URL=old\n');
    final r = await repo().install(
      _manifest,
      install({'PUBLIC_URL': r'https://a.test/$x'}),
      secrets: {'api_secret': 's3cret'},
    );
    expect(r, isA<Ok<void, AppFailure>>());
    expect(read('secrets/api_secret'), 's3cret\n');
    expect(mode('secrets/api_secret'), '600');
    expect(mode('secrets'), '700');
    expect(mode('.env'), '600');
    expect(read('.env'), contains("KEPT='yes'"));
    expect(read('.env'), contains(r"PUBLIC_URL='https://a.test/$x'"));
    expect(base64.decode(read('secrets/token_key').trim()), hasLength(32));
    expect(read('secrets/status_token').trim(), isNot(matches(RegExp('[=+/]'))));

    final key = read('secrets/token_key');
    await repo().install(_manifest, install());
    expect(read('secrets/token_key'), key, reason: 'stored data is encrypted with it');
    expect(read('secrets/api_secret'), 's3cret\n');
    expect(calls.join('\n'), isNot(contains(' down')));
    expect(calls.join('\n'), isNot(contains('s3cret')));
  });

  test('an undeclared secret or a quote in a setting is refused', () async {
    expect(await repo().install(_manifest, install(), secrets: {'../x': 'v'}), isA<Err<void, AppFailure>>());
    expect(await repo().install(_manifest, install({'A': "b'c"})), isA<Err<void, AppFailure>>());
    expect(calls, isEmpty);
  });

  test('status reads the local status route and lists what is on disk', () async {
    await repo().install(_manifest, install(), secrets: {'api_secret': 'v'});
    final status = await repo().status(_manifest, install({'PUBLIC_URL': 'https://a.test'}));
    expect(status.state, HostedState.running);
    expect(status.pendingApprovals, 2);
    expect(status.account, 'pip');
    expect(status.publicReachable, isTrue);
    final existing = await repo().existing(_manifest, dir.path);
    expect(existing.secretFiles, containsAll(['api_secret', 'token_key']));
  });

  int at(String part) => calls.indexWhere((c) => c.contains(part));

  test('an update backs up first and starts the worker only after the app is healthy', () async {
    expect(await repo().update(_manifest, install()), isA<Ok<void, AppFailure>>());
    expect(at(' stop'), lessThan(at('tar czf')));
    expect(at('tar czf'), lessThan(at('git pull')));
    final first = calls.firstWhere((c) => c.contains('up -d --force-recreate'));
    expect(first, endsWith('app'));
    expect(calls.last.endsWith('up -d'), isTrue, reason: calls.last);
  });

  test('a new version that is not healthy is put back with its data, worker never started', () async {
    healthy = false;
    final r = await repo().update(_manifest, install());
    expect((r as Err<void, AppFailure>).error.message, contains('previous version is running again'));
    expect(calls, isNot(contains(predicate<String>((c) => c.endsWith('up -d')))));
    expect(at('git reset --keep abc123'), greaterThan(at('git pull')));
    expect(at('docker tag demo:local-previous demo:local'), greaterThan(0));
    expect(at('tar xzf'), greaterThan(at('git reset')));
    expect(calls.last, contains('--no-build'));
  });

  test('nothing changes when the folder is edited or the backup fails', () async {
    dirty = ' M compose.yaml';
    expect(await repo().update(_manifest, install()), isA<Err<void, AppFailure>>());
    expect(at(' stop'), -1);

    dirty = '';
    backupFails = true;
    calls.clear();
    expect(await repo().update(_manifest, install()), isA<Err<void, AppFailure>>());
    expect(at('git pull'), -1);
    expect(calls.last.endsWith('up -d'), isTrue, reason: 'the old version is started again');
  });

  test('keep awake installs a user service and removes it again', () async {
    final keep = SystemdKeepAwake(unitDir: dir.path, run: run);
    expect(await keep.set(on: true), isA<Ok<void, AppFailure>>());
    expect(read(SystemdKeepAwake.unit), contains('systemd-inhibit'));
    expect(calls, contains('systemctl --user enable --now ${SystemdKeepAwake.unit}'));
    expect(await keep.set(on: false), isA<Ok<void, AppFailure>>());
    expect(File(p.join(dir.path, SystemdKeepAwake.unit)).existsSync(), isFalse);
  });
}
