import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/core/logging/crash_reporting.dart';
import 'package:workpulse/features/deployments/data/ssh_runner_host_repo.dart';
import 'package:workpulse/features/servers/data/db_server_repo.dart';
import 'package:workpulse/features/servers/data/ssh_key_scanner.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// Managing runner hosts over SSH (#51): the command sequence against a
/// fake `exec`, what goes on stdin, what is stored, and that the runner PAT
/// never reaches the database, the log or an error message.
const _serverId = 'core-be-staging';
const _pat = 'github_pat_11ABCDEFG0123456789_abcdefghijklmnopqrstuvwxyz';
const _hostId = 'host-$_serverId';

String _inspect({
  String tools = 'docker\nmake\ntar\ncompose\ndocker-ok',
  String project = '',
  String token = '',
  String config = '',
}) => '@@wp:tools\n$tools\n@@wp:project\n$project\n@@wp:token\n$token\n@@wp:config\n$config\n';

PipelineProject _pipeline(String name, {bool enabled = true}) =>
    PipelineProject(projectId: name, repo: RepoRef('alfinjiji', name), enabled: enabled, maxParallel: 2);

Project _project(String name, bool? private) =>
    Project(id: name, name: name, repo: RepoRef('alfinjiji', name), isPrivate: private);

void main() {
  late AppDatabase db;
  late FakeSshConnector ssh;
  late EncryptedVaultRepo vault;
  late SshRunnerHostRepo repo;
  late List<PipelineProject> pipelines;
  late List<Project> projects;
  late String inspectOut;
  late List<String> progress;
  late List<String> logs;
  final files = <String, String>{};

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final servers = DbServerRepo(db, SshKeyScanner());
    for (final s in Seed.servers()) {
      await servers.save(s.copyWith(hostKeyFingerprint: 'SHA256:pinned'));
    }
    vault = EncryptedVaultRepo(
      MemoryVaultStore(),
      newKdf: () => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1),
    );
    await vault.create('test');
    pipelines = [_pipeline('nestofar-be')];
    projects = [_project('nestofar-be', true)];
    inspectOut = _inspect();
    progress = [
      '@@wp:exit\n@@wp:log\nStep 3/9 : RUN apt-get install\n',
      '@@wp:exit\n0\n@@wp:log\nwp-agent started.\n',
    ];
    files.clear();
    ssh = FakeSshConnector(
      onExec: (_, command) {
        final stdin = ssh.execStdin.last;
        if (command.contains('@@wp:tools')) return Ok(SshExecResult(exitCode: 0, stdout: inspectOut));
        if (command.contains('cat > "\$tmp"')) {
          final path = RegExp(r'f="\$HOME/([^"]+)"').firstMatch(command)!.group(1)!;
          files[path] = utf8.decode(stdin!);
          return const Ok(SshExecResult(exitCode: 0, stdout: 'written'));
        }
        if (command.contains('tar xzf -')) return const Ok(SshExecResult(exitCode: 0, stdout: 'started'));
        if (command.contains('@@wp:exit')) {
          return Ok(
            SshExecResult(exitCode: 0, stdout: progress.length > 1 ? progress.removeAt(0) : progress.first),
          );
        }
        if (command.contains('compose -p workpulse-runners down')) {
          return const Ok(SshExecResult(exitCode: 0, stdout: 'removed'));
        }
        if (command.contains('@@wp:status')) {
          return const Ok(SshExecResult(exitCode: 0, stdout: '@@wp:agent\n@@wp:status\n@@wp:nostatus\n'));
        }
        return Ok(SshExecResult(exitCode: 1, stderr: 'unexpected: $command'));
      },
    );
    repo = SshRunnerHostRepo(
      db: db,
      servers: servers,
      ssh: ssh,
      vault: vault,
      pipelineProjects: () async => pipelines,
      projects: () async => projects,
      bundle: () async => [1, 2, 3],
      installPoll: Duration.zero,
    );
    logs = [];
    Logger.root.level = Level.ALL;
    final sub = Logger.root.onRecord.listen((r) => logs.add('${r.message} ${r.error ?? ''}'));
    addTearDown(sub.cancel);
    await repo.add(serverId: _serverId, name: 'Home server', probe: Seed.hostProbe);
  });

  tearDown(() async {
    await repo.dispose();
    await db.close();
  });

  Future<RunnerHostRow> row() => db.select(db.runnerHosts).getSingle();
  Map<String, Object?> config() => jsonDecode(files[kAgentConfigPath]!) as Map<String, Object?>;

  test('install: PAT to the vault and github.token (stdin only), config, upload, make up followed', () async {
    final r = await repo.install(_hostId, runnerPat: _pat);
    expect(r.valueOrNull, contains('wp-agent $kAgentVersion is up on Home server (installed; config v1)'));

    final steps = [
      for (final c in ssh.execLog)
        if (c.contains('@@wp:tools'))
          'inspect'
        else if (c.contains('cat > "\$tmp"'))
          'write ${RegExp(r'f="\$HOME/([^"]+)"').firstMatch(c)!.group(1)}'
        else if (c.contains('tar xzf -'))
          'upload'
        else if (c.contains('@@wp:exit'))
          'progress'
        else
          'other',
    ];
    expect(steps.take(6), [
      'inspect',
      'write $kAgentTokenPath',
      'write $kAgentConfigPath',
      'upload',
      'progress',
      'progress',
    ]);
    expect(files[kAgentTokenPath], _pat);
    expect(ssh.execStdin[ssh.execLog.indexWhere((c) => c.contains('tar xzf -'))], [1, 2, 3]);
    expect(ssh.execLog.firstWhere((c) => c.contains('tar xzf -')), contains('make up'));

    // The PAT only ever travelled on stdin, never in a command line.
    expect(ssh.execLog.where((c) => c.contains(_pat)), isEmpty);
    final c = config();
    expect(c['configVersion'], 1);
    expect(c['draining'], isFalse);
    expect(c['hostId'], 'home-server');
    expect((c['repos']! as List).single, containsPair('repo', 'alfinjiji/nestofar-be'));

    final stored = await row();
    final ref = (jsonDecode(stored.configJson) as Map)['patVaultRef'] as String;
    expect((await vault.reveal(ref)).valueOrNull, _pat);
    expect((await repo.watchHosts().first).single.hasRunnerPat, isTrue);
    expect((await repo.watchHosts().first).single.configVersion, 1);
  });

  test('the PAT is absent from the database, the log and failures', () async {
    // A failing make up whose output echoes the PAT.
    progress = ['@@wp:exit\n2\n@@wp:log\ncurl -H "Authorization: Bearer $_pat"\nError: $_pat rejected\n'];
    final r = await repo.install(_hostId, runnerPat: _pat);
    final message = r.errorOrNull!.message;
    expect(message, contains('`make up` failed on Home server (exit 2)'));
    expect(message, isNot(contains(_pat)));
    await repo.setRunnerPat(_hostId, '${_pat}2');

    final dump = [
      for (final t in ['runner_hosts', 'servers', 'settings'])
        for (final row in await db.customSelect('SELECT * FROM $t').get()) jsonEncode(row.data),
    ].join('\n');
    expect(dump, isNot(contains(_pat)));
    expect(logs.join('\n'), isNot(contains(_pat)));
    expect(logs.join('\n'), contains('wrote the runner PAT'));
    // A crash report built from the failure is scrubbed too.
    expect(scrubText('Unhandled: $message $_pat'), isNot(contains(_pat)));
  });

  test('a hand-set-up stack is adopted: its .env PAT and config kept, one compose project', () async {
    inspectOut = _inspect(
      project: '/home/alfin/workpulse/infra/runners',
      token: 'env',
      config: jsonEncode({
        'version': 2,
        'configVersion': 5,
        'hostId': 'home',
        'namePrefix': 'wp-home',
        'capacity': {'slotsMode': 'fixed', 'slots': 2},
        'repos': <Object?>[],
      }),
    );
    final r = await repo.install(_hostId);
    expect(
      r.valueOrNull,
      contains('adopted the stack set up by hand in /home/alfin/workpulse/infra/runners'),
    );
    expect(files.containsKey(kAgentTokenPath), isFalse, reason: 'its .env PAT stays');
    final upload = ssh.execLog.firstWhere((c) => c.contains('tar xzf -'));
    expect(upload, contains('/home/alfin/workpulse/infra/runners'));
    final c = config();
    expect(c['configVersion'], 6);
    expect((c['hostId'], c['namePrefix']), ('home', 'wp-home'));
    expect(c['capacity'], {'slotsMode': 'fixed', 'slots': 2});
  });

  test('install needs a PAT somewhere and the tools on the host', () async {
    expect((await repo.install(_hostId)).errorOrNull?.message, contains('no runner PAT yet'));
    inspectOut = _inspect(tools: 'docker\ntar');
    expect(
      (await repo.install(_hostId, runnerPat: _pat)).errorOrNull?.message,
      contains('compose plugin, make'),
    );
    expect(ssh.execLog.where((c) => c.contains('tar xzf -')), isEmpty);
  });

  test('public repos and unknown visibility are never pushed', () async {
    pipelines = [_pipeline('nestofar-be'), _pipeline('site')];
    projects = [_project('nestofar-be', true), _project('site', false)];
    inspectOut = _inspect(token: 'file');
    expect((await repo.pushConfig(_hostId)).errorOrNull?.message, contains('alfinjiji/site is public'));
    expect((await repo.install(_hostId)).errorOrNull?.message, contains('alfinjiji/site is public'));
    projects = [_project('nestofar-be', true), _project('site', null)];
    expect(
      (await repo.pushConfig(_hostId)).errorOrNull?.message,
      contains("Couldn't confirm alfinjiji/site"),
    );
    expect(files, isEmpty);
    expect(ssh.execLog.where((c) => c.contains('tar xzf -')), isEmpty);
  });

  test('config pushes bump configVersion; drain, resume, disable and enable', () async {
    expect((await repo.pushConfig(_hostId)).valueOrNull, 1);
    expect((await repo.pushConfig(_hostId)).valueOrNull, 2);

    expect((await repo.setDraining(_hostId, true)).isOk, isTrue);
    expect((config()['configVersion'], config()['draining']), (3, true));
    expect((await row()).draining, isTrue);

    expect((await repo.setDraining(_hostId, false)).isOk, isTrue);
    expect(config()['draining'], isFalse);

    expect((await repo.setEnabled(_hostId, false)).isOk, isTrue);
    expect(config()['draining'], isTrue, reason: 'disabled hosts are drained');
    expect(((await row()).enabled, (await row()).draining), (false, false));
    // Disabled hosts aren't polled.
    final polls = ssh.execLog.where((c) => c.contains('@@wp:status')).length;
    await repo.refresh();
    expect(ssh.execLog.where((c) => c.contains('@@wp:status')).length, polls);

    expect((await repo.setEnabled(_hostId, true)).isOk, isTrue);
    expect((config()['configVersion'], config()['draining']), (6, false));
    final host = (await repo.watchHosts().first).single;
    expect((host.enabled, host.draining, host.configVersion), (true, false, 6));
  });

  test('a failed push leaves the row as it was', () async {
    pipelines = [_pipeline('site')];
    projects = [_project('site', false)];
    expect((await repo.setDraining(_hostId, true)).isOk, isFalse);
    expect((await row()).draining, isFalse);
  });

  test('remove with stopAgent: compose down (agent deregisters), PAT file gone, then forgotten', () async {
    final r = await repo.remove(_hostId, stopAgent: true);
    expect(r.isOk, isTrue);
    final cmd = ssh.execLog.last;
    expect(cmd, contains('docker compose -p workpulse-runners down --timeout 120'));
    expect(cmd, contains('rm -f "\$HOME/$kAgentTokenPath"'));
    expect(await db.select(db.runnerHosts).get(), isEmpty);
  });

  test('remove with stopAgent keeps the host when the host can not be reached', () async {
    ssh.onExec = (_, _) => const Err(SshFailure("Couldn't reach home.lan:22"));
    expect((await repo.remove(_hostId, stopAgent: true)).errorOrNull?.message, contains("Couldn't reach"));
    expect(await db.select(db.runnerHosts).get(), hasLength(1));
    expect((await repo.remove(_hostId)).isOk, isTrue);
  });

  test('one operation per host at a time; progress shows on the host', () async {
    final seen = <String?>[];
    final sub = repo.watchHosts().listen((h) => seen.add(h.single.activity));
    addTearDown(sub.cancel);
    await pumpEventQueue();
    final first = repo.install(_hostId, runnerPat: _pat);
    expect((await repo.pushConfig(_hostId)).errorOrNull?.message, contains('Busy with the host'));
    await first;
    await pumpEventQueue();
    expect(
      seen,
      containsAllInOrder([
        'Checking the host…',
        'Uploading the stack…',
        'Installing: Step 3/9 : RUN apt-get install',
        null,
      ]),
    );
  });
}
