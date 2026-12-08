import 'dart:convert';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart' show HostStatus, SlotsMode;
import 'package:workpulse_runner_agent/workpulse_runner_agent.dart';

import 'fakes.dart';

const be = 'alfinjiji/nestofar-be';
const fe = 'alfinjiji/nestofar-fe';

AgentConfig v2({Map<String, Object?>? capacity, List<Map<String, Object?>>? repos, int configVersion = 1}) =>
    AgentConfig.parse(jsonEncode(v2Json(capacity: capacity, repos: repos, configVersion: configVersion)));

Map<String, Object?> v2Json({
  Map<String, Object?>? capacity,
  List<Map<String, Object?>>? repos,
  int configVersion = 1,
}) => {
  'version': 2,
  'configVersion': configVersion,
  'hostId': 'home',
  'hostName': 'Home server',
  'namePrefix': 'wp-home',
  'capacity': ?capacity,
  'repos':
      repos ??
      [
        {
          'repo': be,
          'slots': {'wp-ci': 2},
        },
        {
          'repo': fe,
          'slots': {'wp-ci': 1},
        },
      ],
};

void main() {
  late FakeGitHub gh;
  late FakeDocker docker;
  late MemorySink sink;
  late FakeClock clock;
  late FakeProbe probe;
  late FakeDiskProbe disk;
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
    disk = FakeDiskProbe();
    logLines = [];
    sup = Supervisor(
      github: gh,
      docker: docker,
      statusSink: sink,
      hostProbe: probe,
      diskProbe: disk,
      log: Log(sink: logLines.add),
      clock: () => clock.now,
      githubPollInterval: Duration.zero,
    );
  });

  Set<String> runnersUp() => {
    for (final c in docker.containers.values)
      if (c.spec.labels['workpulse.role'] == 'runner' && c.running) c.spec.env['RUNNER_NAME']!,
  };
  Map<String, Object?> runner(String name) =>
      (sink.last['runners']! as List).cast<Map<String, Object?>>().firstWhere((r) => r['name'] == name);

  /// The runner finished its one job (ephemeral runner exits 0).
  void finishJob(String slotId) {
    docker.exit('runner-$slotId', 0);
    gh.runners[slotId.startsWith('nestofar-be') ? be : fe]!.removeWhere((r) => r.name == 'wp-home-$slotId');
  }

  group('slot limit', () {
    test('schema 1 starts every configured slot with no gate, limits or disk probe', () async {
      final json = v2Json(capacity: {'slotsMode': 'auto', 'slots': 1})..['version'] = 1;
      await sup.startup(AgentConfig.parse(jsonEncode(json)));
      probe.load1 = 100;
      await sup.tick();
      expect(runnersUp(), hasLength(3));
      expect(sink.last['gate'], isNull);
      expect(sink.last['capacity'], isNull);
      expect(disk.calls, 0);
      expect(docker.runs.every((s) => s.limits == null), isTrue);
    });

    test('auto: a host with 8 cores and 7.6 GB runs 1 job; the other slots wait', () async {
      probe.memoryMb = 7800;
      await sup.startup(v2(capacity: {'slotsMode': 'auto'}));
      await sup.tick();
      expect(runnersUp(), {'wp-home-nestofar-be-wp-ci-1'});
      expect(gh.tokensIssued, hasLength(1), reason: 'only one runner registers');
      expect(runner('wp-home-nestofar-be-wp-ci-2')['state'], 'stopped');
      expect(runner('wp-home-nestofar-fe-wp-ci-1')['state'], 'stopped');
      expect(sink.last['capacity'], {
        'slotsMode': 'auto',
        'slotLimit': 1,
        'activeSlots': 1,
        'cpusPerJob': 2.0,
        'memoryMbPerJob': 4096,
      });
      expect(sink.last['gate'], isNull);
    });

    test('auto on a big host is capped by the configured slots; fairness across repos', () async {
      probe
        ..cpus =
            5 // (5-1)/2 = 2
        ..memoryMb = 64 * 1024;
      await sup.startup(v2(capacity: {'slotsMode': 'auto'}));
      await sup.tick();
      expect(runnersUp(), {
        'wp-home-nestofar-be-wp-ci-1',
        'wp-home-nestofar-fe-wp-ci-1',
      }, reason: 'first slot of every repo before the second of any');
      // A finished job frees the slot for whoever is next in line.
      finishJob('nestofar-fe-wp-ci-1');
      await sup.tick();
      expect(runnersUp(), hasLength(2));
    });

    test('fixed with slots overrides the hardware; fixed without slots runs every slot', () async {
      await sup.startup(v2(capacity: {'slotsMode': 'fixed', 'slots': 1}));
      await sup.tick();
      expect(runnersUp(), hasLength(1));
      expect((sink.last['capacity']! as Map)['slotLimit'], 1);

      await sup.applyConfig(v2(configVersion: 2, capacity: {'slotsMode': 'fixed'}));
      await sup.tick();
      expect(runnersUp(), hasLength(3));
      expect((sink.last['capacity']! as Map)['slotLimit'], isNull);
    });

    test('lowering the limit removes idle runners (and deregisters them), never busy ones', () async {
      await sup.startup(v2());
      await sup.tick();
      await sup.tick();
      expect(runnersUp(), hasLength(3));
      gh.register(fe, 'wp-home-nestofar-fe-wp-ci-1', busy: true);

      await sup.applyConfig(v2(configVersion: 2, capacity: {'slots': 1}));
      await sup.tick();
      expect(runnersUp(), {'wp-home-nestofar-fe-wp-ci-1'});
      expect(gh.deleted, unorderedEquals(['wp-home-nestofar-be-wp-ci-1', 'wp-home-nestofar-be-wp-ci-2']));
      expect(logLines.join('\n'), contains('above the host slot limit (1)'));
    });
  });

  group('live-load gate', () {
    test('closes under CPU load: no new runner registers, status gives the reason, reopens after', () async {
      await sup.startup(v2(capacity: {'slotsMode': 'fixed', 'slots': 1}));
      await sup.tick();
      expect(runnersUp(), {'wp-home-nestofar-be-wp-ci-1'});

      probe.load1 = 7.5; // >= 0.8 x 8
      finishJob('nestofar-be-wp-ci-1');
      final tokens = gh.tokensIssued.length;
      await sup.tick();
      await sup.tick();
      expect(runnersUp(), isEmpty, reason: 'the finished runner is not replaced while gated');
      expect(gh.tokensIssued, hasLength(tokens), reason: 'no registration token requested');
      expect(sink.last['gate'], 'load 7.50 >= 6.40 (0.80 x 8 cores)');
      expect(runner('wp-home-nestofar-be-wp-ci-1')['state'], 'stopped');
      expect(HostStatus.fromJson(sink.last).gate, 'load 7.50 >= 6.40 (0.80 x 8 cores)');
      expect(logLines.join('\n'), contains('gate closed: load 7.50'));
      probe.load1 = 7.9;
      await sup.tick();
      expect(sink.last['gate'], startsWith('load 7.90'));
      expect(logLines.where((l) => l.contains('gate closed')), hasLength(1), reason: 'logged once');

      probe.load1 = 2;
      await sup.tick();
      expect(sink.last['gate'], isNull);
      expect(runnersUp(), {'wp-home-nestofar-be-wp-ci-1'});
      expect(logLines.join('\n'), contains('gate open again'));
    });

    test('running runners keep running while the gate is closed', () async {
      await sup.startup(v2());
      await sup.tick();
      probe.memoryUsedPercent = 92;
      await sup.tick();
      expect(sink.last['gate'], 'memory 92% >= 85%');
      expect(runnersUp(), hasLength(3));
    });

    test('thresholds come from the config', () async {
      await sup.startup(v2(capacity: {'loadFactor': 2, 'maxMemoryUsedPercent': 95}));
      probe
        ..load1 = 10
        ..memoryUsedPercent = 92;
      await sup.tick();
      expect(sink.last['gate'], isNull);
      probe.load1 = 16;
      await sup.tick();
      expect(sink.last['gate'], 'load 16 >= 16 (2 x 8 cores)');
    });

    test('low disk prunes what finished slots left behind, then reopens if that freed enough', () async {
      await sup.startup(v2(capacity: {'slots': 1}));
      await sup.tick();
      expect(runnersUp(), {'wp-home-nestofar-be-wp-ci-1'});
      // Leftovers of finished slots: a tool cache of a waiting slot and an orphan dind volume.
      docker.volumes['wp-toolcache-nestofar-fe-wp-ci-1'] = {
        agentLabel: '1',
        slotLabel: 'nestofar-fe-wp-ci-1',
        kindLabel: kindCache,
      };
      docker.volumes['wp-dind-gone-wp-ci-1'] = {agentLabel: '1', slotLabel: 'gone-wp-ci-1'};
      docker.volumes['not-ours'] = {};
      docker.onRemoveVolumes = (names) {
        // Slot recycling removes volumes too; only the prune frees the space here.
        if (names.contains('wp-dind-gone-wp-ci-1')) disk.freeGb = 40;
      };

      disk.freeGb = 12;
      clock.advance(const Duration(minutes: 2)); // next disk probe is due
      finishJob('nestofar-be-wp-ci-1');
      await sup.tick();

      expect(docker.volumes.keys, isNot(contains('wp-toolcache-nestofar-fe-wp-ci-1')));
      expect(docker.volumes.keys, isNot(contains('wp-dind-gone-wp-ci-1')));
      expect(docker.volumes.keys, contains('not-ours'));
      expect(
        docker.volumes.keys,
        contains('wp-dind-nestofar-be-wp-ci-1'),
        reason: 'the active slot (restarted this tick) keeps its volumes',
      );
      expect(logLines.join('\n'), contains('low disk: pruned'));
      expect(sink.last['gate'], isNull);
      expect((sink.last['load']! as Map)['diskFreeGb'], 40.0);
      expect((sink.last['capability']! as Map)['diskFreeGb'], 40.0);
      expect(runnersUp(), {'wp-home-nestofar-be-wp-ci-1'});
    });

    test('disk still low after pruning keeps the gate closed', () async {
      await sup.startup(v2());
      disk.freeGb = 9.5;
      await sup.tick();
      expect(sink.last['gate'], 'disk free 9.50 GB <= 15 GB');
      expect(runnersUp(), isEmpty);
    });

    test('disk is probed once per interval; a failing probe is reported once and ignored', () async {
      await sup.startup(v2());
      await sup.tick();
      await sup.tick();
      expect(disk.calls, 1);
      clock.advance(const Duration(seconds: 61));
      disk.error = DockerException('docker run: no such image');
      await sup.tick();
      clock.advance(const Duration(seconds: 61));
      await sup.tick();
      expect(disk.calls, 3);
      final errors = (sink.last['errors']! as List).cast<Map<String, Object?>>();
      expect(errors.where((e) => (e['message']! as String).contains('disk probe failed')), hasLength(1));
      expect(sink.last['gate'], isNull);
      expect((sink.last['load']! as Map)['diskFreeGb'], isNull);
    });
  });

  group('job limits', () {
    test('runner and dind get --cpus / --memory of the per-job budget', () async {
      await sup.startup(v2(capacity: {'ramPerJobGb': 3}));
      await sup.tick();
      for (final s in docker.runs) {
        expect(s.limits!.cpus, 2);
        expect(s.limits!.memoryMb, 3072);
      }
      expect(docker.runs.map((s) => s.labels['workpulse.role']).toSet(), {'runner', 'dind'});
    });

    test('cpus are capped at the host cores', () async {
      probe.cpus = 4;
      await sup.startup(v2(capacity: {'cpuPerJob': 6}));
      await sup.tick();
      expect(docker.runs.first.limits!.cpus, 4);
    });
  });

  test('status.json with capacity still parses in core (schemaVersion 1)', () async {
    probe.memoryMb = 7800;
    await sup.startup(v2(capacity: {'slotsMode': 'auto'}));
    await sup.tick();
    expect(sink.last['schemaVersion'], 1);
    final s = HostStatus.fromJson(jsonDecode(jsonEncode(sink.last)) as Map<String, Object?>);
    expect(s.capacity!.slotsMode, SlotsMode.auto);
    expect(s.capacity!.slotLimit, 1);
    expect(s.capability.diskFreeGb, 100);
    expect(s.load.diskFreeGb, 100);
  });
}
