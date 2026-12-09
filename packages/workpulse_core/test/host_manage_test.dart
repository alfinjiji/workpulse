import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

const _host = RunnerHost(id: 'host-home', name: 'Home server', serverId: 'home');

PipelineProject _p(
  String id, {
  bool enabled = true,
  HostMode mode = HostMode.pool,
  List<String> labels = const ['wp-ci', 'wp-deploy'],
  List<String> pinned = const [],
  int maxParallel = 2,
  OverflowPolicy overflow = const OverflowPolicy.never(),
}) => PipelineProject(
  projectId: id,
  repo: RepoRef('alfinjiji', id),
  enabled: enabled,
  hostMode: mode,
  hostLabels: labels,
  pinnedHostIds: pinned,
  maxParallel: maxParallel,
  overflow: overflow,
);

void main() {
  test('agent versions compare numerically; unknown is not outdated', () {
    expect(compareAgentVersions('0.10.0', '0.9.1'), greaterThan(0));
    expect(compareAgentVersions('0.2', '0.2.0'), 0);
    expect(compareAgentVersions('0.2.0-dev', '0.2.0'), 0);
    expect(agentOutdated('0.1.0', shipped: '0.2.0'), isTrue);
    expect(agentOutdated('0.2.0', shipped: '0.2.0'), isFalse);
    expect(agentOutdated(null), isFalse);
    expect(const RunnerHost(id: 'x', name: 'x').agentOutdated, isFalse);
  });

  test('reposForHost: enabled pool projects and pins of this host, with the classes it serves', () {
    final repos = reposForHost(_host, [
      _p('be', maxParallel: 3),
      _p('off', enabled: false),
      _p('hosted', mode: HostMode.hostedOnly),
      _p('pinned-here', mode: HostMode.pinned, pinned: ['host-home'], labels: ['wp-ci']),
      _p('pinned-elsewhere', mode: HostMode.pinned, pinned: ['host-other']),
      _p('gpu', labels: ['wp-gpu']),
    ]);
    expect([for (final (_, r) in repos) r.repo], ['alfinjiji/be', 'alfinjiji/pinned-here']);
    expect(repos.first.$2.slots, {'wp-ci': 3, 'wp-deploy': 1});
    expect(repos.first.$2.maxParallel, 3);
    expect(repos.last.$2.slots, {'wp-ci': 2});
  });

  test('public repos and unknown visibility are refused', () {
    final repos = reposForHost(_host, [_p('be'), _p('site')]);
    Project project(String id, bool? private) =>
        Project(id: id, name: id, repo: RepoRef('alfinjiji', id), isPrivate: private);
    expect(publicRepoProblem(repos, [project('be', true), project('site', true)]), isNull);
    expect(
      publicRepoProblem(repos, [project('be', true), project('site', false)]),
      allOf(contains('alfinjiji/site is public'), contains('never serve public repos')),
    );
    expect(
      publicRepoProblem(repos, [project('be', true), project('site', null)]),
      contains("Couldn't confirm"),
    );
    expect(publicRepoProblem(repos, [project('be', true)]), contains('alfinjiji/site'));
  });

  test('a new host gets schema 2, auto capacity, its repos and the drain flag', () {
    final c = buildAgentConfig(
      current: null,
      hostId: agentHostId('Home server'),
      hostName: 'Home server',
      configVersion: 1,
      draining: false,
      repos: [
        for (final (_, r) in reposForHost(_host, [_p('be')])) r,
      ],
    );
    expect(c, {
      'version': 2,
      'configVersion': 1,
      'hostId': 'home-server',
      'hostName': 'Home server',
      'runnerImage': 'workpulse-runner:22.04',
      'namePrefix': 'wp-home-server',
      'capacity': {'slotsMode': 'auto'},
      'draining': false,
      'repos': [
        {
          'repo': 'alfinjiji/be',
          'slots': {'wp-ci': 2, 'wp-deploy': 1},
          'maxParallel': 2,
        },
      ],
    });
    expect(runnerNameProblem(c), isNull);
    expect(jsonDecode(encodeAgentConfig(c)), c);
  });

  test('adopting a hand-written config keeps its names and tuning; WorkPulse owns repos and drain', () {
    final current = {
      'version': 2,
      'configVersion': 7,
      'hostId': 'home',
      'hostName': 'Home',
      'namePrefix': 'wp-home',
      'capacity': {'slotsMode': 'fixed', 'slots': 3},
      'dispatch': 'priority',
      'overflow': {'monthlyMinutes': 3000},
      'repos': [
        {
          'repo': 'alfinjiji/be',
          'slots': {'wp-ci': 1},
          'overflow': {'mode': 'no-host-online', 'minutesReserve': 400},
        },
        {
          'repo': 'alfinjiji/gone',
          'slots': {'wp-ci': 1},
        },
      ],
    };
    final c = buildAgentConfig(
      current: current,
      hostId: 'home-server',
      hostName: 'Home server',
      configVersion: 8,
      draining: true,
      repos: [
        for (final (_, r) in reposForHost(_host, [
          _p('be'),
          _p('fe', overflow: const OverflowPolicy.afterWait(Duration(seconds: 90))),
        ]))
          r,
      ],
    );
    expect(c['hostId'], 'home');
    expect(c['namePrefix'], 'wp-home');
    expect(c['capacity'], {'slotsMode': 'fixed', 'slots': 3});
    expect(c['dispatch'], 'priority');
    expect(c['overflow'], {'monthlyMinutes': 3000});
    expect(c['configVersion'], 8);
    expect(c['draining'], isTrue);
    final repos = (c['repos']! as List).cast<Map<String, Object?>>();
    expect([for (final r in repos) r['repo']], ['alfinjiji/be', 'alfinjiji/fe']);
    // Never in WorkPulse: the host's own overflow setting stays.
    expect(repos[0]['overflow'], {'mode': 'no-host-online', 'minutesReserve': 400});
    expect(repos[1]['overflow'], {'mode': 'wait', 'waitMinutes': 2});
    expect(repos[0]['slots'], {'wp-ci': 2, 'wp-deploy': 1});
  });

  test('schema 1 stays schema 1 (no capacity, no overflow keys added)', () {
    final c = buildAgentConfig(
      current: {'version': 1, 'configVersion': 2, 'hostId': 'home', 'repos': <Object?>[]},
      hostId: 'x',
      hostName: 'x',
      configVersion: 3,
      draining: false,
      repos: [
        for (final (_, r) in reposForHost(_host, [_p('be', overflow: const OverflowPolicy.always())])) r,
      ],
    );
    expect(c['version'], 1);
    expect(c.containsKey('capacity'), isFalse);
    expect((c['repos']! as List).single, isNot(contains('overflow')));
  });

  test('runner names over 64 characters are caught before pushing', () {
    final c = {
      'namePrefix': 'wp-${'x' * 40}',
      'repos': [
        {
          'repo': 'alfinjiji/nestofar-backend',
          'slots': {'wp-ci': 1},
        },
      ],
    };
    expect(runnerNameProblem(c), contains('longer than 64'));
  });

  test('agentHostId slugs and caps the name', () {
    expect(agentHostId('Home server'), 'home-server');
    expect(agentHostId('  Büro / Rack #2 '), 'b-ro-rack-2');
    expect(agentHostId('a very long host name indeed'), 'a-very-long-host');
    expect(agentHostId('!!!'), 'host');
  });

  test('host inspection: tools, a hand-set-up stack, where the PAT is', () {
    final i = parseHostInspection('''
@@wp:tools
docker
make
tar
compose
docker-ok
@@wp:project
/home/alfin/workpulse/infra/runners
@@wp:token
env
@@wp:config
{"version":2,"configVersion":4,"hostId":"home","repos":[]}
''');
    expect(i.missing, isNull);
    expect(i.handSetUp, isTrue);
    expect(i.hasPat, isTrue);
    expect(i.tokenOnHost, isFalse);
    expect(i.config?['configVersion'], 4);

    final managed = parseHostInspection(
      '@@wp:tools\ndocker\n@@wp:project\n/home/a/$kAgentStackDir/infra/runners\n',
    );
    expect(managed.handSetUp, isFalse);
    expect(managed.missing, 'The host needs the Docker compose plugin, make, tar (install, then try again)');
    expect(parseHostInspection('@@wp:tools\ndocker\ncompose\nmake\ntar\n').missing, contains('docker group'));
    expect(parseHostInspection('@@wp:tools\n@@wp:config\nnot json').config, isNull);
  });

  test('install progress', () {
    expect(parseInstallProgress('@@wp:exit\n@@wp:log\nStep 1/9\nStep 2/9\n\n').done, isFalse);
    expect(parseInstallProgress('@@wp:exit\n@@wp:log\nStep 1/9\nStep 2/9\n\n').lastLine, 'Step 2/9');
    final done = parseInstallProgress('@@wp:exit\n2\n@@wp:log\nmake: *** [up] Error 1\n');
    expect(done.exitCode, 2);
    expect(parseInstallProgress('@@wp:exit\n@@wp:log\n').lastLine, isNull);
  });

  test('scripts: secrets only on stdin, atomic writes, deregistering remove', () {
    final write = writeHomeFileScript(kAgentTokenPath);
    expect(write, contains('umask 077'));
    expect(write, contains('cat > "\$tmp"'));
    expect(write, contains('chmod 600'));
    expect(write, contains('mv -f "\$tmp" "\$f"'));
    expect(installScript(adoptDir: "/home/o'neil/infra"), contains(r"adopt='/home/o'\''neil/infra'"));
    expect(installScript(), contains('nohup sh -c'));
    expect(installScript(), contains('make up'));
    expect(removeHostScript, contains('docker compose -p workpulse-runners down --timeout 120'));
    expect(removeHostScript, contains('rm -f "\$HOME/$kAgentTokenPath"'));
  });

  test('the write script writes atomically with mode 0600', () async {
    final home = Directory.systemTemp.createTempSync('wp-home');
    addTearDown(() => home.deleteSync(recursive: true));
    final p = await Process.start(
      'sh',
      ['-c', writeHomeFileScript(kAgentTokenPath)],
      environment: {'HOME': home.path},
    );
    p.stdin.add(utf8.encode('github_pat_abc'));
    await p.stdin.close();
    expect(await p.exitCode, 0);
    final f = File('${home.path}/$kAgentTokenPath');
    expect(f.readAsStringSync(), 'github_pat_abc');
    expect(f.statSync().modeString(), 'rw-------');
    expect(Directory(f.parent.path).listSync(), hasLength(1), reason: 'no temp file left');
  });

  test('buildTar is read by tar, keeps modes and long paths', () async {
    final dir = Directory.systemTemp.createTempSync('wp-tar');
    addTearDown(() => dir.deleteSync(recursive: true));
    final long = '${'d' * 60}/${'e' * 60}/file.dart';
    final tar = buildTar([
      TarEntry('infra/runners/Makefile', utf8.encode('up:\n\techo hi\n')),
      TarEntry('infra/runners/runner-entrypoint.sh', utf8.encode('#!/bin/sh\n'), mode: 493),
      TarEntry(long, utf8.encode('x' * 1000)),
    ]);
    expect(tar.length % 512, 0);
    File('${dir.path}/a.tar').writeAsBytesSync(tar);
    final r = await Process.run('tar', ['xf', 'a.tar'], workingDirectory: dir.path);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(File('${dir.path}/infra/runners/Makefile').readAsStringSync(), 'up:\n\techo hi\n');
    expect(File('${dir.path}/infra/runners/runner-entrypoint.sh').statSync().modeString(), 'rwxr-xr-x');
    expect(File('${dir.path}/$long').lengthSync(), 1000);
    expect(buildTar([TarEntry('a', utf8.encode('1'))]), buildTar([TarEntry('a', utf8.encode('1'))]));
  });
}
