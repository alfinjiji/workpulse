import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:workpulse_runner_agent/workpulse_runner_agent.dart';

import 'fakes.dart';

const be = 'alfinjiji/nestofar-be';

AgentConfig config({bool draining = false, int configVersion = 1, int version = 1}) => AgentConfig.parse(
  jsonEncode({
    'version': version,
    'configVersion': configVersion,
    'hostId': 'home',
    'namePrefix': 'wp-home',
    'draining': draining,
    'repos': [
      {
        'repo': be,
        'slots': {'wp-ci': 2},
      },
    ],
  }),
);

void main() {
  late FakeGitHub gh;
  late FakeDocker docker;
  late MemorySink sink;
  late FakeClock clock;
  late List<String> logLines;
  late Supervisor sup;

  setUp(() {
    gh = FakeGitHub()..visibility[be] = 'private';
    docker = FakeDocker();
    docker.onRun = (spec) {
      if (spec.labels['workpulse.role'] == 'runner') {
        gh.register(
          spec.env['RUNNER_URL']!.replaceFirst('https://github.com/', ''),
          spec.env['RUNNER_NAME']!,
        );
      }
    };
    sink = MemorySink();
    clock = FakeClock();
    logLines = [];
    sup = Supervisor(
      github: gh,
      docker: docker,
      statusSink: sink,
      hostProbe: FakeProbe(),
      log: Log(sink: logLines.add),
      clock: () => clock.now,
      githubPollInterval: Duration.zero,
    );
  });

  void setBusy(String name) {
    final list = gh.runners[be]!;
    final i = list.indexWhere((r) => r.name == name);
    list[i] = RunnerInfo(id: list[i].id, name: name, online: true, busy: true);
  }

  Map<String, Object?> runner(String name) =>
      (sink.last['runners']! as List).cast<Map<String, Object?>>().firstWhere((r) => r['name'] == name);

  test('config: draining defaults to false, must be a bool', () {
    expect(config().draining, isFalse);
    expect(config(draining: true).draining, isTrue);
    expect(config(draining: true, version: 2).draining, isTrue);
    expect(
      () => AgentConfig.parse(
        jsonEncode({
          'version': 1,
          'configVersion': 1,
          'hostId': 'h',
          'draining': 'yes',
          'repos': <Object?>[],
        }),
      ),
      throwsA(isA<ConfigException>().having((e) => e.message, 'message', contains('draining'))),
    );
  });

  test('drain lets the running job finish, removes idle runners and starts none', () async {
    await sup.startup(config());
    await sup.tick();
    expect(docker.containers, hasLength(4));
    setBusy('wp-home-nestofar-be-wp-ci-1');
    await sup.tick();

    // WorkPulse pushes draining: true (configVersion 2); the agent reloads it.
    await sup.applyConfig(config(draining: true, configVersion: 2));
    clock.advance(const Duration(seconds: 5));
    await sup.tick();

    expect(sink.last['draining'], isTrue);
    expect(sink.last['appliedConfigVersion'], 2);
    // The busy runner keeps its job; the idle one is deregistered and removed.
    expect(
      docker.containers.keys,
      unorderedEquals(['runner-nestofar-be-wp-ci-1', 'dind-nestofar-be-wp-ci-1']),
    );
    expect(gh.deleted, ['wp-home-nestofar-be-wp-ci-2']);
    expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'busy');
    expect(runner('wp-home-nestofar-be-wp-ci-2')['state'], 'stopped');
    expect(logLines.where((l) => l.contains('draining: no new runners')), hasLength(1));

    // The job finishes: the runner exits and is not replaced.
    final tokens = gh.tokensIssued.length;
    docker.exit('runner-nestofar-be-wp-ci-1', 0);
    gh.runners[be]!.clear();
    for (var i = 0; i < 3; i++) {
      clock.advance(const Duration(seconds: 5));
      await sup.tick();
    }
    expect(docker.containers, isEmpty);
    expect(gh.tokensIssued, hasLength(tokens), reason: 'no new registration while draining');
    expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'stopped');
    expect(runner('wp-home-nestofar-be-wp-ci-1')['jobsCompleted'], 1);

    // Lifting the drain starts runners again.
    await sup.applyConfig(config(configVersion: 3));
    clock.advance(const Duration(seconds: 5));
    await sup.tick();
    expect(docker.containers, hasLength(4));
    expect(sink.last['draining'], isFalse);
    expect(logLines.where((l) => l.contains('drain lifted')), hasLength(1));
  });

  test('drain leaves a runner alone that GitHub says just took a job', () async {
    await sup.startup(config());
    await sup.tick();
    await sup.applyConfig(config(draining: true, configVersion: 2));
    // Our last poll said idle, but GitHub has handed it a job since.
    setBusy('wp-home-nestofar-be-wp-ci-2');
    await sup.tick();
    expect(docker.containers.keys, containsAll(['runner-nestofar-be-wp-ci-2', 'dind-nestofar-be-wp-ci-2']));
    expect(gh.deleted, ['wp-home-nestofar-be-wp-ci-1']);
  });

  test('a host that starts drained registers nothing', () async {
    await sup.startup(config(draining: true));
    await sup.tick();
    expect(docker.containers, isEmpty);
    expect(gh.tokensIssued, isEmpty);
    expect(sink.last['draining'], isTrue);
  });

  group('PatSource', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('wp-pat'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('prefers github.token, falls back to WP_RUNNER_PAT, picks up a rotated token', () {
      final file = File('${dir.path}/github.token');
      final pats = PatSource(file: file, env: 'github_pat_fromenv');
      expect(pats.poll(), 'github_pat_fromenv');
      expect(pats.source, 'WP_RUNNER_PAT');
      expect(pats.poll(), isNull, reason: 'unchanged');

      file.writeAsStringSync('github_pat_first\n');
      expect(pats.poll(), 'github_pat_first');
      expect(pats.source, 'github.token');
      expect(pats.poll(), isNull);

      // WorkPulse rotates it: tmp + mv, a new mtime.
      final tmp = File('${dir.path}/github.token.tmp')..writeAsStringSync('github_pat_second');
      tmp.setLastModifiedSync(DateTime.now().add(const Duration(seconds: 5)));
      tmp.renameSync(file.path);
      expect(pats.poll(), 'github_pat_second');
      expect(pats.value, 'github_pat_second');

      file.deleteSync();
      expect(pats.poll(), 'github_pat_fromenv');
    });

    test('no file and no env: empty', () {
      final pats = PatSource(file: File('${dir.path}/github.token'));
      expect(pats.poll(), '');
      expect(pats.source, isNull);
    });
  });
}
