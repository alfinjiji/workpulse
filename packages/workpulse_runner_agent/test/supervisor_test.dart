import 'dart:convert';

import 'package:test/test.dart';
import 'package:workpulse_runner_agent/workpulse_runner_agent.dart';

import 'fakes.dart';

const be = 'alfinjiji/nestofar-be';
const pub = 'alfinjiji/workpulse';

AgentConfig config({List<Map<String, Object?>>? repos, int configVersion = 1}) => AgentConfig.parse(
  jsonEncode({
    'version': 1,
    'configVersion': configVersion,
    'hostId': 'home',
    'hostName': 'Home server',
    'namePrefix': 'wp-home',
    'repos':
        repos ??
        [
          {
            'repo': be,
            'slots': {'wp-ci': 1},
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
    gh = FakeGitHub()
      ..visibility[be] = 'private'
      ..visibility[pub] = 'public';
    docker = FakeDocker();
    // config.sh registering the runner on GitHub when its container starts.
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

  Map<String, Object?> runner(String name) =>
      (sink.last['runners']! as List).cast<Map<String, Object?>>().firstWhere((r) => r['name'] == name);

  test('starts a runner + dind pair per slot with labels, volumes only and the token kept secret', () async {
    await sup.startup(config());
    await sup.tick();

    expect(
      docker.containers.keys,
      unorderedEquals(['dind-nestofar-be-wp-ci-1', 'runner-nestofar-be-wp-ci-1']),
    );
    expect(docker.networks.keys, ['wp-net-nestofar-be-wp-ci-1']);
    expect(
      docker.volumes.keys,
      unorderedEquals([
        'wp-dind-nestofar-be-wp-ci-1',
        'wp-certs-nestofar-be-wp-ci-1',
        'wp-sock-nestofar-be-wp-ci-1',
        'wp-work-nestofar-be-wp-ci-1',
        'wp-toolcache-nestofar-be-wp-ci-1',
      ]),
    );
    expect(docker.volumes['wp-toolcache-nestofar-be-wp-ci-1']![kindLabel], kindCache);
    for (final labels in [...docker.volumes.values, ...docker.networks.values]) {
      expect(labels, containsPair(agentLabel, '1'));
      expect(labels, containsPair(slotLabel, 'nestofar-be-wp-ci-1'));
    }

    final dind = docker.containers['dind-nestofar-be-wp-ci-1']!.spec;
    expect(dind.privileged, isTrue);
    expect(dind.image, 'docker:dind');
    expect(dind.env['DOCKER_TLS_CERTDIR'], '/certs');
    expect(dind.command, contains('--host=unix:///dind-sock/docker.sock'));
    expect(dind.labels, containsPair(agentLabel, '1'));

    final r = docker.containers['runner-nestofar-be-wp-ci-1']!.spec;
    expect(r.privileged, isFalse);
    expect(r.image, 'workpulse-runner:22.04');
    expect(r.network, 'wp-net-nestofar-be-wp-ci-1');
    expect(r.env['RUNNER_NAME'], 'wp-home-nestofar-be-wp-ci-1');
    expect(r.env['RUNNER_LABELS'], 'workpulse,wp-ci');
    expect(r.env['RUNNER_URL'], 'https://github.com/$be');
    expect(r.env.values.join(), isNot(contains('REGTOKEN')));
    expect(r.secretEnv, {'RUNNER_TOKEN': gh.tokensIssued.single});
    expect(r.mounts.map((m) => m.target), contains('/opt/hostedtoolcache'));
    expect(r.mounts.firstWhere((m) => m.target == '/certs').readOnly, isTrue);

    expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'starting');
    await sup.tick();
    expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'idle', reason: 'registered and online');
    expect(logLines.join('\n'), isNot(contains('REGTOKEN')));
  });

  test('refuses public and internal repos with a clear error; other repos keep working', () async {
    gh.visibility['alfinjiji/inside'] = 'internal';
    await sup.startup(
      config(
        repos: [
          {
            'repo': pub,
            'slots': {'wp-ci': 1},
          },
          {
            'repo': 'alfinjiji/inside',
            'slots': {'wp-ci': 1},
          },
          {
            'repo': be,
            'slots': {'wp-ci': 1},
          },
        ],
      ),
    );
    await sup.tick();

    expect(
      docker.containers.keys,
      unorderedEquals(['dind-nestofar-be-wp-ci-1', 'runner-nestofar-be-wp-ci-1']),
    );
    expect(gh.tokensIssued, hasLength(1));
    final refused = (sink.last['refusedRepos']! as List).cast<Map<String, Object?>>();
    expect(refused.map((r) => r['repo']), unorderedEquals([pub, 'alfinjiji/inside']));
    expect(refused.first['reason'], contains('public repository'));
    expect(runner('wp-home-workpulse-wp-ci-1')['state'], 'error');
    expect(runner('wp-home-workpulse-wp-ci-1')['lastError'], contains('only allowed on private repos'));
    expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'starting');
    expect(logLines.where((l) => l.contains('REFUSED $pub')), hasLength(1));
  });

  test('recreates and re-registers the pair after the runner finishes its one job', () async {
    await sup.startup(config());
    await sup.tick();
    final firstToken = gh.tokensIssued.single;

    docker.exit('runner-nestofar-be-wp-ci-1', 0);
    // Ephemeral runners deregister themselves after the job.
    gh.runners[be]!.clear();
    clock.advance(const Duration(seconds: 5));
    await sup.tick();

    expect(gh.tokensIssued, hasLength(2));
    expect(gh.tokensIssued.last, isNot(firstToken));
    expect(docker.runs.where((s) => s.name == 'runner-nestofar-be-wp-ci-1'), hasLength(2));
    expect(docker.containers['runner-nestofar-be-wp-ci-1']!.running, isTrue);
    expect(
      docker.containers['runner-nestofar-be-wp-ci-1']!.spec.secretEnv['RUNNER_TOKEN'],
      gh.tokensIssued.last,
    );
    expect(runner('wp-home-nestofar-be-wp-ci-1')['jobsCompleted'], 1);
    expect(runner('wp-home-nestofar-be-wp-ci-1')['lastError'], isNull);
  });

  test('reports busy while GitHub says the runner has a job', () async {
    await sup.startup(config());
    await sup.tick();
    gh.register(be, 'wp-home-nestofar-be-wp-ci-1', busy: true);
    await sup.tick();
    expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'busy');
  });

  test('a crashed runner is recycled with exponential backoff', () async {
    await sup.startup(config());
    await sup.tick();

    docker.exit('runner-nestofar-be-wp-ci-1', 1);
    await sup.tick();
    expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'error');
    expect(runner('wp-home-nestofar-be-wp-ci-1')['lastError'], 'runner exited with code 1');
    expect(docker.containers, isEmpty);
    expect(gh.deleted, ['wp-home-nestofar-be-wp-ci-1']);

    clock.advance(const Duration(seconds: 4));
    await sup.tick();
    expect(docker.containers, isEmpty, reason: 'still backing off');

    clock.advance(const Duration(seconds: 1));
    await sup.tick();
    expect(docker.containers, hasLength(2));
    expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'starting');
  });

  test('registration token failures back off and show up in status', () async {
    gh.tokenError = GitHubException('registration token for $be: 401 Bad credentials', statusCode: 401);
    await sup.startup(config());
    await sup.tick();
    expect(docker.containers, isEmpty);
    expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'error');
    final errors = (sink.last['errors']! as List).cast<Map<String, Object?>>();
    expect(errors.last['message'], contains('401 Bad credentials'));

    gh.tokenError = null;
    clock.advance(const Duration(seconds: 5));
    await sup.tick();
    expect(docker.containers, hasLength(2));
  });

  test('a repo that turns public while runners are up loses them', () async {
    await sup.startup(config());
    await sup.tick();
    gh.visibility[be] = 'public';
    clock.advance(const Duration(minutes: 2));
    await sup.tick();
    expect(docker.containers, isEmpty);
    expect(gh.runners[be], isEmpty);
    expect((sink.last['refusedRepos']! as List), hasLength(1));
  });

  test('shutdown deregisters every runner and removes all labelled resources but the tool cache', () async {
    await sup.startup(
      config(
        repos: [
          {
            'repo': be,
            'slots': {'wp-ci': 2},
          },
        ],
      ),
    );
    await sup.tick();
    expect(gh.runners[be], hasLength(2));
    gh.register('other/repo', 'not-ours');

    await sup.shutdown();

    expect(gh.runners[be], isEmpty);
    expect(gh.deleted, unorderedEquals(['wp-home-nestofar-be-wp-ci-1', 'wp-home-nestofar-be-wp-ci-2']));
    expect(gh.runners['other/repo'], hasLength(1));
    expect(docker.containers, isEmpty);
    expect(docker.networks, isEmpty);
    expect(
      docker.volumes.keys,
      unorderedEquals(['wp-toolcache-nestofar-be-wp-ci-1', 'wp-toolcache-nestofar-be-wp-ci-2']),
    );
    final runners = (sink.last['runners']! as List).cast<Map<String, Object?>>();
    expect(runners.map((r) => r['state']), everyElement('stopped'));
  });

  test('startup removes labelled leftovers of a previous run and nothing else', () async {
    docker.containers['runner-old'] = FakeContainer(
      ContainerSpec(name: 'runner-old', image: 'x', labels: {agentLabel: '1'}),
    );
    docker.containers['someone-elses-db'] = FakeContainer(
      ContainerSpec(name: 'someone-elses-db', image: 'postgres', labels: {}),
    );
    docker.volumes['wp-dind-old'] = {agentLabel: '1'};
    docker.volumes['wp-toolcache-old'] = {agentLabel: '1', kindLabel: kindCache};
    docker.volumes['pgdata'] = {};
    docker.networks['wp-net-old'] = {agentLabel: '1'};
    gh.register(be, 'wp-home-nestofar-be-wp-ci-1', online: false);

    await sup.startup(config());

    expect(docker.containers.keys, ['someone-elses-db']);
    expect(docker.volumes.keys, unorderedEquals(['wp-toolcache-old', 'pgdata']));
    expect(docker.networks, isEmpty);
    expect(gh.deleted, ['wp-home-nestofar-be-wp-ci-1']);
  });

  test('applying a config without a slot tears that slot down', () async {
    await sup.startup(
      config(
        repos: [
          {
            'repo': be,
            'slots': {'wp-ci': 1, 'wp-deploy': 1},
          },
        ],
      ),
    );
    await sup.tick();
    expect(docker.containers, hasLength(4));

    await sup.applyConfig(config(configVersion: 2));
    await sup.tick();
    expect(
      docker.containers.keys,
      unorderedEquals(['dind-nestofar-be-wp-ci-1', 'runner-nestofar-be-wp-ci-1']),
    );
    expect(gh.deleted, ['wp-home-nestofar-be-wp-deploy-1']);
    expect(sink.last['appliedConfigVersion'], 2);
    expect(sink.last['slots'], {'wp-ci': 1});
  });

  test('status.json has the contract shape', () async {
    await sup.startup(
      config(
        repos: [
          {
            'repo': be,
            'slots': {'wp-ci': 2, 'wp-deploy': 1},
          },
        ],
      ),
    );
    await sup.tick();
    await sup.tick();
    final s = sink.last;
    expect(s.keys.toSet(), {
      'schemaVersion',
      'hostId',
      'hostName',
      'agentVersion',
      'appliedConfigVersion',
      'updatedAt',
      'startedAt',
      'capability',
      'load',
      'gate',
      'draining',
      'capacity',
      'slots',
      'runners',
      'dispatch',
      'classSlots',
      'queuedJobs',
      'overflow',
      'refusedRepos',
      'errors',
      'lastError',
    });
    expect(s['dispatch'], 'simple');
    expect(s['draining'], isFalse);
    expect(s['classSlots'], isEmpty);
    expect(s['queuedJobs'], isEmpty);
    expect(s['schemaVersion'], 1);
    expect(s['hostId'], 'home');
    expect(s['hostName'], 'Home server');
    expect(s['agentVersion'], agentVersion);
    expect(s['appliedConfigVersion'], 1);
    expect(s['updatedAt'], '2026-12-08T09:00:00Z');
    expect(s['startedAt'], '2026-12-08T09:00:00Z');
    expect(s['capability'], {
      'cpus': 8,
      'memoryMb': 31890,
      'arch': 'x64',
      'os': 'linux',
      'classes': ['wp-ci', 'wp-deploy'],
      'diskFreeGb': null,
    });
    expect(s['load'], {'load1': 0.8, 'cpuPercent': null, 'memoryUsedPercent': 41.2, 'diskFreeGb': null});
    expect(s['gate'], isNull);
    expect(s['capacity'], isNull, reason: 'schema 1: fixed slots, no capacity block');
    for (final c in docker.containers.values) {
      expect(c.spec.limits, isNull, reason: 'schema 1 containers stay unlimited');
    }
    expect(s['slots'], {'wp-ci': 2, 'wp-deploy': 1});
    expect(s['queuedJobs'], isEmpty);
    expect(s['refusedRepos'], isEmpty);
    expect(s['errors'], isEmpty);
    final r = (s['runners']! as List).first as Map<String, Object?>;
    expect(r, {
      'name': 'wp-home-nestofar-be-wp-ci-1',
      'slotId': 'nestofar-be-wp-ci-1',
      'repo': be,
      'class': 'wp-ci',
      'state': 'idle',
      'since': '2026-12-08T09:00:00Z',
      'jobsCompleted': 0,
      'lastError': null,
      'priorityClass': null,
      'job': null,
      'startedAt': null,
    });
    // Round-trips as JSON.
    expect(jsonDecode(jsonEncode(s)), s);
  });

  test('without a config the agent still writes status with the error', () async {
    sup.fallbackHostId = 'box';
    sup.recordError('config.json not found at /x');
    await sup.startup(null);
    await sup.tick();
    expect(sink.last['hostId'], 'box');
    expect(sink.last['appliedConfigVersion'], isNull);
    expect(sink.last['runners'], isEmpty);
    expect((sink.last['errors']! as List).single, containsPair('message', 'config.json not found at /x'));
  });

  test('run() stops on stop() and shuts down', () async {
    final s = Supervisor(
      github: gh,
      docker: docker,
      statusSink: sink,
      hostProbe: FakeProbe(),
      log: Log(sink: logLines.add),
      tickInterval: const Duration(hours: 1),
    );
    await s.startup(config());
    final done = s.run();
    await Future<void>.delayed(Duration.zero);
    s.stop();
    await done;
    expect(docker.containers, isEmpty);
    expect(gh.runners[be], isEmpty);
  });

  test('backoff doubles from 5s and caps at 5min', () {
    const min = Duration(seconds: 5), max = Duration(minutes: 5);
    expect([1, 2, 3, 4, 7, 8, 100].map((f) => Supervisor.backoff(f, min, max).inSeconds), [
      5,
      10,
      20,
      40,
      300,
      300,
      300,
    ]);
  });

  test('Log masks secrets', () {
    final lines = <String>[];
    final log = Log(sink: lines.add)
      ..addSecret('github_pat_ABCDEFGHIJ', pinned: true)
      ..addSecret('AAAAREGTOKEN');
    log.error('oops github_pat_ABCDEFGHIJ and AAAAREGTOKEN');
    expect(lines.single, endsWith('oops *** and ***'));
  });

  test('parseLabels', () {
    expect(parseLabels('workpulse.agent=1,workpulse.slot=a-wp-ci-1'), {
      'workpulse.agent': '1',
      'workpulse.slot': 'a-wp-ci-1',
    });
    expect(parseLabels(''), isEmpty);
  });
}
