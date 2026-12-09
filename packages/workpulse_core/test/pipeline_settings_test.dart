import 'dart:convert';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// Settings → Pipelines (#60): the editable settings, their validation and
/// the config.json they generate (snapshot).
const _host = RunnerHost(id: 'home', name: 'Home server', serverId: 'srv-home');
const _office = RunnerHost(id: 'office', name: 'Office', serverId: 'srv-office', labels: ['wp-ci']);

const _hostSettings = HostSettings(
  capacity: CapacityConfig(
    slotsMode: SlotsMode.fixed,
    slots: 3,
    cpuPerJob: 1.5,
    ramPerJobGb: 3,
    reserveCpu: 1,
    reserveRamGb: 2,
    loadFactor: 0.9,
    maxMemoryUsedPercent: 90,
    minDiskFreeGb: 20,
  ),
  reserved: {prodDeploy: 1},
);

const _queue = PipelineQueueSettings(
  priorityDispatch: true,
  order: [prodDeploy, ciMain, stagingDeploy, ciPr, otherClass],
  limits: {ciPr: 2},
  idleTimeoutSeconds: 300,
  monthlyMinutes: 3000,
  billingAccount: 'alfinjiji',
);

const _projects = [
  PipelineProject(
    projectId: 'be',
    repo: RepoRef('alfinjiji', 'nestofar-be'),
    enabled: true,
    maxParallel: 2,
    overflow: OverflowPolicy.afterWait(Duration(minutes: 15)),
    overflowMinutesReserve: 300,
  ),
  PipelineProject(
    projectId: 'fe',
    repo: RepoRef('alfinjiji', 'nestofar-fe'),
    enabled: true,
    hostMode: HostMode.labels,
    hostLabels: ['wp-ci'],
    overflow: OverflowPolicy.noHostOnline(Duration(minutes: 5)),
    overflowMinutesReserve: 500,
  ),
  PipelineProject(
    projectId: 'api',
    repo: RepoRef('alfinjiji', 'api'),
    enabled: true,
    hostMode: HostMode.pinned,
    pinnedHostIds: ['home'],
    overflowMinutesReserve: 500,
  ),
  // Pinned elsewhere, hosted only, off: not on this host.
  PipelineProject(
    projectId: 'other',
    repo: RepoRef('alfinjiji', 'other'),
    enabled: true,
    hostMode: HostMode.pinned,
    pinnedHostIds: ['office'],
  ),
  PipelineProject(
    projectId: 'site',
    repo: RepoRef('alfinjiji', 'site'),
    enabled: true,
    hostMode: HostMode.hostedOnly,
  ),
  PipelineProject(projectId: 'old', repo: RepoRef('alfinjiji', 'old')),
];

Map<String, Object?> _build({Map<String, Object?>? current}) => buildAgentConfig(
  current: current,
  hostId: 'home',
  hostName: 'Home server',
  configVersion: 7,
  draining: false,
  repos: [for (final (_, r) in reposForHost(_host, _projects)) r],
  overrides: agentConfigOverrides(host: _hostSettings, queue: _queue),
);

const _snapshot = '''
{
  "version": 2,
  "configVersion": 7,
  "hostId": "home",
  "hostName": "Home server",
  "runnerImage": "workpulse-runner:22.04",
  "namePrefix": "wp-home",
  "capacity": {
    "slotsMode": "fixed",
    "slots": 3,
    "cpuPerJob": 1.5,
    "ramPerJobGb": 3.0,
    "reserveCpu": 1.0,
    "reserveRamGb": 2.0,
    "loadFactor": 0.9,
    "maxMemoryUsedPercent": 90.0,
    "minDiskFreeGb": 20.0
  },
  "dispatch": "priority",
  "queue": {
    "order": [
      "prod-deploy",
      "ci-main",
      "staging-deploy",
      "ci-pr",
      "other"
    ],
    "limits": {
      "ci-pr": 2
    },
    "idleTimeoutSeconds": 300,
    "reserved": {
      "prod-deploy": 1
    }
  },
  "overflow": {
    "monthlyMinutes": 3000,
    "billingAccount": "alfinjiji"
  },
  "draining": false,
  "repos": [
    {
      "repo": "alfinjiji/nestofar-be",
      "slots": {
        "wp-ci": 2,
        "wp-deploy": 1
      },
      "maxParallel": 2,
      "overflow": {
        "mode": "wait",
        "waitMinutes": 15,
        "minutesReserve": 300
      }
    },
    {
      "repo": "alfinjiji/nestofar-fe",
      "slots": {
        "wp-ci": 1
      },
      "maxParallel": 1,
      "overflow": {
        "mode": "no-host-online",
        "waitMinutes": 5,
        "minutesReserve": 500
      }
    },
    {
      "repo": "alfinjiji/api",
      "slots": {
        "wp-ci": 1,
        "wp-deploy": 1
      },
      "maxParallel": 1,
      "overflow": {
        "mode": "off",
        "minutesReserve": 500
      }
    }
  ]
}
''';

void main() {
  group('generated config.json', () {
    test('snapshot: host settings, queue policy and each project that may run on the host', () {
      expect(encodeAgentConfig(_build()), _snapshot);
    });

    test('a hand-written config keeps its own keys where WorkPulse sets nothing', () {
      final c = buildAgentConfig(
        current: {
          'version': 2,
          'configVersion': 3,
          'hostId': 'home',
          'namePrefix': 'wp-h',
          'capacity': {'slotsMode': 'fixed'},
          'queue': {
            'reserved': {'staging-deploy': 2},
            'idleTimeoutSeconds': 60,
          },
          'repos': [
            {
              'repo': 'alfinjiji/nestofar-be',
              'slots': {'wp-ci': 1},
              'overflow': {'mode': 'off', 'image': 'ubuntu-24.04-arm'},
            },
          ],
        },
        hostId: 'home',
        hostName: 'Home server',
        configVersion: 4,
        draining: true,
        repos: [for (final (_, r) in reposForHost(_host, _projects.take(1).toList())) r],
        overrides: agentConfigOverrides(
          queue: _queue,
          currentQueue: {
            'reserved': {'staging-deploy': 2},
            'idleTimeoutSeconds': 60,
          },
        ),
      );
      expect(c['namePrefix'], 'wp-h');
      expect(c['capacity'], {'slotsMode': 'fixed'}); // no host settings: kept
      expect(c['queue'], {
        'reserved': {'staging-deploy': 2},
        'idleTimeoutSeconds': 300,
        'order': _queue.order,
        'limits': {ciPr: 2},
      });
      expect(c['draining'], isTrue);
      final repo = (c['repos']! as List).single as Map<String, Object?>;
      expect(repo['overflow'], {
        'mode': 'wait',
        'image': 'ubuntu-24.04-arm',
        'waitMinutes': 15,
        'minutesReserve': 300,
      });
    });

    test('settings make a schema 1 file schema 2; nothing set keeps it 1', () {
      final v1 = {'version': 1, 'configVersion': 1, 'hostId': 'home', 'repos': <Object?>[]};
      Map<String, Object?> build(Map<String, Object?> overrides) => buildAgentConfig(
        current: v1,
        hostId: 'home',
        hostName: 'Home',
        configVersion: 2,
        draining: false,
        repos: const [],
        overrides: overrides,
      );
      expect(build(const {})['version'], 1);
      expect(build(agentConfigOverrides(host: _hostSettings))['version'], 2);
      expect(agentConfigOverrides(), isEmpty);
    });

    test('hostsServing: pool, labels and pins', () {
      const hosts = [_host, _office];
      expect(hostsServing(_projects[0], hosts), {'home', 'office'});
      expect(hostsServing(_projects[1], hosts), {'home', 'office'});
      expect(hostsServing(_projects[2], hosts), {'home'});
      expect(hostsServing(_projects[3], hosts), {'office'});
      expect(hostsServing(_projects[4], hosts), isEmpty);
      expect(hostsServing(_projects[5], hosts), isEmpty);
    });
  });

  group('storage', () {
    test('HostSettings and PipelineQueueSettings round-trip through JSON', () {
      final h = HostSettings.fromJson(jsonDecode(jsonEncode(_hostSettings.toJson())) as Map<String, Object?>);
      expect(h, _hostSettings);
      final q = PipelineQueueSettings.fromJson(
        jsonDecode(jsonEncode(_queue.toJson())) as Map<String, Object?>,
      );
      expect(q, _queue);
    });

    test('unreadable values fall back to the defaults', () {
      final h = HostSettings.fromJson({
        'capacity': {'cpuPerJob': -1},
        'reserved': {'nope': 2, ciMain: -1, prodDeploy: 1},
      });
      expect(h.capacity.toJson(), const HostSettings().capacity.toJson());
      expect(h.reserved, {prodDeploy: 1});
      final q = PipelineQueueSettings.fromJson({
        'order': ['ci-pr', 'bogus', 'ci-pr'],
        'limits': {'bogus': 1, ciMain: 3},
      });
      expect(q.order, [ciPr, prodDeploy, stagingDeploy, ciMain, otherClass]);
      expect(q.limits, {ciMain: 3});
      expect(q.billingAccount, isNull);
    });

    test('PipelineProject keeps labels mode and the minutes reserve', () {
      final p = PipelineProject.fromJson(_projects[1].toJson());
      expect(p.hostMode, HostMode.labels);
      expect(p.overflowMinutesReserve, 500);
      expect(p.overflow, _projects[1].overflow);
      expect(PipelineProject.fromJson(_projects[5].toJson()).overflowMinutesReserve, isNull);
    });
  });

  group('validation', () {
    test('host: budgets > 0, thresholds in range, reserved slots within the slots', () {
      expect(validateHostSettings(_hostSettings, labels: const ['wp-ci']), isEmpty);
      final bad = HostSettings(
        capacity: const CapacityConfig(
          slotsMode: SlotsMode.fixed,
          slots: 2,
          cpuPerJob: 0,
          ramPerJobGb: -1,
          reserveCpu: -1,
          reserveRamGb: -1,
          loadFactor: 0,
          maxMemoryUsedPercent: 120,
          minDiskFreeGb: -5,
        ),
        reserved: const {prodDeploy: 2, stagingDeploy: 1},
      );
      expect(validateHostSettings(bad, labels: const []).keys.toSet(), {
        'cpuPerJob',
        'ramPerJobGb',
        'reserveCpu',
        'reserveRamGb',
        'loadFactor',
        'maxMemoryUsedPercent',
        'minDiskFreeGb',
        'reserved',
        'labels',
      });
      const fixed0 = HostSettings(capacity: CapacityConfig(slotsMode: SlotsMode.fixed));
      expect(validateHostSettings(fixed0, labels: const ['wp-ci']).keys, ['slots']);
      // Auto: 8 cores, 32 GB → 3 slots with the defaults; reserving 4 is too many.
      const auto = HostSettings(reserved: {prodDeploy: 4});
      expect(
        validateHostSettings(auto, labels: const ['wp-ci'], cores: 8, ramGb: 32)['reserved'],
        contains('(3)'),
      );
      expect(validateHostSettings(auto, labels: const ['wp-ci']), isEmpty); // never probed: unknown
      expect(
        validateHostSettings(_hostSettings, labels: const ['wp-ci'], cores: 1)['cpuPerJob'],
        contains('1 cores'),
      );
      expect(validateHostSettings(_hostSettings, labels: const ['ci'])['labels'], isNotNull);
    });

    test('queue: limits >= 1, idle >= 10 s, billing account a user name', () {
      expect(validateQueueSettings(_queue), isEmpty);
      final bad = _queue.copyWith(
        order: const [ciPr],
        limits: const {ciPr: 0},
        idleTimeoutSeconds: 5,
        monthlyMinutes: -1,
        billingAccount: () => 'not a user',
      );
      expect(validateQueueSettings(bad).keys.toSet(), {
        'order',
        'limits',
        'idleTimeoutSeconds',
        'monthlyMinutes',
        'billingAccount',
      });
    });

    test('project: a pinned project needs an enabled host; parallel and overflow in range', () {
      const hosts = [_host, RunnerHost(id: 'off', name: 'Off', enabled: false)];
      expect(validatePipelineProject(_projects[2], hosts), isEmpty);
      final onDisabled = _projects[2].copyWith(pinnedHostIds: const ['off']);
      expect(validatePipelineProject(onDisabled, hosts).keys, ['pinnedHostIds']);
      final bad = _projects[1].copyWith(
        maxParallel: 0,
        hostLabels: const [],
        overflow: const OverflowPolicy.afterWait(Duration(minutes: 2000)),
        overflowMinutesReserve: () => -1,
        provider: CiProviderKind.unknown,
      );
      expect(validatePipelineProject(bad, hosts).keys.toSet(), {
        'maxParallel',
        'hostLabels',
        'waitMinutes',
        'minutesReserve',
        'provider',
      });
    });
  });
}
