import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 1, 10);
  DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

  WorkflowRun run(
    int id, {
    String branch = 'main',
    RunStatus status = RunStatus.completed,
    RunConclusion? conclusion = RunConclusion.success,
    DateTime? updatedAt,
    String event = 'push',
  }) => WorkflowRun(
    id: id,
    name: 'CI',
    runNumber: id,
    headBranch: branch,
    headSha: 'abcdef1234567',
    event: event,
    actor: 'alfin',
    status: status,
    conclusion: conclusion,
    createdAt: t0,
    updatedAt: updatedAt ?? t0,
    htmlUrl: Uri.parse('https://github.com/o/r/actions/runs/$id'),
    displayTitle: 'Fix login',
  );

  WorkflowRun failed(int id, {String branch = 'main', DateTime? updatedAt}) =>
      run(id, branch: branch, conclusion: RunConclusion.failure, updatedAt: updatedAt);

  Deployment deploy(int id, DeploymentState state, {DateTime? updatedAt}) => Deployment(
    id: id,
    sha: 'abcdef1234567',
    ref: 'main',
    environment: 'staging',
    creator: 'alfin',
    state: state,
    source: DeploySource.runner,
    createdAt: t0,
    updatedAt: updatedAt ?? t0,
  );

  RunnerHost host(String id, {DateTime? lastSeen, List<QueuedJob> queued = const [], bool offline = false}) =>
      RunnerHost(
        id: id,
        name: 'box-$id',
        serverId: 's-$id',
        offline: offline,
        status: lastSeen == null
            ? null
            : HostStatus(hostId: id, hostName: 'box-$id', updatedAt: lastSeen, queuedJobs: queued),
      );

  QueuedJob job(int id, DateTime queuedAt, {String repo = 'o/r'}) => QueuedJob(
    repo: repo,
    runId: 100 + id,
    jobId: id,
    name: 'build',
    runnerClass: 'wp-ci',
    queuedAt: queuedAt,
  );

  group('failed runs on the default branch', () {
    late PipelineAlerts alerts;
    List<AppNotification> poll(List<WorkflowRun> runs, DateTime now) =>
        alerts.runs('p1', runs, defaultBranch: 'main', now: now);
    setUp(() => alerts = PipelineAlerts());

    test('the first snapshot only seeds, even with failures', () {
      expect(poll([failed(1)], t0), isEmpty);
      expect(poll([failed(1)], at(1)), isEmpty, reason: 'same state never fires again');
    });

    test('fires once when a run fails, again after a re-run fails again', () {
      poll([run(1, status: RunStatus.inProgress, conclusion: null)], t0);
      final n = poll([failed(1, updatedAt: at(1))], at(1));
      expect(n, hasLength(1));
      expect(n.single.category, NotificationCategory.pipelines);
      expect(n.single.title, 'CI failed on main');
      expect(n.single.projectId, 'p1');
      expect(n.single.actions.single.id, kOpenDeploymentsAction.id);
      expect(poll([failed(1, updatedAt: at(1))], at(2)), isEmpty);

      poll([run(1, status: RunStatus.inProgress, conclusion: null, updatedAt: at(3))], at(3));
      final again = poll([failed(1, updatedAt: at(4))], at(4));
      expect(again, hasLength(1));
      expect(again.single.id, isNot(n.single.id));
    });

    test('a new run that is already failed fires; old ones scrolling into the list do not', () {
      poll([run(1)], at(10));
      expect(poll([failed(2, updatedAt: at(11)), run(1)], at(11)), hasLength(1));
      expect(poll([failed(2, updatedAt: at(11)), run(1), failed(0, updatedAt: at(-60))], at(12)), isEmpty);
    });

    test('other branches, pull requests and successes stay quiet', () {
      poll([], t0);
      expect(
        poll([
          failed(1, branch: 'feature', updatedAt: at(1)),
          run(2, event: 'pull_request', conclusion: RunConclusion.failure, updatedAt: at(1)),
          run(3, updatedAt: at(1)),
        ], at(1)),
        isEmpty,
      );
    });

    test('forgetting a project seeds again', () {
      poll([], t0);
      alerts.forgetProject('p1');
      expect(poll([failed(1, updatedAt: at(1))], at(1)), isEmpty);
    });
  });

  group('deployments', () {
    late PipelineAlerts alerts;
    setUp(() => alerts = PipelineAlerts());

    test('fire once on success or failure, never on first load', () {
      expect(alerts.deployments('p1', [deploy(1, DeploymentState.failure)], t0), isEmpty);
      expect(
        alerts.deployments('p1', [deploy(2, DeploymentState.inProgress, updatedAt: at(1))], at(1)),
        isEmpty,
      );
      final ok = alerts.deployments('p1', [deploy(2, DeploymentState.success, updatedAt: at(2))], at(2));
      expect(ok.single.title, 'Deployed abcdef1 to staging');
      expect(
        alerts.deployments('p1', [deploy(2, DeploymentState.success, updatedAt: at(2))], at(3)),
        isEmpty,
      );

      final bad = alerts.deployments('p1', [deploy(3, DeploymentState.error, updatedAt: at(4))], at(4));
      expect(bad.single.title, 'Deploy of abcdef1 to staging failed');
    });
  });

  group('hosts offline', () {
    late PipelineAlerts alerts;
    List<AppNotification> poll(List<RunnerHost> hosts, DateTime now) => alerts.hosts(
      hosts,
      projectOfRepo: const {'o/r': 'p1'},
      queueWait: const Duration(minutes: 15),
      now: now,
    );
    setUp(() => alerts = PipelineAlerts());

    test('fires once a host has been offline for 5 minutes, not on first load', () {
      expect(poll([host('a', lastSeen: t0), host('b', lastSeen: at(-60))], t0), isEmpty);
      expect(poll([host('a', lastSeen: t0), host('b', lastSeen: at(-60))], at(4)), isEmpty);
      final n = poll([host('a', lastSeen: t0), host('b', lastSeen: at(-60))], at(5));
      expect(n.single.title, 'Runner host box-a is offline');
      expect(n.single.body, startsWith('Not seen for 5 min'));
      expect(poll([host('a', lastSeen: t0)], at(6)), isEmpty);

      // Back online, then gone again: fires again.
      expect(poll([host('a', lastSeen: at(7))], at(7)), isEmpty);
      expect(poll([host('a', lastSeen: at(7))], at(12)), hasLength(1));
    });

    test('a host marked offline without any status counts from when it was first seen offline', () {
      poll([host('a', lastSeen: t0)], t0);
      expect(poll([host('a', lastSeen: t0), host('c')], at(1)), isEmpty, reason: 'a new host seeds');
      expect(poll([host('a', lastSeen: at(2)), host('c')], at(2)), isEmpty);
      expect(
        poll([host('a', lastSeen: at(6)), host('c')], at(6)).single.title,
        'Runner host box-c is offline',
      );
    });
  });

  group('long queue', () {
    late PipelineAlerts alerts;
    List<AppNotification> poll(List<RunnerHost> hosts, DateTime now, {int minutes = 15}) => alerts.hosts(
      hosts,
      projectOfRepo: const {'o/r': 'p1'},
      queueWait: Duration(minutes: minutes),
      now: now,
    );
    setUp(() => alerts = PipelineAlerts());

    test('fires once per job when it has waited longer than the limit', () {
      final old = job(1, at(-30));
      final fresh = job(2, t0);
      expect(
        poll([
          host('a', lastSeen: t0, queued: [old, fresh]),
        ], t0),
        isEmpty,
        reason: 'first load',
      );
      expect(
        poll([
          host('a', lastSeen: at(14), queued: [old, fresh]),
        ], at(14)),
        isEmpty,
      );
      final n = poll([
        host('a', lastSeen: at(15), queued: [old, fresh]),
      ], at(15));
      expect(n.single.title, 'build has been queued for 15 min');
      expect(n.single.projectId, 'p1');
      expect(
        poll([
          host('a', lastSeen: at(16), queued: [old, fresh]),
        ], at(16)),
        isEmpty,
      );
    });

    test('the same job on two hosts fires once; other repos and offline hosts are ignored', () {
      poll([host('a', lastSeen: t0)], t0);
      final j = job(3, t0);
      final n = poll([
        host(
          'a',
          lastSeen: at(20),
          queued: [
            j,
            job(4, t0, repo: 'x/y'),
          ],
        ),
        host('b', lastSeen: at(20), queued: [j]),
        host('c', lastSeen: at(20), queued: [job(5, t0)], offline: true),
      ], at(20));
      expect(n, hasLength(1));
    });

    test('a limit of zero turns the warning off', () {
      poll([host('a', lastSeen: t0)], t0, minutes: 0);
      expect(
        poll(
          [
            host('a', lastSeen: at(60), queued: [job(1, t0)]),
          ],
          at(60),
          minutes: 0,
        ),
        isEmpty,
      );
    });
  });

  test('turning the pipelines category off drops its notifications', () {
    const policy = NotificationPolicy(enabled: {NotificationCategory.pipelines: false});
    expect(policy.decide(NotificationCategory.pipelines, t0), Delivery.none);
    expect(const NotificationPolicy().decide(NotificationCategory.pipelines, t0), Delivery.desktop);
  });
}
