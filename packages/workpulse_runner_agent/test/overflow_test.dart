import 'dart:convert';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart' show LeaseState, OverflowLease, OverflowPolicy;
import 'package:workpulse_runner_agent/workpulse_runner_agent.dart';

import 'fakes.dart';

const be = 'alfinjiji/nestofar-be';
const ciLabels = '["self-hosted","workpulse","wp-ci"]';
const deployLabels = '["self-hosted","workpulse","wp-deploy"]';

Map<String, Object?> configJson({
  String mode = 'no-host-online',
  int wait = 10,
  int reserve = 500,
  int monthly = 2000,
  String dispatch = 'simple',
  String hostId = 'home',
  String visibility = 'private',
}) => {
  'version': 2,
  'configVersion': 1,
  'hostId': hostId,
  'namePrefix': 'wp-$hostId',
  'dispatch': dispatch,
  'capacity': {'slotsMode': 'fixed', 'slots': 1},
  'overflow': {'monthlyMinutes': monthly},
  'repos': [
    {
      'repo': be,
      'slots': {'wp-ci': 1, 'wp-deploy': 1},
      'overflow': {'mode': mode, 'waitMinutes': wait, 'minutesReserve': reserve},
    },
  ],
};

AgentConfig config({
  String mode = 'no-host-online',
  int wait = 10,
  int reserve = 500,
  int monthly = 2000,
  String dispatch = 'simple',
}) => AgentConfig.parse(
  jsonEncode(configJson(mode: mode, wait: wait, reserve: reserve, monthly: monthly, dispatch: dispatch)),
);

void main() {
  group('config', () {
    test('overflow is off unless configured', () {
      final json = configJson()..remove('overflow');
      (json['repos']! as List).cast<Map<String, Object?>>().single.remove('overflow');
      final c = AgentConfig.parse(jsonEncode(json));
      expect(c.repos.single.overflow.policy, const OverflowPolicy.never());
      expect(c.overflow.monthlyMinutes, 2000);
      expect(c.overflow.accountFor(be), 'alfinjiji');
    });

    test('per-repo block and account', () {
      final c = config(mode: 'wait', wait: 15, reserve: 300, monthly: 3000);
      expect(c.repos.single.overflow.policy, const OverflowPolicy.afterWait(Duration(minutes: 15)));
      expect(c.repos.single.overflow.minutesReserve, 300);
      expect(c.overflow.monthlyMinutes, 3000);
    });

    test('bad values are rejected with the key', () {
      Matcher fails(String fragment) =>
          throwsA(isA<ConfigException>().having((e) => '$e', 'message', contains(fragment)));
      expect(() => config(mode: 'sometimes'), fails('repos[0].overflow.mode'));
      final v1 = configJson()..['version'] = 1;
      expect(() => AgentConfig.parse(jsonEncode(v1)), fails('needs "version": 2'));
      final badMonthly = configJson()..['overflow'] = {'monthlyMinutes': -1};
      expect(() => AgentConfig.parse(jsonEncode(badMonthly)), fails('overflow.monthlyMinutes'));
    });
  });

  group('overflow', () {
    late FakeGitHub gh;
    late FakeDocker docker;
    late MemorySink sink;
    late FakeClock clock;
    late FakeProbe probe;
    late MemoryStateStore store;
    late List<String> logLines;
    late Supervisor sup;

    Supervisor newSupervisor() => Supervisor(
      github: gh,
      docker: docker,
      statusSink: sink,
      hostProbe: probe,
      diskProbe: FakeDiskProbe(),
      stateStore: store,
      log: Log(sink: logLines.add),
      clock: () => clock.now,
      githubPollInterval: Duration.zero,
    );

    setUp(() {
      gh = FakeGitHub()..visibility[be] = 'private';
      gh.variables[be] = {'RUNS_ON': ciLabels, 'RUNS_ON_DEPLOY': deployLabels};
      docker = FakeDocker();
      docker.onRun = (spec) {
        if (spec.labels['workpulse.role'] == 'runner') {
          gh.register(be, spec.env['RUNNER_NAME']!);
        }
      };
      sink = MemorySink();
      clock = FakeClock();
      probe = FakeProbe();
      store = MemoryStateStore();
      logLines = [];
      sup = newSupervisor();
    });

    Map<String, Object?> overflow() => sink.last['overflow']! as Map<String, Object?>;
    Map<String, Object?> repoStatus() => (overflow()['repos']! as List).cast<Map<String, Object?>>().single;
    List<Map<String, Object?>> flips() => (overflow()['flips']! as List).cast<Map<String, Object?>>();
    OverflowLease? lease() => OverflowLease.parse(gh.variables[be]?['WP_OVERFLOW_OWNER']);

    Future<void> tickAfter(Duration d) async {
      clock.advance(d);
      await sup.tick();
    }

    /// Gate closed (host overloaded), so this host can't take the repo's jobs.
    void hostDown() => probe.load1 = 100;
    void hostBack() => probe.load1 = 0.5;

    test('off: no variable or billing calls and no overflow section', () async {
      await sup.startup(config(mode: 'off'));
      hostDown();
      for (var i = 0; i < 5; i++) {
        await tickAfter(const Duration(minutes: 10));
      }
      expect(gh.variableCalls, isEmpty);
      expect(gh.billingCalls, 0);
      expect(sink.last['overflow'], isNull);
    });

    test('no-host-online: flips after the wait, restores the exact values when the host is back', () async {
      await sup.startup(config());
      await sup.tick();
      expect(repoStatus()['state'], 'self-hosted');
      expect(repoStatus()['reason'], 'this host is online');
      expect(gh.variableCalls, ['GET $be WP_OVERFLOW_OWNER']); // one lease read at start

      hostDown();
      await tickAfter(const Duration(minutes: 1));
      await tickAfter(const Duration(minutes: 5));
      expect(repoStatus()['reason'], contains('overflow after 10m'));
      expect(gh.variables[be]!['RUNS_ON'], ciLabels);

      await tickAfter(const Duration(minutes: 5));
      expect(repoStatus()['state'], 'claiming');
      expect(lease()!.host, 'home');
      expect(gh.variables[be]!['RUNS_ON'], ciLabels, reason: 'nothing flips before the settle period');

      await tickAfter(const Duration(seconds: 25));
      expect(repoStatus()['state'], 'hosted');
      expect(gh.variables[be], {
        'RUNS_ON': '"ubuntu-24.04"',
        'RUNS_ON_DEPLOY': '"ubuntu-22.04"',
        'WP_OVERFLOW_OWNER': isA<String>(),
      });
      expect(lease()!.state, LeaseState.flipped);
      expect(lease()!.prev, {'RUNS_ON': ciLabels, 'RUNS_ON_DEPLOY': deployLabels});
      expect(repoStatus()['previous'], {'RUNS_ON': ciLabels, 'RUNS_ON_DEPLOY': deployLabels});
      expect(flips().single['action'], 'flip');
      expect(flips().single['reason'], 'no host online for 10m');
      expect((store.state!['hosted']! as Map).keys, [be], reason: 'previous values persisted locally');
      expect(logLines.any((l) => l.contains('$be -> GitHub-hosted')), isTrue);

      // Still down: stays hosted, no further variable calls (only on decision changes).
      final calls = gh.variableCalls.length;
      await tickAfter(const Duration(minutes: 1));
      await tickAfter(const Duration(minutes: 1));
      expect(gh.variableCalls.length, calls);

      hostBack();
      await tickAfter(const Duration(seconds: 5));
      await tickAfter(const Duration(minutes: 1));
      expect(repoStatus()['state'], 'hosted');
      await tickAfter(const Duration(minutes: 1));
      expect(repoStatus()['state'], 'self-hosted');
      expect(gh.variables[be], {'RUNS_ON': ciLabels, 'RUNS_ON_DEPLOY': deployLabels});
      expect(flips().last['action'], 'restore');
      expect(flips().last['reason'], contains('capacity is back'));
      expect(store.state!['hosted'], isEmpty);
    });

    test('below the reserve: no flip, the reason is in status.json', () async {
      gh.minutesUsed = 1600; // 400 left of 2000, reserve 500
      await sup.startup(config());
      hostDown();
      await sup.tick();
      await tickAfter(const Duration(minutes: 30));
      await tickAfter(const Duration(minutes: 1));
      expect(repoStatus()['state'], 'self-hosted');
      expect(
        repoStatus()['reason'],
        'no host online for 31m, but only 400 hosted minutes left (reserve 500)',
      );
      expect(repoStatus()['minutesRemaining'], 400);
      expect((overflow()['hostedMinutes']! as List).single, containsPair('source', 'billing'));
      expect(gh.variableCalls.where((c) => c.startsWith('PUT')), isEmpty);
    });

    test('minutes dropping to the reserve while flipped restores', () async {
      await sup.startup(config());
      hostDown();
      await sup.tick();
      await tickAfter(const Duration(minutes: 11));
      await tickAfter(const Duration(seconds: 25));
      expect(repoStatus()['state'], 'hosted');
      gh.minutesUsed = 1990;
      await tickAfter(const Duration(minutes: 16)); // billing is re-read every 15 minutes
      expect(repoStatus()['state'], 'self-hosted');
      expect(flips().last['reason'], contains('reserve of 500'));
      expect(gh.variables[be]!['RUNS_ON'], ciLabels);
    });

    test('billing API unavailable: counts finished hosted jobs against monthlyMinutes', () async {
      gh.minutesUsed = null;
      await sup.startup(config(monthly: 600, reserve: 500));
      await sup.tick();
      final job = gh.queueJob(be, name: 'build', labels: ['ubuntu-24.04'], createdAt: clock.now);
      await tickAfter(const Duration(seconds: 5));
      expect(sup.queuePoller.hostedActive(be), isTrue);
      gh.finish(
        be,
        job,
        startedAt: clock.now,
        completedAt: clock.now.add(const Duration(minutes: 120, seconds: 1)),
      );
      await tickAfter(const Duration(seconds: 5));
      await tickAfter(const Duration(seconds: 5));
      final minutes = (overflow()['hostedMinutes']! as List).cast<Map<String, Object?>>().single;
      expect(minutes['source'], 'counted');
      expect(minutes['used'], 121);
      expect(minutes['remaining'], 479);
      expect(minutes['error'], contains('404'));
      expect(store.state!['countedMinutes'], 121);

      hostDown();
      await tickAfter(const Duration(seconds: 5));
      await tickAfter(const Duration(minutes: 20));
      expect(repoStatus()['reason'], contains('only 479 hosted minutes left'));
    });

    test('RUNS_ON not set: nothing to flip, the claim is released', () async {
      gh.variables[be] = {};
      await sup.startup(config(wait: 0));
      hostDown();
      await sup.tick();
      await tickAfter(const Duration(seconds: 5));
      await tickAfter(const Duration(seconds: 25));
      expect(repoStatus()['state'], 'self-hosted');
      expect(repoStatus()['reason'], contains('RUNS_ON is not set to self-hosted labels'));
      expect(gh.variables[be], isEmpty);
      final calls = gh.variableCalls.length;
      await tickAfter(const Duration(minutes: 5));
      expect(gh.variableCalls.length, calls, reason: 'rechecked only after 15 minutes');
    });

    test("another host's online runner keeps no-host-online from flipping", () async {
      await sup.startup(config(wait: 1));
      gh.register(be, 'wp-office-nestofar-be-wp-ci-1');
      hostDown();
      await sup.tick();
      await tickAfter(const Duration(minutes: 5));
      expect(repoStatus()['reason'], "another host's runner is online");
      expect(gh.variableCalls.where((c) => c.startsWith('PUT')), isEmpty);
    });

    test('public repos never flip', () async {
      gh.visibility[be] = 'public';
      await sup.startup(config(wait: 0));
      hostDown();
      await sup.tick();
      await tickAfter(const Duration(minutes: 30));
      expect(repoStatus()['reason'], contains('never overflows'));
      expect(gh.variableCalls.where((c) => c.startsWith('PUT')), isEmpty);
    });

    test('a lower host id that claims during the settle period wins; this host observes', () async {
      await sup.startup(config(wait: 0));
      hostDown();
      gh.onPutVariable = (repo, name, value) {
        if (name == 'WP_OVERFLOW_OWNER' && OverflowLease.parse(value)!.host == 'home') {
          // "alpha" < "home": it preempts our claim.
          gh.variables[repo]![name] = OverflowLease(host: 'alpha', at: clock.now).encode();
        }
      };
      await sup.tick();
      await tickAfter(const Duration(seconds: 5));
      expect(repoStatus()['state'], 'claiming');
      await tickAfter(const Duration(seconds: 25));
      expect(repoStatus()['state'], 'observing');
      expect(repoStatus()['owner'], 'alpha');
      expect(gh.variables[be]!['RUNS_ON'], ciLabels, reason: 'this host did not flip');
    });

    test('a fresh lease of another host is respected', () async {
      gh.variables[be]!['WP_OVERFLOW_OWNER'] = OverflowLease(
        host: 'office',
        at: clock.now,
        state: LeaseState.flipped,
        prev: const {'RUNS_ON': ciLabels},
        set: const {'RUNS_ON': '"ubuntu-24.04"'},
      ).encode();
      gh.variables[be]!['RUNS_ON'] = '"ubuntu-24.04"';
      await sup.startup(config(wait: 0));
      hostDown();
      await sup.tick();
      expect(repoStatus()['state'], 'observing');
      expect(repoStatus()['reason'], 'host office overflows this repo');
    });

    test('an expired flipped lease is taken over and restored when this host can serve', () async {
      gh.variables[be]!['WP_OVERFLOW_OWNER'] = OverflowLease(
        host: 'office',
        at: clock.now.subtract(const Duration(hours: 2)),
        state: LeaseState.flipped,
        prev: const {'RUNS_ON': ciLabels},
        set: const {'RUNS_ON': '"ubuntu-24.04"'},
      ).encode();
      gh.variables[be]!['RUNS_ON'] = '"ubuntu-24.04"';
      await sup.startup(config());
      gh.queueJob(be, name: 'hosted build', labels: ['ubuntu-24.04'], createdAt: clock.now);
      await sup.tick(); // sees the hosted job, reads the stale lease, claims it
      expect(repoStatus()['state'], 'claiming');
      await tickAfter(const Duration(seconds: 25));
      expect(repoStatus()['state'], 'hosted');
      expect(flips().last['action'], 'adopt');
      await tickAfter(const Duration(minutes: 1));
      await tickAfter(const Duration(minutes: 2));
      expect(repoStatus()['state'], 'self-hosted');
      expect(gh.variables[be], {'RUNS_ON': ciLabels, 'RUNS_ON_DEPLOY': deployLabels});
    });

    test('a restart keeps the flip and restores it later', () async {
      await sup.startup(config(wait: 0));
      hostDown();
      await sup.tick();
      await tickAfter(const Duration(seconds: 5));
      await tickAfter(const Duration(seconds: 25));
      expect(repoStatus()['state'], 'hosted');
      await sup.shutdown();

      sup = newSupervisor();
      await sup.startup(config(wait: 0));
      await sup.tick();
      expect(repoStatus()['state'], 'hosted');
      hostBack();
      await tickAfter(const Duration(seconds: 5));
      await tickAfter(const Duration(minutes: 2));
      expect(repoStatus()['state'], 'self-hosted');
      expect(gh.variables[be]!['RUNS_ON'], ciLabels);
    });

    test('wait mode (priority dispatch): a job queued for N minutes with no free slot flips', () async {
      await sup.startup(config(mode: 'wait', wait: 10, dispatch: 'priority'));
      final first = gh.queueJob(be, name: 'pr 1', createdAt: clock.now);
      await sup.tick(); // registers the host's only slot for "pr 1"
      gh.assign(be, first, 'wp-home-nestofar-be-wp-ci-1');
      gh.queueJob(be, name: 'pr 2', createdAt: clock.now);
      await tickAfter(const Duration(seconds: 15));
      expect(repoStatus()['reason'], contains('oldest queued job waited'));
      await tickAfter(const Duration(minutes: 10));
      expect(repoStatus()['state'], 'claiming');
      await tickAfter(const Duration(seconds: 25));
      expect(repoStatus()['state'], 'hosted');
      expect(gh.variables[be]!['RUNS_ON'], '"ubuntu-24.04"');
    });

    test('turning overflow off while flipped restores', () async {
      await sup.startup(config(wait: 0));
      hostDown();
      await sup.tick();
      await tickAfter(const Duration(seconds: 5));
      await tickAfter(const Duration(seconds: 25));
      expect(repoStatus()['state'], 'hosted');
      await sup.applyConfig(config(mode: 'off'));
      await tickAfter(const Duration(seconds: 5));
      expect(gh.variables[be], {'RUNS_ON': ciLabels, 'RUNS_ON_DEPLOY': deployLabels});
      expect(flips().last['reason'], 'overflow is off');
    });
  });
}
