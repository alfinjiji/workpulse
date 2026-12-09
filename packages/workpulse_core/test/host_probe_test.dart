import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

const _meminfo = '''
MemTotal:       32654812 kB
MemFree:         1234567 kB
MemAvailable:   20000000 kB
''';

const _df = '''
Filesystem        1-blocks         Used    Available Capacity Mounted on
/dev/nvme0n1p2 502468108288 300000000000 196000000000      61% /
''';

String _system({String nproc = '8', String df = _df, String dfSection = 'df'}) =>
    '''
@@wp:agent
@@wp:nproc
$nproc
@@wp:meminfo
$_meminfo
@@wp:loadavg
0.42 0.30 0.20 1/300 4242
@@wp:arch
x86_64
@@wp:os
Linux
@@wp:dfpath
/var/lib/docker
@@wp:$dfSection
$df
''';

Map<String, Object?> _status({String updatedAt = '2026-12-09T10:00:00Z'}) => {
  'schemaVersion': 1,
  'hostId': 'home',
  'hostName': 'Home server',
  'agentVersion': '0.3.0',
  'updatedAt': updatedAt,
  'capability': {
    'cpus': 8,
    'memoryMb': 31890,
    'classes': ['wp-ci', 'wp-deploy'],
  },
  'load': {'load1': 1.5, 'memoryUsedPercent': 40},
  'slots': {'wp-ci': 2, 'wp-deploy': 1},
};

void main() {
  group('splitSections', () {
    test('splits on @@wp: markers and drops text before the first', () {
      expect(splitSections('motd\n@@wp:a\n1\n2\n@@wp:b\n@@wp:c\n x \n'), {'a': '1\n2', 'b': '', 'c': 'x'});
    });
  });

  group('parseHostProbe', () {
    test('without the agent: nproc, meminfo, df and default autoSlots', () {
      final p = parseHostProbe(_system());
      expect(p.source, ProbeSource.system);
      expect(p.agentInstalled, isFalse);
      expect(p.cpus, 8);
      expect(p.memoryMb, 31889);
      expect(p.arch, 'x86_64');
      expect(p.os, 'linux');
      expect(p.load1, 0.42);
      expect(p.diskTotalGb, 468);
      expect(p.diskFreeGb, 182.5);
      expect(p.diskPath, '/var/lib/docker');
      // min((8 - 1) / 2, (31.1 - 2) / 4) = 3.5 → 3.
      expect(p.suggestedSlots, 3);
      expect(p.suggestedSlots, autoSlots(cores: 8, ramGb: 31889 / 1024));
      expect(p.note, isNull);
    });

    test('df in 1K blocks (busybox) and a missing df', () {
      const dfk = '''
Filesystem     1024-blocks      Used Available Capacity Mounted on
/dev/sda1        104857600  52428800  52428800      50% /home
''';
      final p = parseHostProbe(_system(df: dfk, dfSection: 'dfk'));
      expect(p.diskTotalGb, 100);
      expect(p.diskFreeGb, 50);
      final none = parseHostProbe(_system(df: '', dfSection: 'nothing'));
      expect(none.diskFreeGb, isNull);
      expect(none.note, contains('df'));
    });

    test("the agent's --probe report wins", () {
      final report = {
        'cpus': 12,
        'memoryMb': 64000,
        'memoryGb': 62.5,
        'arch': 'x64',
        'os': 'linux',
        'disk': {'dockerRootDir': '/var/lib/docker', 'totalGb': 900.0, 'freeGb': 512.3},
        'load': {'load1': 0.7},
        'capacity': {'autoSlots': 5, 'slotLimit': 4},
      };
      final out = _system().replaceFirst(
        '@@wp:agent\n',
        '@@wp:agent\n${const JsonEncoder.withIndent('  ').convert(report)}\n',
      );
      final p = parseHostProbe(out);
      expect(p.source, ProbeSource.agent);
      expect(p.cpus, 12);
      expect(p.memoryMb, 64000);
      expect(p.diskFreeGb, 512.3);
      expect(p.suggestedSlots, 5);
      expect(p.slotLimit, 4);
      expect(RunnerHostProbe.fromJson(p.toJson()).toJson(), p.toJson());
    });

    test('a broken agent report falls back to the kernel', () {
      final out = _system().replaceFirst('@@wp:agent\n', '@@wp:agent\n{"cpus": \n');
      expect(parseHostProbe(out).source, ProbeSource.system);
    });

    test('no CPU count is an error', () {
      expect(() => parseHostProbe(_system(nproc: '')), throwsFormatException);
      expect(() => parseHostProbe('bash: nproc: not found'), throwsFormatException);
    });
  });

  group('parseHostStatusRead', () {
    String read({String agent = '', String? status}) =>
        '@@wp:agent\n$agent\n@@wp:status\n${status ?? '@@wp:nostatus'}\n';

    test('status.json with the agent container running', () {
      final r = parseHostStatusRead(read(agent: 'docker-ok\nabc123', status: jsonEncode(_status())));
      expect(r.error, isNull);
      expect(r.agentRunning, isTrue);
      expect(r.status!.hostId, 'home');
      expect(r.status!.agentVersion, '0.3.0');
      expect(r.status!.slots, {'wp-ci': 2, 'wp-deploy': 1});
    });

    test('agent container stopped; Docker not usable means unknown', () {
      expect(
        parseHostStatusRead(read(agent: 'docker-ok', status: jsonEncode(_status()))).agentRunning,
        isFalse,
      );
      expect(parseHostStatusRead(read(status: jsonEncode(_status()))).agentRunning, isNull);
    });

    test('no status.json, or a broken one', () {
      final none = parseHostStatusRead(read());
      expect(none.status, isNull);
      expect(none.error, contains('not installed'));
      final bad = parseHostStatusRead(read(status: '{"hostId": "x"}'));
      expect(bad.status, isNull);
      expect(bad.error, contains('updatedAt'));
    });
  });

  group('scripts (run with the local sh)', () {
    test('shScript quotes single quotes', () async {
      final r = await Process.run('sh', ['-c', shScript("echo 'it''s' \"ok\"")]);
      expect((r.stdout as String).trim(), 'its ok');
    });

    test('the probe script reads this machine', () async {
      final r = await Process.run('sh', ['-c', shScript(hostProbeScript)]);
      final p = parseHostProbe(r.stdout as String);
      expect(p.cpus, greaterThan(0));
      expect(p.memoryMb, greaterThan(0));
      expect(p.suggestedSlots, greaterThanOrEqualTo(1));
    });

    test('the status script reads ~/.local/state/workpulse-agent/status.json', () async {
      final home = await Directory.systemTemp.createTemp('wp-home');
      addTearDown(() => home.delete(recursive: true));
      final env = {'HOME': home.path, 'PATH': Platform.environment['PATH'] ?? '/usr/bin:/bin'};
      var r = await Process.run('sh', ['-c', shScript(hostStatusScript)], environment: env);
      expect(parseHostStatusRead(r.stdout as String).error, contains('not installed'));

      final f = File('${home.path}/$kAgentStatusPath')..createSync(recursive: true);
      f.writeAsStringSync(jsonEncode(_status()));
      r = await Process.run('sh', ['-c', shScript(hostStatusScript)], environment: env);
      expect(parseHostStatusRead(r.stdout as String).status?.hostName, 'Home server');
    });
  });
}
