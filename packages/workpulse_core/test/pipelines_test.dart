import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

Object? _fixture(String name) => jsonDecode(File('test/fixtures/pipelines/$name').readAsStringSync());

Map<String, Object?> _object(String name) => _fixture(name)! as Map<String, Object?>;

List<Map<String, Object?>> _array(String name) => (_fixture(name)! as List<Object?>).cast();

void main() {
  group('GitHub REST', () {
    test('workflow runs parse, unknown status and conclusion fall back', () {
      final runs = WorkflowRun.listFromJson(_object('workflow_runs.json'));
      expect(runs, hasLength(3));
      final ci = runs[0];
      expect(ci.id, 12218876543);
      expect(ci.name, 'CI');
      expect(ci.runNumber, 212);
      expect(ci.headBranch, 'feat/44-pipeline-core-models');
      expect(ci.shortSha, '8709c36');
      expect(ci.event, 'pull_request');
      expect(ci.actor, 'alfinjiji');
      expect(ci.status, RunStatus.inProgress);
      expect(ci.conclusion, isNull);
      expect(ci.isActive, isTrue);
      expect(ci.createdAt, DateTime.utc(2026, 12, 8, 9, 58, 12));
      expect(ci.updatedAt, DateTime.utc(2026, 12, 8, 9, 59, 40));
      expect(ci.htmlUrl.toString(), 'https://github.com/alfinjiji/workpulse/actions/runs/12218876543');
      expect(ci.displayTitle, 'feat(core): pipeline and runner-host models');
      expect(ci.hostName, isNull);

      expect(runs[1].status, RunStatus.completed);
      expect(runs[1].conclusion, RunConclusion.timedOut);
      expect(runs[1].isFailed, isTrue);

      expect(runs[2].status, RunStatus.unknown);
      expect(runs[2].conclusion, RunConclusion.unknown);
    });

    test('every GitHub status and conclusion string maps to its value', () {
      for (final s in ['queued', 'in_progress', 'completed', 'waiting', 'requested', 'pending']) {
        expect(RunStatus.parse(s), isNot(RunStatus.unknown), reason: s);
      }
      for (final c in [
        'success',
        'failure',
        'cancelled',
        'skipped',
        'timed_out',
        'action_required',
        'neutral',
        'stale',
        'startup_failure',
      ]) {
        expect(RunConclusion.parse(c), isNot(RunConclusion.unknown), reason: c);
      }
      for (final s in ['error', 'failure', 'inactive', 'in_progress', 'queued', 'pending', 'success']) {
        expect(DeploymentState.parse(s), isNot(DeploymentState.unknown), reason: s);
      }
    });

    test('jobs parse with steps, labels and runner', () {
      final jobs = WorkflowJob.listFromJson(_object('workflow_jobs.json'));
      expect(jobs, hasLength(2));
      final check = jobs[0];
      expect(check.id, 34101234567);
      expect(check.runId, 12218876543);
      expect(check.name, 'check');
      expect(check.status, RunStatus.completed);
      expect(check.conclusion, RunConclusion.success);
      expect(check.runnerName, 'wp-home-workpulse-wp-ci-1');
      expect(check.isSelfHosted, isTrue);
      expect(check.runnerClass, 'wp-ci');
      expect(check.duration(DateTime.now()), const Duration(minutes: 1, seconds: 15));
      expect(check.steps.map((s) => s.name), ['Set up job', 'Run dart test']);
      expect(check.steps.last.conclusion, RunConclusion.success);

      final build = jobs[1];
      expect(build.status, RunStatus.queued);
      expect(build.runnerName, isNull);
      expect(build.completedAt, isNull);
      expect(build.isSelfHosted, isFalse);
      expect(build.runnerClass, isNull);
    });

    test('deployments parse with their latest status', () {
      final deployments = _array('deployments.json');
      final statuses = _array('deployment_statuses.json');
      final prod = Deployment.fromJson(deployments[0], latestStatus: statuses.first);
      expect(prod.id, 2456789012);
      expect(prod.sha, '39c1db1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d7e');
      expect(prod.ref, 'main');
      expect(prod.environment, 'production');
      expect(prod.vaultEnv, VaultEnv.prod);
      expect(prod.creator, 'alfinjiji');
      expect(prod.state, DeploymentState.success);
      expect(prod.source, DeploySource.runner);
      expect(prod.updatedAt, DateTime.utc(2026, 12, 8, 8, 4, 50));
      expect(prod.description, 'Deployment finished successfully.');
      expect(prod.logUrl?.path, '/alfinjiji/workpulse/actions/runs/12218001122/job/34100000001');
      expect(prod.environmentUrl?.host, 'workpulse.example.com');

      // No statuses yet, a string payload: pending, hosted.
      final staging = Deployment.fromJson(deployments[1]);
      expect(staging.state, DeploymentState.pending);
      expect(staging.source, DeploySource.hosted);
      expect(staging.vaultEnv, VaultEnv.staging);
      expect(staging.creator, 'github-actions[bot]');
      expect(staging.description, 'manual');
      expect(Deployment.fromJson(deployments[1], source: DeploySource.local).source, DeploySource.local);
    });

    test('a run without an id is rejected', () {
      expect(() => WorkflowRun.fromJson({'created_at': '2026-12-08T10:00:00Z'}), throwsFormatException);
    });
  });

  group('HostStatus (wp-agent status.json)', () {
    final at = DateTime.utc(2026, 12, 8, 10);

    test('parses the sample status.json', () {
      final s = HostStatus.fromJson(_object('status.json'));
      expect(s.schemaVersion, 1);
      expect(s.hostId, 'home');
      expect(s.hostName, 'Home server');
      expect(s.agentVersion, '0.1.0');
      expect(s.appliedConfigVersion, 1);
      expect(s.isApplied(1), isTrue);
      expect(s.isApplied(2), isFalse);
      expect(s.updatedAt, at);
      expect(s.lastSeen, at);
      expect(s.startedAt, DateTime.utc(2026, 12, 8, 9));
      expect(s.capability.cpus, 8);
      expect(s.capability.memoryMb, 31890);
      expect(s.capability.arch, 'x64');
      expect(s.capability.os, 'linux');
      expect(s.capability.classes, ['wp-ci', 'wp-deploy']);
      expect(s.load.load1, 0.8);
      expect(s.load.cpuPercent, isNull);
      expect(s.load.memoryUsedPercent, 41.2);
      expect(s.gate, isNull);
      expect(s.slots, {'wp-ci': 2, 'wp-deploy': 1});

      expect(s.runners, hasLength(3));
      final r = s.runners.first;
      expect(r.name, 'wp-home-nestofar-be-wp-ci-1');
      expect(r.slotId, 'nestofar-be-wp-ci-1');
      expect(r.repo, 'alfinjiji/nestofar-be');
      expect(r.runnerClass, 'wp-ci');
      expect(r.state, RunnerState.idle);
      expect(r.since, DateTime.utc(2026, 12, 8, 9, 59));
      expect(r.jobsCompleted, 3);
      expect(r.lastError, isNull);
      expect(s.runners.last.lastError, 'runner exited with code 1');
      expect(s.runners.last.state, RunnerState.restarting);
      expect(s.busySlots('wp-ci'), 1);
      expect(s.idleSlots('wp-ci'), 1);
      expect(s.runnersOf('wp-deploy'), hasLength(1));

      final q = s.queuedJobs.single;
      expect(
        (q.repo, q.runId, q.jobId, q.name, q.runnerClass),
        ('alfinjiji/nestofar-be', 123, 456, 'check', 'wp-ci'),
      );
      expect(q.queuedAt, DateTime.utc(2026, 12, 8, 9, 58));
      expect(s.queuedOf('wp-ci'), hasLength(1));
      expect(s.queuedOf('wp-deploy'), isEmpty);

      expect(s.refusedRepos.single.repo, 'alfinjiji/workpulse');
      expect(s.refusedRepos.single.reason, startsWith('public repository'));
      expect(s.errors.single.at, DateTime.utc(2026, 12, 8, 9, 30));
      expect(s.errors.single.message, 'registration token: 401 Bad credentials');
    });

    test('missing optional fields default and unknown ones are ignored', () {
      final s = HostStatus.fromJson(_object('status_minimal.json'));
      expect(s.hostId, 'laptop');
      expect(s.hostName, 'laptop');
      expect(s.agentVersion, isNull);
      expect(s.appliedConfigVersion, isNull);
      expect(s.capability.classes, isEmpty);
      expect(s.load.load1, isNull);
      expect(s.load.diskFreeGb, isNull);
      expect(s.capability.diskTotalGb, isNull);
      expect(s.slots, isEmpty);
      expect(s.runners, isEmpty);
      expect(s.queuedJobs, isEmpty);
      expect(s.errors, isEmpty);
      expect(s.gate, 'memory 92% > 85%');
    });

    test('capacity and disk fields (#57) parse; files without them still do', () {
      final s = HostStatus.fromJson({
        'schemaVersion': 1,
        'hostId': 'h',
        'updatedAt': '2026-12-08T10:00:00Z',
        'capability': {'cpus': 8, 'memoryMb': 7800, 'diskFreeGb': 25.9, 'arch': 'x64'},
        'load': {'load1': 7.1, 'memoryUsedPercent': 50, 'diskFreeGb': 25.9},
        'gate': 'load 7.10 >= 6.40 (0.80 x 8 cores)',
        'capacity': {
          'slotsMode': 'auto',
          'slotLimit': 1,
          'activeSlots': 1,
          'cpusPerJob': 2,
          'memoryMbPerJob': 4096,
          'future': true,
        },
      });
      expect(s.capability.diskFreeGb, 25.9);
      expect(s.load.diskFreeGb, 25.9);
      expect(s.load.memoryUsedPercent, 50);
      final c = s.capacity!;
      expect((c.slotsMode, c.slotLimit, c.activeSlots), (SlotsMode.auto, 1, 1));
      expect((c.cpusPerJob, c.memoryMbPerJob), (2.0, 4096));
      expect(s.health(DateTime.utc(2026, 12, 8, 10)), HostHealth.gated);

      final old = HostStatus.fromJson(_object('status.json'));
      expect(old.capacity, isNull);
      expect(old.capability.diskFreeGb, isNull);
      expect(old.load.diskFreeGb, isNull);
      final fixed = HostStatus.fromJson({
        'hostId': 'h',
        'updatedAt': '2026-12-08T10:00:00Z',
        'capacity': {'slotsMode': 'whatever'},
      });
      expect(fixed.capacity!.slotsMode, SlotsMode.fixed);
      expect(fixed.capacity!.slotLimit, isNull);
    });

    test('disk figures are read when the agent reports them', () {
      final s = HostStatus.fromJson({
        'hostId': 'h',
        'updatedAt': '2026-12-08T10:00:00Z',
        'capability': {'diskTotalGb': 468},
        'load': {'diskFreeGb': 12.5},
      });
      expect(s.capability.diskTotalGb, 468);
      expect(s.load.diskFreeGb, 12.5);
    });

    test('priority dispatch fields (#58) parse; files without them default', () {
      final s = HostStatus.fromJson({
        'schemaVersion': 1,
        'hostId': 'h',
        'updatedAt': '2026-12-08T10:00:00Z',
        'dispatch': 'priority',
        'lastError': 'runs of o/be: 502 Bad Gateway',
        'classSlots': [
          {'class': 'staging-deploy', 'used': 0, 'free': 1, 'reserved': 1, 'limit': null, 'queued': 1},
          {'class': 'ci-pr', 'used': 2, 'free': 0, 'reserved': 0, 'limit': 2, 'queued': 3, 'future': 1},
          {'class': 'other'},
        ],
        'runners': [
          {
            'name': 'wp-home-be-wp-deploy-1',
            'slotId': 'be-wp-deploy-1',
            'repo': 'o/be',
            'class': 'wp-deploy',
            'state': 'starting',
            'priorityClass': 'staging-deploy',
            'job': {'id': 77, 'runId': 7, 'name': 'deploy'},
            'startedAt': '2026-12-08T09:59:55Z',
          },
        ],
        'queuedJobs': [
          {
            'repo': 'o/be',
            'runId': 7,
            'jobId': 77,
            'name': 'deploy',
            'class': 'wp-deploy',
            'priority': 'staging-deploy',
            'dispatched': true,
            'reason': null,
            'waitSeconds': 30,
            'queuedAt': '2026-12-08T09:59:30Z',
          },
          {
            'repo': 'o/be',
            'runId': 8,
            'jobId': 88,
            'name': 'test',
            'class': 'wp-ci',
            'priority': 'ci-pr',
            'reason': 'no free slot',
            'queuedAt': '2026-12-08T09:58:00Z',
          },
        ],
      });
      expect(s.isPriorityDispatch, isTrue);
      expect(s.lastError, 'runs of o/be: 502 Bad Gateway');
      expect(s.classSlots, hasLength(3));
      expect(
        s.classSlots[1],
        const ClassSlots(priorityClass: 'ci-pr', used: 2, free: 0, reserved: 0, limit: 2, queued: 3),
      );
      expect(
        s.classSlots.last,
        const ClassSlots(priorityClass: 'other', used: 0, free: 0, reserved: 0, queued: 0),
      );
      final r = s.runners.single;
      expect((r.priorityClass, r.jobId, r.jobName), ('staging-deploy', 77, 'deploy'));
      expect(r.startedAt, DateTime.utc(2026, 12, 8, 9, 59, 55));
      final q = s.queuedJobs;
      expect((q.first.priorityClass, q.first.dispatched, q.first.reason), ('staging-deploy', true, null));
      expect((q.last.priorityClass, q.last.dispatched, q.last.reason), ('ci-pr', false, 'no free slot'));
      expect(q.last.waited(DateTime.utc(2026, 12, 8, 10)), const Duration(minutes: 2));

      final old = HostStatus.fromJson(_object('status.json'));
      expect(old.dispatch, 'simple');
      expect(old.isPriorityDispatch, isFalse);
      expect(old.classSlots, isEmpty);
      expect(old.lastError, isNull);
      expect(old.runners.first.priorityClass, isNull);
      expect(old.runners.first.jobId, isNull);
      expect(old.queuedJobs.single.priorityClass, isNull);
      expect(old.queuedJobs.single.dispatched, isFalse);
    });

    test('unknown runner states read as unknown', () {
      final s = HostStatus.fromJson({
        'hostId': 'h',
        'updatedAt': '2026-12-08T10:00:00Z',
        'runners': [
          {'name': 'r', 'state': 'hibernating'},
        ],
      });
      expect(s.runners.single.state, RunnerState.unknown);
    });

    test('rejects another schemaVersion or a file without hostId / updatedAt', () {
      expect(
        () => HostStatus.fromJson({'schemaVersion': 2, 'hostId': 'h', 'updatedAt': '2026-12-08T10:00:00Z'}),
        throwsFormatException,
      );
      expect(() => HostStatus.fromJson({'updatedAt': '2026-12-08T10:00:00Z'}), throwsFormatException);
      expect(() => HostStatus.fromJson({'hostId': 'h'}), throwsFormatException);
    });

    test('health: online while fresh, gated with a gate, offline once stale', () {
      final s = HostStatus.fromJson(_object('status.json'));
      expect(s.health(at.add(const Duration(seconds: 30))), HostHealth.online);
      expect(s.health(at.add(kHostStaleAfter)), HostHealth.online);
      expect(s.health(at.add(kHostStaleAfter + const Duration(seconds: 1))), HostHealth.offline);
      expect(
        s.health(at.add(const Duration(minutes: 3)), staleAfter: const Duration(minutes: 5)),
        HostHealth.online,
      );
      expect(s.copyWith(gate: () => 'memory 92% > 85%').health(at), HostHealth.gated);

      final host = RunnerHost(id: 'home', name: 'Home', status: s);
      expect(host.isLocal, isTrue);
      expect(host.isOnline(at), isTrue);
      expect(host.isOnline(at.add(const Duration(hours: 1))), isFalse);
      expect(const RunnerHost(id: 'new', name: 'New').health(at), HostHealth.offline);
    });
  });

  group('PipelineProject', () {
    test('round-trips through JSON', () {
      for (final p in Seed.pipelineProjects) {
        final back = PipelineProject.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, Object?>);
        expect(back.toJson(), p.toJson());
        expect(back.overflow, p.overflow);
      }
    });

    test('defaults for missing fields; repo is required', () {
      final p = PipelineProject.fromJson({'projectId': 'x', 'repo': 'acme/x'});
      expect(p.enabled, isFalse);
      expect(p.copyWith(enabled: true).enabled, isTrue);
      expect(p.provider, CiProviderKind.githubActions);
      expect(p.hostMode, HostMode.pool);
      expect(p.maxParallel, 1);
      expect(p.overflow, const OverflowPolicy.never());
      expect(
        PipelineProject.fromJson({'projectId': 'x', 'repo': 'acme/x', 'provider': 'jenkins'}).provider,
        CiProviderKind.unknown,
      );
      expect(() => PipelineProject.fromJson({'projectId': 'x', 'repo': 'nope'}), throwsFormatException);
    });
  });

  test('OverflowPolicy', () {
    const wait = OverflowPolicy.afterWait(Duration(minutes: 10));
    expect(const OverflowPolicy.never().shouldOverflow(const Duration(days: 1)), isFalse);
    expect(const OverflowPolicy.always().shouldOverflow(Duration.zero), isTrue);
    expect(wait.shouldOverflow(const Duration(minutes: 9)), isFalse);
    expect(wait.shouldOverflow(const Duration(minutes: 10)), isTrue);
    expect(OverflowPolicy.fromJson(wait.toJson()), wait);
    expect(OverflowPolicy.fromJson(const {'kind': 'sometimes'}), const OverflowPolicy.never());
  });

  test('QueuePolicy puts deploys before CI, then oldest first', () {
    const policy = QueuePolicy();
    final t = DateTime.utc(2026);
    QueuedJob job(String cls, int minute) => QueuedJob(
      repo: 'a/b',
      runId: minute,
      jobId: minute,
      name: cls,
      runnerClass: cls,
      queuedAt: t.add(Duration(minutes: minute)),
    );
    final jobs = [job('wp-ci', 1), job('wp-other', 0), job('wp-deploy', 5), job('wp-ci', 0)]
      ..sort(policy.compare);
    expect(jobs.map((j) => (j.runnerClass, j.runId)), [
      ('wp-deploy', 5),
      ('wp-ci', 0),
      ('wp-ci', 1),
      ('wp-other', 0),
    ]);
    final back = QueuePolicy.fromJson(const QueuePolicy(classPriority: ['wp-ci'], maxQueued: 4).toJson());
    expect(back.classPriority, ['wp-ci']);
    expect(back.maxQueued, 4);
    expect(QueuePolicy.fromJson(const {}).classPriority, ['wp-deploy', 'wp-ci']);
  });

  group('DeployRecipe', () {
    test('parses a valid recipe', () {
      final r = DeployRecipe.fromJson({
        'version': 1,
        'command': ' ./scripts/deploy.sh ',
        'environments': ['staging', 'prod', 'staging'],
        'env': ['DATABASE_URL', 'API_KEY', '_X1'],
      });
      expect(r.command, './scripts/deploy.sh');
      expect(r.environments, [VaultEnv.staging, VaultEnv.prod]);
      expect(r.env, ['DATABASE_URL', 'API_KEY', '_X1']);
      expect(r.allows(VaultEnv.prod), isTrue);
      expect(r.allows(VaultEnv.dev), isFalse);
      expect(DeployRecipe.fromJson(r.toJson()).toJson(), r.toJson());
    });

    test('env is optional', () {
      final r = DeployRecipe.fromJson({
        'version': 1,
        'command': 'make deploy',
        'environments': ['prod'],
      });
      expect(r.env, isEmpty);
    });

    for (final (why, json) in <(String, Map<String, Object?>)>[
      (
        'wrong version',
        {
          'version': 2,
          'command': 'x',
          'environments': ['prod'],
        },
      ),
      (
        'no version',
        {
          'command': 'x',
          'environments': ['prod'],
        },
      ),
      (
        'blank command',
        {
          'version': 1,
          'command': '  ',
          'environments': ['prod'],
        },
      ),
      (
        'command not a string',
        {
          'version': 1,
          'command': ['x'],
          'environments': ['prod'],
        },
      ),
      ('no environments', {'version': 1, 'command': 'x', 'environments': <Object?>[]}),
      (
        'unknown environment',
        {
          'version': 1,
          'command': 'x',
          'environments': ['dev'],
        },
      ),
      (
        'lowercase env name',
        {
          'version': 1,
          'command': 'x',
          'environments': ['prod'],
          'env': ['api_key'],
        },
      ),
      (
        'env name with a value',
        {
          'version': 1,
          'command': 'x',
          'environments': ['prod'],
          'env': ['A=1'],
        },
      ),
      (
        'env name starting with a digit',
        {
          'version': 1,
          'command': 'x',
          'environments': ['prod'],
          'env': ['1A'],
        },
      ),
      (
        'duplicate env name',
        {
          'version': 1,
          'command': 'x',
          'environments': ['prod'],
          'env': ['A', 'A'],
        },
      ),
      (
        'env not a list',
        {
          'version': 1,
          'command': 'x',
          'environments': ['prod'],
          'env': 'A',
        },
      ),
    ]) {
      test('rejects: $why', () => expect(() => DeployRecipe.fromJson(json), throwsFormatException));
    }
  });
}
