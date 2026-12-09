import 'dart:convert';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart'
    show HostStatus, PriorityQueueConfig, ciMain, ciPr, otherClass, prodDeploy, stagingDeploy;
import 'package:workpulse_runner_agent/workpulse_runner_agent.dart';

import 'fakes.dart';

const be = 'alfinjiji/nestofar-be';
const fe = 'alfinjiji/nestofar-fe';
const ci = ['self-hosted', 'workpulse', 'wp-ci'];
const deploy = ['self-hosted', 'workpulse', 'wp-deploy'];

Map<String, Object?> priorityJson({
  Map<String, Object?>? capacity,
  Map<String, Object?>? queue,
  List<Map<String, Object?>>? repos,
  int configVersion = 1,
  String dispatch = 'priority',
}) => {
  'version': 2,
  'configVersion': configVersion,
  'hostId': 'home',
  'namePrefix': 'wp-home',
  'dispatch': dispatch,
  'capacity': capacity ?? {'slotsMode': 'fixed', 'slots': 3},
  'queue': ?queue,
  'repos':
      repos ??
      [
        {
          'repo': be,
          'slots': {'wp-ci': 3, 'wp-deploy': 1},
        },
        {
          'repo': fe,
          'slots': {'wp-ci': 3, 'wp-deploy': 1},
        },
      ],
};

AgentConfig priority({
  Map<String, Object?>? capacity,
  Map<String, Object?>? queue,
  List<Map<String, Object?>>? repos,
  int configVersion = 1,
  String dispatch = 'priority',
}) => AgentConfig.parse(
  jsonEncode(
    priorityJson(
      capacity: capacity,
      queue: queue,
      repos: repos,
      configVersion: configVersion,
      dispatch: dispatch,
    ),
  ),
);

void main() {
  group('config', () {
    test('dispatch defaults to simple; schema 1 is always simple', () {
      final json = priorityJson()..remove('dispatch');
      expect(AgentConfig.parse(jsonEncode(json)).dispatch, DispatchMode.simple);
      final v1 = priorityJson()..['version'] = 1;
      expect(AgentConfig.parse(jsonEncode(v1)).dispatch, DispatchMode.simple);
      expect(priority().dispatch, DispatchMode.priority);
    });

    test('queue and maxParallel parse; defaults when missing', () {
      final c = priority(
        queue: {
          'order': [ciMain, prodDeploy],
          'reserved': {prodDeploy: 1},
          'limits': {ciPr: 2},
          'idleTimeoutSeconds': 60,
        },
        repos: [
          {
            'repo': be,
            'slots': {'wp-ci': 2},
            'maxParallel': 1,
          },
        ],
      );
      expect(c.queue.order.first, ciMain);
      expect(c.queue.reserved, {prodDeploy: 1});
      expect(c.queue.limits, {ciPr: 2});
      expect(c.queue.idleTimeout, const Duration(seconds: 60));
      expect(c.repos.single.maxParallel, 1);
      expect(priority().queue.toJson(), const PriorityQueueConfig().toJson());
      expect(priority().repos.first.maxParallel, isNull);
    });

    test('bad values are rejected with the key', () {
      Matcher fails(String fragment) =>
          throwsA(isA<ConfigException>().having((e) => '$e', 'message', contains(fragment)));
      expect(() => priority(dispatch: 'fifo'), fails('"dispatch" must be "simple" or "priority"'));
      expect(
        () => priority(
          queue: {
            'limits': {'ci-nightly': 1},
          },
        ),
        fails('unknown class "ci-nightly"'),
      );
      expect(
        () => AgentConfig.parse(jsonEncode(priorityJson()..['queue'] = [])),
        fails('"queue" must be an object'),
      );
      expect(
        () => priority(
          repos: [
            {
              'repo': be,
              'slots': {'wp-ci': 1},
              'maxParallel': 0,
            },
          ],
        ),
        fails('repos[0].maxParallel'),
      );
    });
  });

  group('priority dispatch', () {
    late FakeGitHub gh;
    late FakeDocker docker;
    late MemorySink sink;
    late FakeClock clock;
    late FakeProbe probe;
    late List<String> logLines;
    late Supervisor sup;

    setUp(() {
      gh = FakeGitHub()
        ..visibility[be] = 'private'
        ..visibility[fe] = 'private';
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
      probe = FakeProbe();
      logLines = [];
      sup = Supervisor(
        github: gh,
        docker: docker,
        statusSink: sink,
        hostProbe: probe,
        diskProbe: FakeDiskProbe(),
        log: Log(sink: logLines.add),
        clock: () => clock.now,
        githubPollInterval: Duration.zero,
      );
    });

    /// Runner names with a container up.
    Set<String> runnersUp() => {
      for (final c in docker.containers.values)
        if (c.spec.labels['workpulse.role'] == 'runner' && c.running) c.spec.env['RUNNER_NAME']!,
    };
    List<Map<String, Object?>> queued() => (sink.last['queuedJobs']! as List).cast<Map<String, Object?>>();
    Map<String, Object?> classSlots(String cls) =>
        (sink.last['classSlots']! as List).cast<Map<String, Object?>>().firstWhere((c) => c['class'] == cls);
    Map<String, Object?> runner(String name) =>
        (sink.last['runners']! as List).cast<Map<String, Object?>>().firstWhere((r) => r['name'] == name);

    DateTime at(int minute) => DateTime.utc(2026, 12, 8, 8, minute);

    /// GitHub hands the queued [job] to [runnerName] (the runner the agent registered).
    void take(String repo, FakeJob job, String runnerName) => gh.assign(repo, job, runnerName);

    /// The ephemeral runner finished its job and exited.
    void finish(String repo, FakeJob job, String slotId) {
      gh.finish(repo, job);
      docker.exit('runner-$slotId', 0);
      gh.runners[repo]!.removeWhere((r) => r.name == 'wp-home-$slotId');
    }

    test('no queued jobs: no runners; status shows dispatch and empty classes', () async {
      await sup.startup(priority());
      await sup.tick();
      expect(runnersUp(), isEmpty);
      expect(sink.last['dispatch'], 'priority');
      expect(queued(), isEmpty);
      expect(classSlots(prodDeploy), {
        'class': prodDeploy,
        'used': 0,
        'free': 3,
        'reserved': 0,
        'limit': null,
        'queued': 0,
      });
      expect(classSlots(stagingDeploy)['reserved'], 1);
      expect(classSlots(ciPr)['free'], 2, reason: 'one slot is reserved for deploys');
      expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'stopped');
    });

    test(
      'a staging deploy queued after 3 PR builds starts first; PR builds never take the last slot',
      () async {
        final pr1 = gh.queueJob(be, name: 'test-1', labels: ci, createdAt: at(1));
        final pr2 = gh.queueJob(fe, name: 'test-2', labels: ci, createdAt: at(2));
        gh.queueJob(be, name: 'test-3', labels: ci, createdAt: at(3));
        await sup.startup(priority());
        await sup.tick();

        // Two PR builds get runners (one per repo first: fairness), the deploy slot stays free.
        expect(runnersUp(), {'wp-home-nestofar-be-wp-ci-1', 'wp-home-nestofar-fe-wp-ci-1'});
        expect(gh.tokensIssued, hasLength(2));
        final waiting = queued().firstWhere((q) => q['name'] == 'test-3');
        expect(waiting['dispatched'], isFalse);
        expect(waiting['reason'], contains('reserved'));
        expect(waiting['priority'], ciPr);
        expect(waiting['class'], 'wp-ci');
        expect(waiting['waitSeconds'], 57 * 60);
        expect(runner('wp-home-nestofar-be-wp-ci-1')['priorityClass'], ciPr);
        expect((runner('wp-home-nestofar-be-wp-ci-1')['job']! as Map)['name'], 'test-1');
        expect(runner('wp-home-nestofar-be-wp-ci-1')['startedAt'], '2026-12-08T09:00:00Z');

        take(be, pr1, 'wp-home-nestofar-be-wp-ci-1');
        take(fe, pr2, 'wp-home-nestofar-fe-wp-ci-1');
        clock.advance(const Duration(seconds: 5));
        await sup.tick();
        expect(runnersUp(), hasLength(2), reason: 'test-3 still waits: the last slot is reserved');

        // The deploy arrives last and takes the reserved slot at once.
        gh.queueJob(fe, name: 'deploy', labels: deploy, event: 'workflow_dispatch', createdAt: at(10));
        clock.advance(const Duration(seconds: 5));
        await sup.tick();
        expect(runnersUp(), contains('wp-home-nestofar-fe-wp-deploy-1'));
        expect(runnersUp(), hasLength(3));
        expect(runner('wp-home-nestofar-fe-wp-deploy-1')['priorityClass'], stagingDeploy);
        expect(
          docker.containers['runner-nestofar-fe-wp-deploy-1']!.spec.env['RUNNER_LABELS'],
          'workpulse,wp-deploy',
        );
        expect(
          logLines.join('\n'),
          contains('dispatch: wp-home-nestofar-fe-wp-deploy-1 (wp-deploy) for staging-deploy'),
        );
        // status.json reflects it in the same tick.
        expect(classSlots(stagingDeploy)['used'], 1);
        expect(classSlots(ciPr)['used'], 2);
        expect(queued().firstWhere((q) => q['name'] == 'deploy')['dispatched'], isTrue);
      },
    );

    test('when a slot frees, the highest class across repos gets it', () async {
      final a = gh.queueJob(be, name: 'a', labels: ci, createdAt: at(0));
      final b = gh.queueJob(fe, name: 'b', labels: ci, createdAt: at(1));
      await sup.startup(priority(queue: {'reserved': <String, Object?>{}}, capacity: {'slots': 2}));
      await sup.tick();
      take(be, a, 'wp-home-nestofar-be-wp-ci-1');
      take(fe, b, 'wp-home-nestofar-fe-wp-ci-1');
      // Queue: an old PR build of be, then a newer push to main of fe.
      gh.queueJob(be, name: 'pr', labels: ci, createdAt: at(2));
      gh.queueJob(fe, name: 'main', labels: ci, event: 'push', headBranch: 'main', createdAt: at(5));
      clock.advance(const Duration(seconds: 5));
      await sup.tick();
      expect(runnersUp(), hasLength(2), reason: 'host full');

      finish(be, a, 'nestofar-be-wp-ci-1');
      clock.advance(const Duration(seconds: 5));
      await sup.tick();
      expect(runnersUp(), {'wp-home-nestofar-fe-wp-ci-1', 'wp-home-nestofar-fe-wp-ci-2'});
      expect(runner('wp-home-nestofar-fe-wp-ci-2')['priorityClass'], ciMain);
      expect(
        runner('wp-home-nestofar-be-wp-ci-1')['state'],
        'stopped',
        reason: 'not recreated after its job',
      );
      expect(queued().firstWhere((q) => q['name'] == 'pr')['reason'], 'no free slot');
    });

    test('an idle runner covers its job; no double registration while it starts', () async {
      gh.queueJob(be, name: 'a', labels: ci, createdAt: at(0));
      await sup.startup(priority());
      await sup.tick();
      for (var i = 0; i < 5; i++) {
        clock.advance(const Duration(seconds: 5));
        await sup.tick();
      }
      expect(runnersUp(), {'wp-home-nestofar-be-wp-ci-1'});
      expect(gh.tokensIssued, hasLength(1));
      expect(queued().single['dispatched'], isTrue);
    });

    test('a runner idle for 120 s is deregistered and removed', () async {
      final job = gh.queueJob(be, name: 'a', labels: ci, createdAt: at(0));
      await sup.startup(priority());
      await sup.tick();
      clock.advance(const Duration(seconds: 5));
      await sup.tick();
      expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'idle');

      // Another host's runner took the job.
      job.status = 'in_progress';
      gh.runs[be]!.single.updatedAt++;
      clock.advance(const Duration(seconds: 100));
      await sup.tick();
      expect(runnersUp(), hasLength(1), reason: 'not idle long enough yet');
      clock.advance(const Duration(seconds: 20));
      await sup.tick();
      expect(runnersUp(), isEmpty);
      expect(gh.deleted, ['wp-home-nestofar-be-wp-ci-1']);
      expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'stopped');
      expect(logLines.join('\n'), contains('idle for 120s without a job'));
    });

    test('a runner that just went busy is not removed by the idle timeout', () async {
      final job = gh.queueJob(be, name: 'a', labels: ci, createdAt: at(0));
      await sup.startup(priority());
      await sup.tick();
      clock.advance(const Duration(seconds: 5));
      await sup.tick();
      take(be, job, 'wp-home-nestofar-be-wp-ci-1');
      // The agent has not seen it busy yet (its last runner poll said idle).
      clock.advance(const Duration(seconds: 130));
      await sup.tick();
      expect(runnersUp(), {'wp-home-nestofar-be-wp-ci-1'});
      expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'busy');
    });

    test('gate closed: nothing registers, the queue is still reported', () async {
      gh.queueJob(be, name: 'deploy', labels: deploy, displayTitle: 'Deploy prod (main)', createdAt: at(0));
      probe.load1 = 100;
      await sup.startup(priority());
      await sup.tick();
      expect(runnersUp(), isEmpty);
      expect(sink.last['gate'], isNotNull);
      expect(queued().single['priority'], prodDeploy);
      expect(queued().single['reason'], 'gate closed');
      probe.load1 = 0.5;
      clock.advance(const Duration(seconds: 5));
      await sup.tick();
      expect(runnersUp(), {'wp-home-nestofar-be-wp-deploy-1'});
    });

    test('jobs a WorkPulse runner cannot take and refused repos are ignored', () async {
      gh.visibility['o/public'] = 'public';
      gh.queueJob(be, name: 'hosted', labels: ['ubuntu-24.04'], createdAt: at(0));
      gh.queueJob(be, name: 'gpu', labels: ['self-hosted', 'gpu'], createdAt: at(0));
      gh.queueJob('o/public', name: 'fork-pr', labels: ci, createdAt: at(0));
      gh.queueJob(
        be,
        name: 'nightly',
        labels: ['self-hosted', 'workpulse'],
        event: 'schedule',
        createdAt: at(1),
      );
      await sup.startup(
        priority(
          repos: [
            {
              'repo': be,
              'slots': {'wp-ci': 1},
            },
            {
              'repo': 'o/public',
              'slots': {'wp-ci': 1},
            },
          ],
        ),
      );
      await sup.tick();
      expect(queued().map((q) => q['name']), ['nightly']);
      expect(queued().single['priority'], otherClass);
      expect(runnersUp(), {'wp-home-nestofar-be-wp-ci-1'});
      expect(sink.last['refusedRepos'], [
        {'repo': 'o/public', 'reason': startsWith('public repository')},
      ]);
      expect(gh.queueCalls.where((c) => c.contains('o/public')), isEmpty);
    });

    test('API budget: an unchanged queue costs only 304s; jobs are listed only for changed runs', () async {
      final a = gh.queueJob(be, name: 'a', labels: ci, createdAt: at(0));
      await sup.startup(
        priority(
          repos: [
            {
              'repo': be,
              'slots': {'wp-ci': 1},
            },
          ],
        ),
      );
      await sup.tick();
      expect(gh.queueCalls, ['runs $be queued 200', 'runs $be in_progress 200', 'jobs ${a.runId} 200']);
      take(be, a, 'wp-home-nestofar-be-wp-ci-1');
      gh.queueCalls.clear();
      clock.advance(const Duration(seconds: 5));
      await sup.tick();
      // The run moved from queued to in_progress: both listings changed, its jobs are re-read.
      expect(gh.queueCalls, ['runs $be queued 200', 'runs $be in_progress 200', 'jobs ${a.runId} 200']);
      gh.queueCalls.clear();
      for (var i = 0; i < 3; i++) {
        clock.advance(const Duration(seconds: 5));
        await sup.tick();
      }
      expect(gh.queueCalls.toSet(), {'runs $be queued 304', 'runs $be in_progress 304'});
      expect(sup.queuePoller.billable, 6);
      expect(sup.queuePoller.notModified, 6);
    });

    test('rate limited: no GitHub queue calls until the reset, last known queue kept', () async {
      gh.queueJob(be, name: 'a', labels: ci, createdAt: at(0));
      await sup.startup(priority());
      await sup.tick();
      gh.queueError = RateLimitException(
        '2 runs of $be: 403 API rate limit exceeded',
        retryAt: clock.now.add(const Duration(minutes: 10)),
        statusCode: 403,
      );
      clock.advance(const Duration(seconds: 5));
      await sup.tick();
      expect(sup.queuePoller.pausedUntil, isNotNull);
      expect(queued(), hasLength(1));
      gh.queueError = null;
      gh.queueCalls.clear();
      clock.advance(const Duration(minutes: 5));
      await sup.tick();
      expect(gh.queueCalls, isEmpty);
      clock.advance(const Duration(minutes: 6));
      await sup.tick();
      expect(gh.queueCalls, isNotEmpty);
    });

    test('status.json with priority dispatch parses in core', () async {
      gh.queueJob(be, name: 'deploy', labels: deploy, createdAt: at(0));
      gh.queueJob(be, name: 'pr', labels: ci, createdAt: at(1));
      await sup.startup(priority());
      await sup.tick();
      final s = HostStatus.fromJson(jsonDecode(jsonEncode(sink.last)) as Map<String, Object?>);
      expect(s.isPriorityDispatch, isTrue);
      expect(s.classSlots.map((c) => c.priorityClass), [prodDeploy, stagingDeploy, ciMain, ciPr, otherClass]);
      expect(s.queuedJobs.map((q) => q.priorityClass), [stagingDeploy, ciPr]);
      expect(s.queuedJobs.every((q) => q.dispatched), isTrue);
      final r = s.runners.firstWhere((r) => r.priorityClass == stagingDeploy);
      expect((r.jobName, r.repo, r.runnerClass), ('deploy', be, 'wp-deploy'));
    });

    test('switching back to simple keeps every configured slot alive again', () async {
      await sup.startup(
        priority(
          repos: [
            {
              'repo': be,
              'slots': {'wp-ci': 1},
            },
          ],
        ),
      );
      await sup.tick();
      expect(runnersUp(), isEmpty);
      await sup.applyConfig(
        priority(
          configVersion: 2,
          dispatch: 'simple',
          repos: [
            {
              'repo': be,
              'slots': {'wp-ci': 1},
            },
          ],
        ),
      );
      await sup.tick();
      expect(runnersUp(), {'wp-home-nestofar-be-wp-ci-1'});
      expect(sink.last['dispatch'], 'simple');
      expect(sink.last['classSlots'], isEmpty);
    });
  });
}
