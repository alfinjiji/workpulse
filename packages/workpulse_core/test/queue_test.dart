import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _t0 = DateTime.utc(2026, 12, 8, 10);
var _ids = 0;

DispatchJob job(String repo, String cls, int minute, {String? label}) => DispatchJob(
  repo: repo,
  runId: 1000 + _ids,
  jobId: ++_ids,
  name: '$cls-$minute',
  priorityClass: cls,
  runnerLabel: label ?? (isDeployClass(cls) ? deployLabel : ciLabel),
  createdAt: _t0.add(Duration(minutes: minute)),
);

const _be = 'o/be';
const _fe = 'o/fe';
const _repos = [
  DispatchRepo(repo: _be, labelSlots: {ciLabel: 16, deployLabel: 16}),
  DispatchRepo(repo: _fe, labelSlots: {ciLabel: 16, deployLabel: 16}),
];

DispatchRunner busy(String repo, String cls) => DispatchRunner(
  repo: repo,
  priorityClass: cls,
  runnerLabel: isDeployClass(cls) ? deployLabel : ciLabel,
  busy: true,
);

List<String> chosen(DispatchPlan p) => [for (final r in p.registrations) r.job.name];

void main() {
  group('classifyJob', () {
    test('deploy jobs: prod from hints, anything else staging', () {
      expect(classifyJob(labels: ['self-hosted', 'wp-deploy'], event: 'workflow_dispatch'), stagingDeploy);
      expect(
        classifyJob(
          labels: ['self-hosted', 'workpulse', 'wp-deploy'],
          event: 'workflow_dispatch',
          hints: ['Deploy prod (main)', 'deploy'],
        ),
        prodDeploy,
      );
      expect(
        classifyJob(labels: ['WP-DEPLOY'], event: 'push', hints: [null, 'deploy / production']),
        prodDeploy,
      );
      // `product` is not `prod`.
      expect(
        classifyJob(labels: ['wp-deploy'], event: 'push', hints: ['Deploy product page']),
        stagingDeploy,
      );
    });

    test('CI by event and branch', () {
      const ci = ['self-hosted', 'workpulse', 'wp-ci'];
      expect(classifyJob(labels: ci, event: 'push', headBranch: 'main', defaultBranch: 'main'), ciMain);
      expect(classifyJob(labels: ci, event: 'push', headBranch: 'v1.4.0', defaultBranch: 'main'), ciMain);
      expect(classifyJob(labels: ci, event: 'push', headBranch: 'feat/x', defaultBranch: 'main'), ciPr);
      expect(classifyJob(labels: ci, event: 'pull_request', headBranch: 'main'), ciPr);
      expect(classifyJob(labels: ci, event: 'merge_group'), ciPr);
      expect(
        classifyJob(labels: ci, event: 'schedule', headBranch: 'main', defaultBranch: 'main'),
        otherClass,
      );
      expect(classifyJob(labels: ci, event: 'workflow_dispatch'), otherClass);
      // Without a class label: by event, too.
      expect(classifyJob(labels: ['self-hosted', 'workpulse'], event: 'pull_request'), ciPr);
    });
  });

  group('labels', () {
    test('canServe needs every job label on the runner', () {
      expect(canServe(['self-hosted', 'linux', 'x64', 'workpulse', 'wp-ci'], ciLabel), isTrue);
      expect(canServe(['self-hosted', 'workpulse', 'wp-ci'], ciLabel), isTrue);
      expect(canServe(['Self-Hosted', 'Linux', 'X64'], ciLabel), isTrue);
      expect(canServe(['self-hosted', 'wp-deploy'], ciLabel), isFalse);
      expect(canServe(['self-hosted', 'gpu'], ciLabel), isFalse);
      expect(canServe(['ubuntu-24.04'], ciLabel), isFalse);
      expect(canServe([], ciLabel), isFalse);
    });

    test('runnerLabelFor picks the class label, wp-ci without one', () {
      expect(runnerLabelFor(['self-hosted', 'workpulse', 'wp-deploy']), deployLabel);
      expect(runnerLabelFor(['self-hosted', 'workpulse']), ciLabel);
      expect(runnerLabelFor(['self-hosted', 'wp-ci', 'wp-deploy']), isNull);
      expect(runnerLabelFor(['ubuntu-latest']), isNull);
    });
  });

  group('PriorityQueueConfig', () {
    test('defaults', () {
      const c = PriorityQueueConfig();
      expect(c.order, priorityClasses);
      expect(c.reserved, {stagingDeploy: 1});
      expect(c.idleTimeout, const Duration(seconds: 120));
      expect(PriorityQueueConfig.fromJson(const {}).toJson(), c.toJson());
    });

    test('a partial order keeps the rest in default order', () {
      final c = PriorityQueueConfig.fromJson(const {
        'order': [ciMain, prodDeploy],
      });
      expect(c.order, [ciMain, prodDeploy, stagingDeploy, ciPr, otherClass]);
    });

    test('rejects unknown classes and bad numbers', () {
      for (final bad in <Map<String, Object?>>[
        {'order': 'x'},
        {
          'order': ['ci-nightly'],
        },
        {
          'reserved': {'wp-ci': 1},
        },
        {
          'reserved': {ciPr: -1},
        },
        {
          'limits': {ciPr: 0},
        },
        {'idleTimeoutSeconds': 5},
      ]) {
        expect(() => PriorityQueueConfig.fromJson(bad), throwsFormatException, reason: '$bad');
      }
    });

    test('reservations never take the last slot', () {
      const c = PriorityQueueConfig(reserved: {prodDeploy: 1, stagingDeploy: 2});
      expect(c.effectiveReserved(5), {prodDeploy: 1, stagingDeploy: 2});
      expect(c.effectiveReserved(3), {prodDeploy: 1, stagingDeploy: 1});
      expect(c.effectiveReserved(2), {prodDeploy: 1});
      expect(c.effectiveReserved(1), isEmpty);
    });
  });

  group('planDispatch', () {
    test('class order first, then age', () {
      final p = planDispatch(
        slotLimit: 10,
        runners: const [],
        repos: _repos,
        queued: [
          job(_be, ciPr, 1),
          job(_be, otherClass, 0),
          job(_be, ciMain, 3),
          job(_be, prodDeploy, 9),
          job(_be, stagingDeploy, 5),
          job(_be, ciPr, 2),
        ],
      );
      expect(chosen(p), ['prod-deploy-9', 'staging-deploy-5', 'ci-main-3', 'ci-pr-1', 'ci-pr-2', 'other-0']);
      expect(p.registrations.first.runnerLabel, deployLabel);
      expect(p.registrations[2].runnerLabel, ciLabel);
    });

    test(
      'a staging deploy queued after 3 PR builds starts first; PR builds never take the reserved slot',
      () {
        // 3-slot host, three PR builds waiting: two run, the reserved slot stays free.
        final first = planDispatch(
          slotLimit: 3,
          runners: const [],
          repos: _repos,
          queued: [job(_be, ciPr, 0), job(_fe, ciPr, 1), job(_be, ciPr, 2)],
        );
        expect(chosen(first), ['ci-pr-0', 'ci-pr-1']);
        expect(first.jobs.last.reason, contains('reserved'));
        final pr = first.classSlots.firstWhere((c) => c.priorityClass == ciPr);
        expect(pr, const ClassSlots(priorityClass: ciPr, used: 2, free: 0, reserved: 0, queued: 3));
        final staging = first.classSlots.firstWhere((c) => c.priorityClass == stagingDeploy);
        expect(staging.free, 1);
        expect(staging.reserved, 1);

        // Then the deploy arrives (later than every PR build) and gets the last slot.
        final second = planDispatch(
          slotLimit: 3,
          runners: [busy(_be, ciPr), busy(_fe, ciPr)],
          repos: _repos,
          queued: [job(_be, ciPr, 2), job(_be, stagingDeploy, 3)],
        );
        expect(chosen(second), ['staging-deploy-3']);
      },
    );

    test('all slots free: the deploy is chosen before older PR builds', () {
      final p = planDispatch(
        slotLimit: 1,
        runners: const [],
        repos: _repos,
        queued: [job(_be, ciPr, 0), job(_be, ciPr, 1), job(_fe, ciPr, 2), job(_fe, stagingDeploy, 3)],
      );
      expect(chosen(p), ['staging-deploy-3']);
    });

    test('a higher class may use a lower class reservation', () {
      final p = planDispatch(
        slotLimit: 2,
        runners: [busy(_be, ciPr)],
        repos: _repos,
        queued: [job(_be, prodDeploy, 0)],
      );
      expect(chosen(p), ['prod-deploy-0']);
    });

    test('a lower class does not take a higher reservation while it is unmet', () {
      const config = PriorityQueueConfig(reserved: {prodDeploy: 1});
      final p = planDispatch(
        slotLimit: 2,
        runners: [busy(_be, ciPr)],
        repos: _repos,
        config: config,
        queued: [job(_be, stagingDeploy, 0)],
      );
      expect(p.registrations, isEmpty);
      // Once a prod deploy runs, the reservation is met.
      final q = planDispatch(
        slotLimit: 3,
        runners: [busy(_be, ciPr), busy(_be, prodDeploy)],
        repos: _repos,
        config: config,
        queued: [job(_be, stagingDeploy, 0)],
      );
      expect(chosen(q), ['staging-deploy-0']);
    });

    test('per-project maxParallel', () {
      final p = planDispatch(
        slotLimit: 6,
        runners: [busy(_be, ciPr)],
        repos: const [
          DispatchRepo(repo: _be, labelSlots: {ciLabel: 4}, maxParallel: 2),
          DispatchRepo(repo: _fe, labelSlots: {ciLabel: 4}),
        ],
        queued: [job(_be, ciMain, 0), job(_be, ciMain, 1), job(_fe, ciPr, 2)],
      );
      expect(chosen(p), ['ci-main-0', 'ci-pr-2']);
      expect(p.jobs.firstWhere((j) => j.job.name == 'ci-main-1').reason, 'repo maxParallel 2 reached');
    });

    test('per-repo label slots: a repo without wp-deploy slots gets no deploy runner', () {
      final p = planDispatch(
        slotLimit: 6,
        runners: const [],
        repos: const [
          DispatchRepo(repo: _be, labelSlots: {ciLabel: 1}),
        ],
        queued: [job(_be, stagingDeploy, 0), job(_be, ciPr, 1), job(_be, ciPr, 2)],
      );
      expect(chosen(p), ['ci-pr-1']);
      expect(p.jobs.first.reason, 'repo has no wp-deploy slots');
      expect(p.jobs.last.reason, contains('wp-ci slots of the repo in use'));
    });

    test('per-class limits', () {
      final p = planDispatch(
        slotLimit: 8,
        runners: [busy(_be, otherClass)],
        repos: _repos,
        config: const PriorityQueueConfig(limits: {otherClass: 2, ciPr: 1}),
        queued: [job(_be, otherClass, 0), job(_fe, otherClass, 1), job(_be, ciPr, 2), job(_fe, ciPr, 3)],
      );
      expect(chosen(p), ['ci-pr-2', 'other-0']);
      final other = p.classSlots.firstWhere((c) => c.priorityClass == otherClass);
      expect(other.used, 2);
      expect(other.free, 0);
      expect(other.limit, 2);
    });

    test('fairness: repos take turns inside a class', () {
      final p = planDispatch(
        slotLimit: 4,
        runners: const [],
        repos: _repos,
        config: const PriorityQueueConfig(reserved: {}),
        queued: [
          job(_be, ciPr, 0),
          job(_be, ciPr, 1),
          job(_be, ciPr, 2),
          job(_be, ciPr, 3),
          job(_fe, ciPr, 10),
          job(_fe, ciPr, 11),
        ],
      );
      // be's oldest, fe's oldest, be's second, fe's second.
      expect(chosen(p), ['ci-pr-0', 'ci-pr-10', 'ci-pr-1', 'ci-pr-11']);
    });

    test('a runner that is not busy covers one queued job of its repo and label', () {
      final p = planDispatch(
        slotLimit: 4,
        runners: const [DispatchRunner(repo: _be, runnerLabel: ciLabel, priorityClass: ciPr)],
        repos: _repos,
        queued: [job(_be, ciPr, 0), job(_be, ciPr, 1), job(_fe, ciPr, 2)],
      );
      // be's first job is covered; fe's first comes before be's second (turns).
      expect(chosen(p), ['ci-pr-2', 'ci-pr-1']);
      expect(p.jobs.first.dispatched, isTrue);
      expect(p.jobs.first.reason, isNull);
    });

    test('gate closed or host full: nothing registers', () {
      final queued = [job(_be, prodDeploy, 0)];
      final gated = planDispatch(
        slotLimit: 3,
        runners: const [],
        repos: _repos,
        queued: queued,
        gateOpen: false,
      );
      expect(gated.registrations, isEmpty);
      expect(gated.jobs.single.reason, 'gate closed');
      expect(gated.classSlots.every((c) => c.free == 0), isTrue);
      final full = planDispatch(
        slotLimit: 2,
        runners: [busy(_be, ciPr), busy(_fe, ciPr)],
        repos: _repos,
        queued: queued,
      );
      expect(full.registrations, isEmpty);
      expect(full.jobs.single.reason, 'no free slot');
    });

    test('jobs of repos the host does not serve wait', () {
      final p = planDispatch(
        slotLimit: 3,
        runners: const [],
        repos: _repos,
        queued: [job('o/other', ciPr, 0)],
      );
      expect(p.registrations, isEmpty);
      expect(p.jobs.single.reason, 'repo not configured on this host');
    });
  });

  test('expiredIdle: idle for the timeout or longer, never busy ones', () {
    final now = _t0.add(const Duration(minutes: 10));
    final out = expiredIdle<String>(
      {
        'a': now.subtract(const Duration(seconds: 120)),
        'b': now.subtract(const Duration(seconds: 119)),
        'c': null,
        'd': now.subtract(const Duration(hours: 1)),
      },
      now,
      const Duration(seconds: 120),
    );
    expect(out, ['a', 'd']);
  });

  test('dispatchOffset is stable per host and inside the period', () {
    const period = Duration(seconds: 5);
    expect(dispatchOffset('home', period), dispatchOffset('home', period));
    expect(dispatchOffset('home', period), isNot(dispatchOffset('office', period)));
    for (final h in ['a', 'home', 'office', 'x-1']) {
      final o = dispatchOffset(h, period);
      expect(o >= Duration.zero && o < period, isTrue);
    }
  });
}
