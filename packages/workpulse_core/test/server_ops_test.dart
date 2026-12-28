import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

const _probe = '''
##stat
cpu  1000 0 500 8000 500 0 0 0 0 0
##mem
MemTotal:        8000000 kB
MemAvailable:    2000000 kB
Buffers:          100000 kB
Cached:          1000000 kB
SwapTotal:       2000000 kB
SwapFree:        1000000 kB
##load
1.50 1.20 0.90 2/300 12345
##uptime
200000.55 700000.10
##cpus
4
##df
/dev/sda1 82000000 60000000 22000000 74% /
##os
Ubuntu 24.04.1 LTS
6.8.0-49-generic
##sudo
yes
##journal
1.2G
##docker
a1b2c3\tapi\t12.50%\t1.5GiB / 7.6GiB\t19.70%
d4e5f6\tpostgres\t3.10%\t900MiB / 7.6GiB\t11.50%
x\tbad name; rm -rf /\t1%\t1MiB / 1GiB\t1%
##stopped
3
##dockerdf
Images\t6GB\t2GB (33%)
Local Volumes\t4GB\t1GB (25%)
Build Cache\t1GB\t1GB
''';

void main() {
  final at = DateTime.utc(2026, 12, 28);

  test('parses the probe', () {
    final s = parseServerStats(_probe, at: at);
    expect(s.cpus, 4);
    expect(s.memTotal, 8000000 * 1024);
    expect(s.memPercent, closeTo(75, .01));
    expect(s.swapUsed, 1000000 * 1024);
    expect(s.load1, 1.5);
    expect(s.loadPerCore, closeTo(.375, .001));
    expect(s.uptime, const Duration(seconds: 200000));
    expect(s.diskTotal, 82000000 * 1024);
    expect(s.diskPercent, closeTo(73.17, .01));
    expect(s.os, 'Ubuntu 24.04.1 LTS');
    expect(s.kernel, '6.8.0-49-generic');
    expect(s.sudo, SudoAccess.passwordless);
    expect(s.journalBytes, 1200000000);
    expect(s.hasDocker, isTrue);
    expect(s.containers.map((c) => c.name), ['api', 'postgres'], reason: 'invalid names are dropped');
    expect(s.containers.first.memBytes, (1.5 * 1024 * 1024 * 1024).round());
    expect(s.stoppedContainers, 3);
    expect(s.dockerReclaimable, 3000000000, reason: 'volumes are never offered');
    expect(s.cpuTimes!.idle, 8500);
    expect(s.cpuTimes!.total, 10000);
  });

  test('tolerates garbage and missing sections', () {
    final s = parseServerStats('nonsense\n##mem\nnot a line\n##load\n', at: at);
    expect(s.memTotal, 0);
    expect(s.load1, isNull);
    expect(s.hasDocker, isFalse);
    expect(healthOf(s), ServerHealthLevel.ok);
    // Huge output is cut before parsing.
    expect(() => parseServerStats('x' * (kMaxServerOutput * 3), at: at), returnsNormally);
  });

  test('cpuPercentBetween', () {
    const a = ServerCpuTicks(idle: 800, total: 1000);
    const b = ServerCpuTicks(idle: 1100, total: 2000);
    expect(cpuPercentBetween(a, b), closeTo(70, .01));
    expect(cpuPercentBetween(null, b), isNull);
    expect(cpuPercentBetween(b, a), isNull, reason: 'counter reset');
  });

  test('parseSize', () {
    expect(parseSize('1.5GiB'), (1.5 * 1024 * 1024 * 1024).round());
    expect(parseSize('800MB'), 800000000);
    expect(parseSize('12kB'), 12000);
    expect(parseSize('0B'), 0);
    expect(parseSize('2G'), 2000000000);
    expect(parseSize('junk'), isNull);
  });

  test('health levels', () {
    final ok = sampleStats(at: at);
    expect(healthOf(ok), ServerHealthLevel.ok);
    final full = ServerStats(at: at, diskTotal: 100, diskAvailable: 5, memTotal: 100, memAvailable: 15);
    final issues = healthIssues(full);
    expect(issues.first.level, ServerHealthLevel.critical);
    expect(issues.map((i) => i.message), containsAll(['Disk 95% full', 'Memory 85% used']));
  });

  group('maintenance commands', () {
    test('are fixed and never touch volumes', () {
      final cleanup = maintenanceCommand(const MaintenanceAction(MaintenanceKind.dockerCleanup));
      expect(cleanup, isNot(contains('volume')));
      expect(cleanup, isNot(contains(' -a')));
      for (final k in MaintenanceKind.values.where((k) => k.needsSudo)) {
        final c = maintenanceCommand(MaintenanceAction(k));
        expect(c, contains('sudo -n'), reason: '$k never prompts for a password');
        expect(c, isNot(matches(RegExp(r'sudo (?!-n)'))));
      }
    });

    test('restart quotes a valid container name and refuses anything else', () {
      expect(
        maintenanceCommand(
          const MaintenanceAction(MaintenanceKind.restartContainer, container: 'api_1.web-2'),
        ),
        endsWith(r"$D restart 'api_1.web-2'"),
      );
      for (final bad in ["x'; rm -rf / #", r'$(id)', '-rf', 'a b', '', 'a`id`', 'a' * 200]) {
        expect(
          () => maintenanceCommand(MaintenanceAction(MaintenanceKind.restartContainer, container: bad)),
          throwsArgumentError,
          reason: bad,
        );
      }
    });
  });

  group('MaintenanceResult', () {
    test('reads reclaimed space and memory freed', () {
      final r = MaintenanceResult.of(
        exitCode: 0,
        output: 'Total reclaimed space: 1.2GB\nTotal reclaimed space: 300MB\n',
      );
      expect(r.dockerReclaimed, 1500000000);
      final m = MaintenanceResult.of(exitCode: 0, output: 'MemAvailable: 1000 kB\nMemAvailable: 3000 kB');
      expect(m.memAvailableDelta, (1000 * 1024, 3000 * 1024));
    });

    test('explains a sudo password prompt and bounds output', () {
      final r = MaintenanceResult.of(exitCode: 1, output: 'sudo: a password is required');
      expect(r.failureHint, contains('passwordless sudo'));
      expect(MaintenanceResult.of(exitCode: 0, output: 'x' * 10000).output.length, 4000);
    });
  });

  test('FakeServerOps refuses an invalid container like the real command', () async {
    final ops = FakeServerOps();
    final server = Seed.servers().first;
    expect(
      () => ops.run(server, const MaintenanceAction(MaintenanceKind.restartContainer, container: 'a;b')),
      throwsArgumentError,
    );
    expect((await ops.run(server, const MaintenanceAction(MaintenanceKind.dockerCleanup))).isOk, isTrue);
    expect(ops.ran.single.$2.kind, MaintenanceKind.dockerCleanup);
  });
}
