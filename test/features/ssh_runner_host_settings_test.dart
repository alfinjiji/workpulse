import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/features/deployments/data/db_pipeline_project_store.dart';
import 'package:workpulse/features/deployments/data/db_pipeline_queue_store.dart';
import 'package:workpulse/features/deployments/data/ssh_runner_host_repo.dart';
import 'package:workpulse/features/servers/data/db_server_repo.dart';
import 'package:workpulse/features/servers/data/ssh_key_scanner.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// Settings → Pipelines (#60) over SSH: saved host settings and the queue
/// policy land in config.json; an unreachable host stays pending and is
/// pushed on the next successful status read; the project / queue storage.
const _serverId = 'core-be-staging';
const _hostId = 'host-$_serverId';

const _settings = HostSettings(
  capacity: CapacityConfig(slotsMode: SlotsMode.fixed, slots: 2, cpuPerJob: 1, ramPerJobGb: 2),
  reserved: {prodDeploy: 1},
);

void main() {
  late AppDatabase db;
  late FakeSshConnector ssh;
  late SshRunnerHostRepo repo;
  late DbPipelineProjectStore projectStore;
  late DbPipelineQueueStore queueStore;
  late bool online;
  late int applied;
  final files = <String, String>{};

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final servers = DbServerRepo(db, SshKeyScanner());
    for (final s in Seed.servers()) {
      await servers.save(s.copyWith(hostKeyFingerprint: 'SHA256:pinned'));
    }
    projectStore = DbPipelineProjectStore(db);
    queueStore = DbPipelineQueueStore(db);
    online = true;
    applied = 0;
    files.clear();
    ssh = FakeSshConnector(
      onExec: (server, command) {
        if (!online) return Err(SshFailure("Couldn't reach ${server.address} (No route to host)"));
        if (command.contains('@@wp:tools')) {
          final config = files[kAgentConfigPath] ?? '';
          return Ok(
            SshExecResult(
              exitCode: 0,
              stdout:
                  '@@wp:tools\ndocker\nmake\ntar\ncompose\ndocker-ok\n@@wp:project\n\n@@wp:token\nfile\n'
                  '@@wp:config\n$config\n',
            ),
          );
        }
        if (command.contains('cat > "\$tmp"')) {
          final path = RegExp(r'f="\$HOME/([^"]+)"').firstMatch(command)!.group(1)!;
          files[path] = utf8.decode(ssh.execStdin.last!);
          applied = (jsonDecode(files[path]!) as Map<String, Object?>)['configVersion']! as int;
          return const Ok(SshExecResult(exitCode: 0, stdout: 'written'));
        }
        if (command.contains('@@wp:status')) {
          final status = jsonEncode({
            'hostId': 'home',
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
            'appliedConfigVersion': applied,
          });
          return Ok(SshExecResult(exitCode: 0, stdout: '@@wp:agent\n@@wp:status\n$status\n'));
        }
        return Ok(SshExecResult(exitCode: 1, stderr: 'unexpected: $command'));
      },
    );
    repo = SshRunnerHostRepo(
      db: db,
      servers: servers,
      ssh: ssh,
      pipelineProjects: () => projectStore.watch().first,
      projects: () async => [
        const Project(id: 'be', name: 'be', repo: RepoRef('alfinjiji', 'nestofar-be'), isPrivate: true),
      ],
      queueSettings: queueStore.read,
    );
    // No background polling: the tests read status explicitly with refresh().
    repo.foreground = false;
    await repo.add(serverId: _serverId, name: 'Home server', probe: Seed.hostProbe);
    await projectStore.save(
      const PipelineProject(
        projectId: 'be',
        repo: RepoRef('alfinjiji', 'nestofar-be'),
        enabled: true,
        maxParallel: 2,
        overflow: OverflowPolicy.noHostOnline(Duration(minutes: 5)),
        overflowMinutesReserve: 400,
      ),
    );
  });

  tearDown(() async {
    await repo.dispose();
    await db.close();
  });

  Future<RunnerHost> host() async {
    final sub = repo.watchHosts().listen((_) {});
    final h = (await repo.watchHosts().first).single;
    await sub.cancel();
    return h;
  }

  Map<String, Object?> config() => jsonDecode(files[kAgentConfigPath]!) as Map<String, Object?>;

  test('save: settings, labels and the queue policy are written to config.json and stored', () async {
    await queueStore.save(const PipelineQueueSettings(priorityDispatch: true, limits: {ciPr: 1}));
    final r = await repo.saveSettings(
      _hostId,
      settings: _settings,
      labels: const ['wp-ci'],
      enabled: true,
      draining: false,
    );
    expect(r.valueOrNull, 1);
    final c = config();
    expect(c['capacity'], _settings.capacity.toJson());
    expect(c['dispatch'], 'priority');
    expect((c['queue']! as Map)['reserved'], {prodDeploy: 1});
    expect((c['queue']! as Map)['limits'], {ciPr: 1});
    expect(c['repos'], [
      {
        'repo': 'alfinjiji/nestofar-be',
        'slots': {'wp-ci': 2},
        'maxParallel': 2,
        'overflow': {'mode': 'no-host-online', 'waitMinutes': 5, 'minutesReserve': 400},
      },
    ]);
    final h = await host();
    expect(h.settings, _settings);
    expect(h.labels, ['wp-ci']);
    expect(h.configVersion, 1);
    expect(h.configPushPending, isFalse);
  });

  test('offline: pending, then pushed on the next successful status read', () async {
    online = false;
    final r = await repo.saveSettings(
      _hostId,
      settings: _settings,
      labels: const ['wp-ci', 'wp-deploy'],
      enabled: true,
      draining: false,
    );
    expect(r.valueOrNull, isNull);
    expect(r.isOk, isTrue);
    expect(files, isEmpty);
    var h = await host();
    expect(h.configPushPending, isTrue);
    expect(h.settings, _settings); // saved locally

    // A project change while it is still offline: still pending.
    expect((await repo.applyConfig(_hostId)).valueOrNull, isNull);

    online = true;
    await repo.refresh();
    // The push runs in the background after the read.
    for (var i = 0; i < 20 && (await host()).configPushPending; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    h = await host();
    expect(h.configPushPending, isFalse);
    expect(h.configVersion, 1);
    expect(config()['capacity'], _settings.capacity.toJson());
    await repo.refresh();
    expect((await host()).status?.appliedConfigVersion, 1);
  });

  test('refused: a public repo blocks the save and nothing is stored', () async {
    await projectStore.save(
      const PipelineProject(projectId: 'site', repo: RepoRef('alfinjiji', 'site'), enabled: true),
    );
    final r = await repo.saveSettings(
      _hostId,
      settings: _settings,
      labels: const ['wp-ci'],
      enabled: true,
      draining: false,
    );
    expect(r.errorOrNull?.message, contains("Couldn't confirm alfinjiji/site is private"));
    expect((await host()).settings, isNull);
    expect(files, isEmpty);
  });

  test('invalid settings are refused', () async {
    final r = await repo.saveSettings(
      _hostId,
      settings: const HostSettings(capacity: CapacityConfig(slotsMode: SlotsMode.auto, cpuPerJob: 0)),
      labels: const ['wp-ci'],
      enabled: true,
      draining: false,
    );
    expect(r.errorOrNull?.message, 'CPU per job must be more than 0');
  });

  test(
    'project store: pins in project_host_pins (gone with the host), minutes reserve, labels mode',
    () async {
      await projectStore.save(
        const PipelineProject(
          projectId: 'api',
          repo: RepoRef('alfinjiji', 'api'),
          enabled: true,
          hostMode: HostMode.pinned,
          pinnedHostIds: [_hostId, 'no-such-host'],
          overflowMinutesReserve: 250,
        ),
      );
      var api = (await projectStore.watch().first).firstWhere((p) => p.projectId == 'api');
      expect(api.pinnedHostIds, [_hostId]);
      expect(api.overflowMinutesReserve, 250);
      expect((await db.select(db.projectHostPins).get()).single.hostId, _hostId);

      await projectStore.save(api.copyWith(hostMode: HostMode.labels, hostLabels: const ['wp-ci']));
      api = (await projectStore.watch().first).firstWhere((p) => p.projectId == 'api');
      expect(api.hostMode, HostMode.labels);
      expect(api.pinnedHostIds, isEmpty);
      expect(await db.select(db.projectHostPins).get(), isEmpty);

      await projectStore.save(api.copyWith(hostMode: HostMode.pinned, pinnedHostIds: const [_hostId]));
      await repo.remove(_hostId);
      api = (await projectStore.watch().first).firstWhere((p) => p.projectId == 'api');
      expect(api.pinnedHostIds, isEmpty);
    },
  );

  test('queue store: null until saved, round-trips, refuses invalid values', () async {
    expect(await queueStore.read(), isNull);
    const q = PipelineQueueSettings(idleTimeoutSeconds: 60, billingAccount: 'alfinjiji');
    expect((await queueStore.save(q)).isOk, isTrue);
    expect(await queueStore.watch().first, q);
    expect((await queueStore.save(q.copyWith(idleTimeoutSeconds: 1))).isOk, isFalse);
  });
}
