import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart' show SlotsMode;
import 'package:workpulse_runner_agent/workpulse_runner_agent.dart';

Map<String, Object?> base() => {
  'version': 1,
  'configVersion': 3,
  'hostId': 'home',
  'hostName': 'Home server',
  'runnerImage': 'workpulse-runner:22.04',
  'namePrefix': 'wp-home',
  'repos': [
    {
      'repo': 'alfinjiji/nestofar-be',
      'slots': {'wp-ci': 2, 'wp-deploy': 1},
    },
    {
      'repo': 'alfinjiji/nestofar-fe',
      'slots': {'wp-ci': 1},
    },
  ],
};

AgentConfig parse(Map<String, Object?> m) => AgentConfig.parse(jsonEncode(m));

Matcher throwsConfig(String fragment) =>
    throwsA(isA<ConfigException>().having((e) => e.toString(), 'message', contains(fragment)));

void main() {
  test('parses the sample config shipped in infra/runners', () {
    final c = AgentConfig.parse(File('../../infra/runners/config.example.json').readAsStringSync());
    expect(c.hostId, isNotEmpty);
    expect(c.slotSpecs, isNotEmpty);
  });

  test('parses a valid config', () {
    final c = parse(base());
    expect(c.configVersion, 3);
    expect(c.hostName, 'Home server');
    expect(c.runnerImage, 'workpulse-runner:22.04');
    expect(c.repos.map((r) => r.repo), ['alfinjiji/nestofar-be', 'alfinjiji/nestofar-fe']);
    expect(c.slotTotals, {'wp-ci': 3, 'wp-deploy': 1});
  });

  test('slot naming follows the contract', () {
    final specs = parse(base()).slotSpecs;
    expect(specs.map((s) => s.slotId), [
      'nestofar-be-wp-ci-1',
      'nestofar-be-wp-ci-2',
      'nestofar-be-wp-deploy-1',
      'nestofar-fe-wp-ci-1',
    ]);
    final s = specs.first;
    expect(s.runnerName, 'wp-home-nestofar-be-wp-ci-1');
    expect(s.runnerContainer, 'runner-nestofar-be-wp-ci-1');
    expect(s.dindContainer, 'dind-nestofar-be-wp-ci-1');
    expect(s.network, 'wp-net-nestofar-be-wp-ci-1');
    expect(s.effectiveLabels, ['self-hosted', 'linux', 'x64', 'workpulse', 'wp-ci']);
    expect(s.customLabels, 'workpulse,wp-ci');
  });

  test('defaults for optional fields', () {
    final m = base()
      ..remove('hostName')
      ..remove('runnerImage')
      ..remove('namePrefix');
    final c = parse(m);
    expect(c.hostName, 'home');
    expect(c.runnerImage, 'workpulse-runner:22.04');
    expect(c.namePrefix, 'wp-home');
  });

  test('schema 1 keeps fixed slots with no gate or limits; capacity keys there are ignored', () {
    final c = parse(base()..['capacity'] = {'slotsMode': 'auto'});
    expect(c.capacity, isNull);
    expect(c.slotSpecs, hasLength(4));
  });

  test('schema 2: capacity block parses, missing keys default, unknown keys ignored', () {
    final c = parse(
      base()
        ..['version'] = 2
        ..['capacity'] = {'slotsMode': 'auto', 'ramPerJobGb': 3, 'somethingNew': 1}
        ..['alsoUnknown'] = true,
    );
    expect(c.capacity!.slotsMode, SlotsMode.auto);
    expect(c.capacity!.ramPerJobGb, 3);
    expect(c.capacity!.cpuPerJob, 2);
    expect(c.capacity!.loadFactor, 0.8);

    final noBlock = parse(base()..['version'] = 2);
    expect(noBlock.capacity!.slotsMode, SlotsMode.fixed);
    expect(noBlock.capacity!.slots, isNull);

    final fixed = parse(
      base()
        ..['version'] = 2
        ..['capacity'] = {'slotsMode': 'fixed', 'slots': 2},
    );
    expect(fixed.capacity!.slotLimit(cores: 64, ramGb: 256), 2);
  });

  test('schema 2: bad capacity values are rejected with the key named', () {
    expect(
      () => parse(
        base()
          ..['version'] = 2
          ..['capacity'] = {'slotsMode': 'turbo'},
      ),
      throwsConfig('capacity.slotsMode'),
    );
    expect(
      () => parse(
        base()
          ..['version'] = 2
          ..['capacity'] = {'cpuPerJob': 0},
      ),
      throwsConfig('capacity.cpuPerJob'),
    );
    expect(
      () => parse(
        base()
          ..['version'] = 2
          ..['capacity'] = [],
      ),
      throwsConfig('"capacity" must be an object'),
    );
  });

  test('rejects other schema versions', () {
    expect(() => parse(base()..['version'] = 3), throwsConfig('unsupported schema "version": 3'));
    expect(() => parse(base()..remove('version')), throwsConfig('unsupported schema'));
    expect(() => parse(base()..['version'] = '1'), throwsConfig('unsupported schema'));
  });

  test('rejects bad class names', () {
    for (final bad in ['ci', 'wp-CI', 'wp_ci', 'wp-', 'self-hosted', 'wp-ci x']) {
      final m = base()
        ..['repos'] = [
          {
            'repo': 'a/b',
            'slots': {bad: 1},
          },
        ];
      expect(() => parse(m), throwsConfig('must match'), reason: bad);
    }
  });

  test('rejects bad slot counts, repos and ids', () {
    Map<String, Object?> withRepo(Object repo) => base()..['repos'] = [repo];
    expect(
      () => parse(
        withRepo({
          'repo': 'a/b',
          'slots': {'wp-ci': -1},
        }),
      ),
      throwsConfig('integer 0..'),
    );
    expect(
      () => parse(
        withRepo({
          'repo': 'a/b',
          'slots': {'wp-ci': 99},
        }),
      ),
      throwsConfig('integer 0..'),
    );
    expect(
      () => parse(
        withRepo({
          'repo': 'just-a-name',
          'slots': {'wp-ci': 1},
        }),
      ),
      throwsConfig('owner/name'),
    );
    expect(() => parse(base()..['hostId'] = 'Home Server'), throwsConfig('"hostId"'));
    expect(() => parse(base()..['configVersion'] = 'x'), throwsConfig('configVersion'));
    expect(() => parse(base()..['repos'] = 'x'), throwsConfig('"repos" must be a list'));
    expect(() => AgentConfig.parse('{nope'), throwsConfig('not valid JSON'));
  });

  test('rejects two repos with the same name (slot ids would collide)', () {
    final m = base()
      ..['repos'] = [
        {
          'repo': 'a/app',
          'slots': {'wp-ci': 1},
        },
        {
          'repo': 'b/app',
          'slots': {'wp-ci': 1},
        },
      ];
    expect(() => parse(m), throwsConfig('share the repo name'));
  });

  test('rejects runner names longer than GitHub allows', () {
    final m = base()..['namePrefix'] = 'a-very-long-prefix-that-goes-on-and-on-and-on';
    expect(() => parse(m), throwsConfig('longer than 64'));
  });
}
