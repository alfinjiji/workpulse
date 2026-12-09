import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/features/deployments/data/ssh_runner_host_repo.dart';
import 'package:workpulse/features/servers/data/db_server_repo.dart';
import 'package:workpulse/features/servers/data/ssh_key_scanner.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// The home server: a staging profile from the seed servers.
const _serverId = 'core-be-staging';

final _now = DateTime.utc(2026, 12, 9, 10);

String _statusJson({DateTime? at, String version = '0.3.0'}) => jsonEncode({
  'schemaVersion': 1,
  'hostId': 'home',
  'hostName': 'Home server',
  'agentVersion': version,
  'updatedAt': (at ?? _now).toIso8601String(),
  'capability': {
    'cpus': 8,
    'memoryMb': 31890,
    'classes': ['wp-ci', 'wp-deploy'],
  },
  'load': {'load1': 1.2, 'memoryUsedPercent': 40, 'diskFreeGb': 180},
  'slots': {'wp-ci': 2, 'wp-deploy': 1},
  'runners': [
    {'name': 'wp-home-a-wp-ci-1', 'slotId': 'a-wp-ci-1', 'repo': 'o/a', 'class': 'wp-ci', 'state': 'busy'},
  ],
  'queuedJobs': [
    {
      'repo': 'o/a',
      'runId': 1,
      'jobId': 11,
      'name': 'check',
      'class': 'wp-ci',
      'queuedAt': _now.subtract(const Duration(minutes: 1)).toIso8601String(),
    },
  ],
});

String _statusOutput({String agent = 'docker-ok\nc0ffee', String? status}) =>
    '@@wp:agent\n$agent\n@@wp:status\n${status ?? _statusJson()}\n';

const _probeOutput = '''
@@wp:agent
@@wp:nproc
8
@@wp:meminfo
MemTotal:       32654812 kB
MemAvailable:   20000000 kB
@@wp:loadavg
0.42 0.30 0.20 1/300 4242
@@wp:arch
x86_64
@@wp:os
Linux
@@wp:dfpath
/var/lib/docker
@@wp:df
Filesystem        1-blocks         Used    Available Capacity Mounted on
/dev/nvme0n1p2 502468108288 300000000000 196000000000      61% /
''';

void main() {
  late AppDatabase db;
  late FakeSshConnector ssh;
  late SshRunnerHostRepo repo;
  late DbServerRepo servers;
  late AppResult<SshExecResult> Function(String command) answer;
  var clock = _now;

  setUp(() async {
    clock = _now;
    db = AppDatabase(NativeDatabase.memory());
    servers = DbServerRepo(db, SshKeyScanner());
    for (final s in Seed.servers()) {
      await servers.save(s.copyWith(hostKeyFingerprint: 'SHA256:pinned'));
    }
    answer = (_) => Ok(SshExecResult(exitCode: 0, stdout: _statusOutput()));
    ssh = FakeSshConnector(onExec: (_, command) => answer(command));
    repo = SshRunnerHostRepo(db: db, servers: servers, ssh: ssh, clock: () => clock);
  });

  tearDown(() async {
    await repo.dispose();
    await db.close();
  });

  /// Listens like a visible Hosts tab; the latest list is in `hosts.last`.
  Future<List<List<RunnerHost>>> watch() async {
    final seen = <List<RunnerHost>>[];
    final sub = repo.watchHosts().listen(seen.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();
    return seen;
  }

  Future<RunnerHost> addHome() async =>
      (await repo.add(serverId: _serverId, name: 'Home server', probe: Seed.hostProbe)).valueOrNull!;

  test('probe: the kernel view over SSH, with suggested slots', () async {
    answer = (_) => const Ok(SshExecResult(exitCode: 0, stdout: _probeOutput));
    final p = (await repo.probe(_serverId)).valueOrNull!;
    expect(ssh.execLog.single, startsWith("sh -c '"));
    expect(ssh.execLog.single, contains('nproc'));
    expect((p.cpus, p.memoryMb, p.diskFreeGb, p.diskTotalGb), (8, 31889, 182.5, 468.0));
    expect(p.suggestedSlots, 3);
    expect(p.agentInstalled, isFalse);
  });

  test('probe errors: unreachable, unreadable output, unknown server', () async {
    answer = (_) => const Err(SshFailure("Couldn't reach home.lan:22 (No route to host)"));
    expect((await repo.probe(_serverId)).errorOrNull?.message, contains('No route to host'));

    answer = (_) => const Ok(SshExecResult(exitCode: 127, stdout: '', stderr: 'sh: not found'));
    expect(
      (await repo.probe(_serverId)).errorOrNull?.message,
      allOf(contains('nproc'), contains('sh: not found')),
    );

    expect((await repo.probe('nope')).errorOrNull, isA<NotFoundFailure>());
  });

  test('add stores the host with its probe; one host per server profile', () async {
    final host = await addHome();
    expect(host.id, 'host-$_serverId');
    final hosts = await watch();
    final listed = hosts.last.single;
    expect(listed.name, 'Home server');
    expect(listed.serverId, _serverId);
    expect(listed.labels, ['wp-ci', 'wp-deploy']);
    expect(listed.probe!.toJson(), Seed.hostProbe.toJson());

    expect((await repo.add(serverId: _serverId, name: 'Again')).errorOrNull?.message, contains('already'));
    expect((await repo.add(serverId: 'nope', name: 'X')).errorOrNull, isA<NotFoundFailure>());
    expect((await repo.add(serverId: 'nestofar-api-1', name: ' ')).isOk, isFalse);
  });

  test('watching reads status.json over SSH and keeps it', () async {
    await addHome();
    final hosts = await watch();
    await pumpEventQueue();
    expect(ssh.execLog.single, contains('.local/state/workpulse-agent/status.json'));
    final home = hosts.last.single;
    expect(home.status!.agentVersion, '0.3.0');
    expect(home.health(_now), HostHealth.online);
    expect(home.status!.busySlots('wp-ci'), 1);
    expect(home.status!.queuedJobs.single.name, 'check');
    expect(home.readError, isNull);

    final row = await db.select(db.runnerHosts).getSingle();
    expect(row.agentVersion, '0.3.0');
    expect(row.lastSeen!.toUtc(), _now);
    expect(jsonDecode(row.lastStatusJson!), jsonDecode(_statusJson()));
  });

  test('missed polls: an error at once, offline after two, the last status (last seen) kept', () async {
    await addHome();
    final hosts = await watch();
    await pumpEventQueue();
    expect(hosts.last.single.health(_now), HostHealth.online);

    answer = (_) => const Err(SshFailure("Couldn't reach home.lan:22 (No route to host)"));
    clock = _now.add(const Duration(seconds: 15));
    await repo.refresh();
    await pumpEventQueue();
    var home = hosts.last.single;
    expect(home.readError, contains('No route to host'));
    expect(home.offline, isFalse);
    expect(home.health(clock), HostHealth.online);

    clock = _now.add(const Duration(seconds: 30));
    await repo.refresh();
    await pumpEventQueue();
    home = hosts.last.single;
    expect(home.health(clock), HostHealth.offline);
    expect(home.status!.lastSeen, _now);

    // Back: online again.
    answer = (_) => Ok(
      SshExecResult(
        exitCode: 0,
        stdout: _statusOutput(status: _statusJson(at: clock)),
      ),
    );
    await repo.refresh();
    await pumpEventQueue();
    home = hosts.last.single;
    expect((home.health(clock), home.readError), (HostHealth.online, null));
  });

  test('a stopped agent container is offline within one poll', () async {
    answer = (_) => Ok(SshExecResult(exitCode: 0, stdout: _statusOutput(agent: 'docker-ok')));
    await addHome();
    final hosts = await watch();
    await pumpEventQueue();
    final home = hosts.last.single;
    expect(home.health(_now), HostHealth.offline);
    expect(home.readError, contains('wp-agent is stopped'));
  });

  test('no agent yet: says so; no status', () async {
    answer = (_) => const Ok(SshExecResult(exitCode: 0, stdout: '@@wp:agent\n@@wp:status\n@@wp:nostatus\n'));
    await addHome();
    final hosts = await watch();
    await pumpEventQueue();
    final home = hosts.last.single;
    expect(home.status, isNull);
    expect(home.readError, contains('not installed'));
    expect(home.health(_now), HostHealth.offline);
  });

  test('the last status survives a restart (offline shows last seen)', () async {
    await addHome();
    await repo.refresh();
    await repo.dispose();

    answer = (_) => const Err(SshFailure('Unlock the vault to reach the host'));
    repo = SshRunnerHostRepo(db: db, servers: servers, ssh: ssh, clock: () => clock);
    final hosts = await watch();
    await pumpEventQueue();
    final home = hosts.last.single;
    expect(home.status!.lastSeen, _now);
    expect(home.readError, contains('Unlock the vault'));
  });

  test('polls only while shown and in the foreground', () async {
    await addHome();
    repo.foreground = false;
    final sub = repo.watchHosts().listen((_) {});
    await pumpEventQueue();
    expect(ssh.execLog, isEmpty);

    repo.foreground = true;
    await pumpEventQueue();
    expect(ssh.execLog, hasLength(1));

    // Paused (off screen): coming back within the interval doesn't poll again.
    sub.pause();
    clock = _now.add(const Duration(seconds: 5));
    sub.resume();
    await pumpEventQueue();
    expect(ssh.execLog, hasLength(1));
    await sub.cancel();
  });

  test('remove forgets the host and its pins', () async {
    final host = await addHome();
    await db
        .into(db.projectHostPins)
        .insert(ProjectHostPinsCompanion.insert(projectId: 'p', hostId: host.id));
    expect((await repo.remove(host.id)).isOk, isTrue);
    expect(await db.select(db.runnerHosts).get(), isEmpty);
    expect(await db.select(db.projectHostPins).get(), isEmpty);
    expect((await repo.remove(host.id)).errorOrNull, isA<NotFoundFailure>());
  });

  test('deleting the server profile removes its host', () async {
    await addHome();
    await servers.delete(_serverId);
    expect(await db.select(db.runnerHosts).get(), isEmpty);
  });

  test('reads never overlap', () async {
    await addHome();
    var calls = 0;
    final slow = FakeSshConnector(
      onExec: (_, _) {
        calls++;
        return Ok(SshExecResult(exitCode: 0, stdout: _statusOutput()));
      },
    );
    final r = SshRunnerHostRepo(db: db, servers: servers, ssh: slow, clock: () => clock);
    addTearDown(r.dispose);
    await Future.wait([r.refresh(), r.refresh()]);
    expect(calls, 1);
  });
}
