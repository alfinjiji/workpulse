import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/usage/data/system_monitor.dart';

void main() {
  const meminfo = 'MemTotal: 16000000 kB\nMemFree: 1000000 kB\nMemAvailable: 6000000 kB\n';
  String df(String mount) =>
      'Filesystem 1-blocks Used Available Capacity Mounted on\n/dev/x 1000 600 300 67% $mount\n';

  test('RAM from meminfo, disk of the Docker data root, Docker shares', () async {
    final asked = <String>[];
    var diskReads = 0;
    var now = DateTime(2026, 12, 1, 10);
    final m = ProcSystemMonitor(
      readMeminfo: () async => meminfo,
      runDf: (path) async {
        asked.add(path);
        return df('/data');
      },
      dockerRoot: () async => '/data/docker',
      dockerMemory: () async => 2000 * 1024 * 1024,
      dockerDisk: () async {
        diskReads++;
        return 250;
      },
      clock: () => now,
    );
    final s = (await m.sample())!;
    expect(s.memTotal, 16000000 * 1024);
    expect(s.memUsed, 10000000 * 1024);
    expect(s.memDocker, 2000 * 1024 * 1024);
    expect(s.diskTotal, 900); // used + available, like df's Use%
    expect(s.diskUsed, 600);
    expect(s.diskDocker, 250);
    expect(s.diskMount, '/data');
    expect(asked, ['/data/docker']);

    // Docker's disk is re-read once a minute, not every 5 s.
    now = now.add(const Duration(seconds: 5));
    await m.sample();
    expect(diskReads, 1);
    now = now.add(const Duration(minutes: 1));
    await m.sample();
    expect(diskReads, 2);
  });

  test('without Docker: / and no Docker share; Docker errors are ignored', () async {
    final m = ProcSystemMonitor(
      readMeminfo: () async => meminfo,
      runDf: (path) async => df(path),
      dockerMemory: () async => throw StateError('no socket'),
    );
    final s = (await m.sample())!;
    expect(s.diskMount, '/');
    expect(s.memDocker, 0);
    expect(s.diskDocker, 0);
  });

  test('no /proc/meminfo, no sample', () async {
    final m = ProcSystemMonitor(readMeminfo: () async => throw StateError('no /proc'));
    expect(await m.sample(), isNull);
  });
}
