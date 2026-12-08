import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:workpulse_runner_agent/workpulse_runner_agent.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('wp_agent_status'));
  tearDown(() => tmp.deleteSync(recursive: true));

  AgentStatus status() => AgentStatus(
    hostId: 'home',
    hostName: 'Home',
    agentVersion: agentVersion,
    appliedConfigVersion: 1,
    updatedAt: DateTime.utc(2026, 12, 8, 10, 0, 0, 123),
    startedAt: DateTime.utc(2026, 12, 8, 9),
    capability: HostCapability(cpus: 4, memoryMb: 1000, arch: 'x64', os: 'linux'),
    classes: const ['wp-ci'],
    load: HostLoad(load1: 0.5),
    slots: const {'wp-ci': 1},
    runners: const [],
    refusedRepos: const {},
    errors: const [],
  );

  test('FileStatusSink writes valid JSON atomically into a fresh directory', () async {
    final path = '${tmp.path}/nested/status.json';
    await FileStatusSink(path).write(status());
    final json = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
    expect(json['schemaVersion'], 1);
    expect(json['updatedAt'], '2026-12-08T10:00:00Z');
    expect(File('$path.tmp').existsSync(), isFalse);
  });

  test('ProcHostProbe reads load and memory', () {
    File('${tmp.path}/loadavg').writeAsStringSync('0.81 0.50 0.40 1/200 1234\n');
    File('${tmp.path}/meminfo').writeAsStringSync(
      'MemTotal:       32656384 kB\nMemFree:         1000000 kB\nMemAvailable:   19200000 kB\n',
    );
    final probe = ProcHostProbe(procRoot: tmp.path);
    expect(probe.capability().memoryMb, 31891);
    expect(probe.capability().cpus, greaterThan(0));
    final load = probe.load();
    expect(load.load1, 0.81);
    expect(load.memoryUsedPercent, 41.2);
    expect(load.cpuPercent, isNull);
  });

  test('ProcHostProbe tolerates a missing /proc', () {
    final probe = ProcHostProbe(procRoot: '${tmp.path}/nope');
    expect(probe.load().load1, isNull);
    expect(probe.capability().memoryMb, 0);
  });
}
