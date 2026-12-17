import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

// Fixtures follow the kernel's documented formats (Documentation/filesystems/
// proc.rst, ABI/testing/sysfs-class-power, sysfs-class-powercap) and were
// shaped after real machines: a ThinkPad (energy_*, two batteries), a Dell
// (charge_*), an AMD desktop (no battery) and a VM (no cpufreq).

const _procStat1 = '''
cpu  1000 50 300 8000 100 10 20 0 0 0
cpu0 500 25 150 4000 50 5 10 0 0 0
cpu1 500 25 150 4000 50 5 10 0 0 0
intr 12345
ctxt 6789
btime 1700000000
''';

const _procStat2 = '''
cpu  1300 50 400 8400 200 10 20 0 0 0
cpu0 700 25 200 4100 100 5 10 0 0 0
cpu1 600 25 200 4300 100 5 10 0 0 0
intr 12400
''';

const _thinkpadBat0 = '''
POWER_SUPPLY_NAME=BAT0
POWER_SUPPLY_TYPE=Battery
POWER_SUPPLY_STATUS=Discharging
POWER_SUPPLY_PRESENT=1
POWER_SUPPLY_TECHNOLOGY=Li-poly
POWER_SUPPLY_CYCLE_COUNT=312
POWER_SUPPLY_VOLTAGE_MIN_DESIGN=11580000
POWER_SUPPLY_VOLTAGE_NOW=12100000
POWER_SUPPLY_POWER_NOW=9800000
POWER_SUPPLY_ENERGY_FULL_DESIGN=57000000
POWER_SUPPLY_ENERGY_FULL=52100000
POWER_SUPPLY_ENERGY_NOW=40600000
POWER_SUPPLY_CAPACITY=78
POWER_SUPPLY_CAPACITY_LEVEL=Normal
POWER_SUPPLY_MODEL_NAME=5B10W13930
POWER_SUPPLY_MANUFACTURER=SMP
''';

const _thinkpadBat1 = '''
POWER_SUPPLY_NAME=BAT1
POWER_SUPPLY_TYPE=Battery
POWER_SUPPLY_STATUS=Discharging
POWER_SUPPLY_PRESENT=1
POWER_SUPPLY_POWER_NOW=4400000
POWER_SUPPLY_ENERGY_FULL_DESIGN=23200000
POWER_SUPPLY_ENERGY_FULL=20000000
POWER_SUPPLY_ENERGY_NOW=10000000
POWER_SUPPLY_CAPACITY=50
''';

const _dellCharge = '''
POWER_SUPPLY_NAME=BAT0
POWER_SUPPLY_TYPE=Battery
POWER_SUPPLY_STATUS=Charging
POWER_SUPPLY_PRESENT=1
POWER_SUPPLY_VOLTAGE_MIN_DESIGN=11400000
POWER_SUPPLY_VOLTAGE_NOW=12600000
POWER_SUPPLY_CURRENT_NOW=2000000
POWER_SUPPLY_CHARGE_FULL_DESIGN=5000000
POWER_SUPPLY_CHARGE_FULL=4000000
POWER_SUPPLY_CHARGE_NOW=2000000
POWER_SUPPLY_CAPACITY=50
''';

const _mains = 'POWER_SUPPLY_NAME=AC\nPOWER_SUPPLY_TYPE=Mains\nPOWER_SUPPLY_ONLINE=1\n';
const _mouse =
    'POWER_SUPPLY_NAME=hidpp_battery_0\nPOWER_SUPPLY_TYPE=Battery\nPOWER_SUPPLY_SCOPE=Device\nPOWER_SUPPLY_CAPACITY=40\n';

const _mounts = r'''
sysfs /sys sysfs rw,nosuid,nodev,noexec,relatime 0 0
proc /proc proc rw,nosuid,nodev,noexec,relatime 0 0
/dev/nvme0n1p2 / ext4 rw,relatime 0 0
tmpfs /run tmpfs rw,nosuid,nodev,size=1631812k,mode=755 0 0
/dev/nvme0n1p3 /home ext4 rw,relatime 0 0
/dev/loop3 /snap/core22/1380 squashfs ro,nodev,relatime 0 0
/dev/nvme0n1p1 /boot/efi vfat rw,relatime 0 0
/dev/sda1 /media/dev/My\040Backup exfat rw,nosuid,nodev,relatime 0 0
overlay /var/lib/docker/overlay2/abc/merged overlay rw 0 0
/dev/nvme1n1 /data btrfs rw,subvol=/@data 0 0
/dev/nvme1n1 /data/snapshots btrfs rw,subvol=/@snap 0 0
server:/export /mnt/nfs nfs4 rw 0 0
''';

void main() {
  group('CPU', () {
    test('/proc/stat → machine and per-core loads', () {
      final a = parseProcStat(_procStat1)!, b = parseProcStat(_procStat2)!;
      expect(a.cores, hasLength(2));
      final load = cpuLoad(a.total, b.total)!;
      // delta total = 900, idle+iowait delta = 400+100 = 500.
      expect(load.total, closeTo(400 / 900, 1e-9));
      expect(load.user, closeTo(300 / 900, 1e-9));
      expect(load.system, closeTo(100 / 900, 1e-9));
      expect(load.iowait, closeTo(100 / 900, 1e-9));
      final cores = coreLoads(a, b);
      expect(cores[0], closeTo(1 - 150 / 400, 1e-9));
      expect(cores[1], closeTo(1 - 350 / 500, 1e-9));
    });

    test('no delta or garbage → null', () {
      final a = parseProcStat(_procStat1)!;
      expect(cpuLoad(a.total, a.total), isNull);
      expect(parseProcStat('intr 1\n'), isNull);
    });

    test('pid stat with spaces and parentheses in the name', () {
      const line =
          '4242 (Web Content (x)) S 1 4242 4242 0 -1 4194560 100 0 0 0 250 50 0 0 20 0 30 0 500 900000000 12000 1 2';
      final s = parsePidStat(line)!;
      expect(s.pid, 4242);
      expect(s.comm, 'Web Content (x)');
      expect(s.ticks, 300);
      expect(s.rssPages, 12000);
      expect(parsePidStat('garbage'), isNull);
    });

    test('process CPU share across cores; new processes skipped', () {
      final out = processCpuPercent({1: 100, 2: 50}, {1: 150, 2: 50, 3: 999}, elapsedTicks: 100, cores: 4);
      expect(out[1], closeTo(12.5, 1e-9));
      expect(out[2], 0);
      expect(out.containsKey(3), isFalse);
    });

    test('container id from cgroup v1 and v2', () {
      final id = 'a' * 64;
      expect(containerIdFromCgroup('0::/system.slice/docker-$id.scope\n'), id);
      expect(containerIdFromCgroup('12:memory:/docker/$id\n'), id);
      expect(containerIdFromCgroup('0::/user.slice/user-1000.slice/session-2.scope\n'), isNull);
    });

    test('temperature: package sensor, else hottest CPU sensor, else zones', () {
      expect(
        pickCpuTemp({
          'coretemp': [('Core 0', 55), ('Package id 0', 61)],
          'nvme': [('Composite', 40)],
        }),
        61,
      );
      expect(
        pickCpuTemp({
          'k10temp': [('Tccd1', 70), ('Tctl', 64)],
        }),
        64,
      );
      expect(
        pickCpuTemp({
          'coretemp': [('Core 0', 55), ('Core 1', 58)],
        }),
        58,
      );
      expect(pickCpuTemp({}, fallback: [-273, 47, 52]), 52);
      expect(pickCpuTemp({}), isNull);
    });

    test('uptime', () {
      expect(parseUptime('3500.12 13000.40\n'), const Duration(seconds: 3500, milliseconds: 120));
      expect(parseUptime('x'), isNull);
    });

    test('group processes by app and by Docker project', () {
      const ps = [
        ProcessUsage(pid: 1, name: 'chrome', cpuPercent: 3, rssBytes: 10),
        ProcessUsage(pid: 2, name: 'chrome', cpuPercent: 2, rssBytes: 5),
        ProcessUsage(pid: 3, name: 'node', cpuPercent: 4, rssBytes: 7, project: 'acme'),
        ProcessUsage(pid: 4, name: 'postgres', cpuPercent: 2, rssBytes: 7, project: 'acme'),
      ];
      final byApp = groupProcesses(ps, ProcessGrouping.app);
      expect(byApp.first.label, 'chrome');
      expect(byApp.first.count, 2);
      final byProject = groupProcesses(ps, ProcessGrouping.project);
      expect(byProject.first.label, 'acme · Docker');
      expect(byProject.first.cpuPercent, 6);
      expect(byProject.first.count, 2);
      expect(groupProcesses(ps, ProcessGrouping.none), hasLength(4));
    });
  });

  group('Battery and power', () {
    test('ThinkPad, energy in µWh', () {
      final b = batteryFromUevent('BAT0', parseUevent(_thinkpadBat0))!;
      expect(b.percent, 78);
      expect(b.status, BatteryStatus.discharging);
      expect(b.energyNowWh, closeTo(40.6, 1e-9));
      expect(b.healthPercent, closeTo(52.1 / 57 * 100, 1e-9));
      expect(b.powerW, closeTo(9.8, 1e-9));
      expect(b.cycles, 312);
      expect(b.model, '5B10W13930');
      expect(b.technology, 'Li-poly');
    });

    test('Dell, charge in µAh turned into Wh with the design voltage', () {
      final b = batteryFromUevent('BAT0', parseUevent(_dellCharge))!;
      expect(b.energyFullWh, closeTo(4 * 11.4, 1e-9));
      expect(b.energyDesignWh, closeTo(5 * 11.4, 1e-9));
      expect(b.healthPercent, closeTo(80, 1e-9));
      expect(b.powerW, closeTo(2 * 12.6, 1e-9));
      expect(b.status, BatteryStatus.charging);
    });

    test('two batteries combine by energy; mains and peripherals are not batteries', () {
      final info = batteryFromSupplies({
        'BAT1': parseUevent(_thinkpadBat1),
        'AC': parseUevent(_mains),
        'BAT0': parseUevent(_thinkpadBat0),
        'hidpp_battery_0': parseUevent(_mouse),
      })!;
      expect(info.cells.map((c) => c.name), ['BAT0', 'BAT1']);
      expect(info.percent, ((40.6 + 10) / (52.1 + 20) * 100).round());
      expect(info.powerW, closeTo(14.2, 1e-9));
      expect(info.healthPercent, closeTo(72.1 / 80.2 * 100, 1e-9));
      expect(info.timeLeft, Duration(seconds: (50.6 / 14.2 * 3600).round()));
      expect(isMainsOnline(parseUevent(_mains)), isTrue);
    });

    test('no battery → null; no design capacity → no health', () {
      expect(batteryFromSupplies({'AC': parseUevent(_mains)}), isNull);
      final b = batteryFromUevent(
        'BAT0',
        parseUevent('POWER_SUPPLY_TYPE=Battery\nPOWER_SUPPLY_CAPACITY=90\nPOWER_SUPPLY_STATUS=Full\n'),
      )!;
      expect(b.healthPercent, isNull);
      expect(BatteryInfo([b]).timeLeft, isNull);
      expect(BatteryInfo([b]).status, BatteryStatus.full);
    });

    test('RAPL watts, with counter wrap-around', () {
      final t0 = DateTime(2026, 1, 1, 10), t1 = t0.add(const Duration(seconds: 2));
      expect(raplWatts(prevUj: 1000000, prevAt: t0, curUj: 13000000, curAt: t1), closeTo(6, 1e-9));
      expect(
        raplWatts(prevUj: 262143000000, prevAt: t0, curUj: 11328, curAt: t1, maxRangeUj: 262143328850),
        closeTo((262143328850 - 262143000000 + 11328) / 1e6 / 2, 1e-9),
      );
      expect(raplWatts(prevUj: 5, prevAt: t0, curUj: 1, curAt: t1), isNull);
      expect(raplWatts(prevUj: 1, prevAt: t1, curUj: 5, curAt: t1), isNull);
    });

    test('power source: battery while discharging, else RAPL, else why not', () {
      final onBattery = batteryFromSupplies({'BAT0': parseUevent(_thinkpadBat0)});
      final p = pickPower(battery: onBattery, raplW: 6);
      expect(p.source, PowerSource.battery);
      expect(p.watts, closeTo(9.8, 1e-9));
      expect(p.cpuWatts, 6);
      final charging = batteryFromSupplies({'BAT0': parseUevent(_dellCharge)});
      expect(pickPower(battery: charging, raplW: 7).source, PowerSource.rapl);
      expect(pickPower(battery: charging).unavailable, PowerUnavailable.onAc);
      expect(pickPower().unavailable, PowerUnavailable.noSensor);
      expect(pickPower(raplExists: true).unavailable, PowerUnavailable.raplLocked);
    });

    test('energy meter integrates and skips gaps', () {
      final m = EnergyMeter();
      final t = DateTime(2026, 1, 1, 10);
      m.add(10, t);
      m.add(20, t.add(const Duration(minutes: 1)));
      expect(m.wattHours, closeTo(15 / 60, 1e-9));
      m.add(20, t.add(const Duration(minutes: 30))); // slept: gap ignored
      expect(m.wattHours, closeTo(15 / 60, 1e-9));
      m.add(null, t.add(const Duration(minutes: 31)));
      m.add(10, t.add(const Duration(minutes: 32)));
      expect(m.wattHours, closeTo(15 / 60, 1e-9));
      m.reset();
      expect(m.wattHours, 0);
    });

    test('formatting', () {
      expect(formatWatts(14.24), '14.2 W');
      expect(formatWatts(0.85), '850 mW');
      expect(formatHoursMinutes(const Duration(minutes: 190)), '3 h 10 m');
      expect(formatHoursMinutes(const Duration(minutes: 45)), '45 m');
    });
  });

  group('Storage', () {
    test('mounts: real disks only, each device once, escapes decoded', () {
      final m = parseMounts(_mounts);
      expect(m.map((e) => e.mount), ['/', '/data', '/home', '/media/dev/My Backup']);
      expect(m.firstWhere((e) => e.mount == '/data').fstype, 'btrfs');
      expect(isRemoteOrFuse('nfs4'), isTrue);
      expect(isRemoteOrFuse('fuse.sshfs'), isTrue);
      expect(isRemoteOrFuse('ext4'), isFalse);
    });

    test('du tree: children biggest first, find by path', () {
      final b = DuTreeBuilder('/home/dev/')
        ..add('100\t/home/dev/a/x')
        ..add('300\t/home/dev/a')
        ..add('500\t/home/dev/b')
        ..add('du: cannot read directory')
        ..add('900\t/home/dev');
      final t = b.build();
      expect(t.bytes, 900);
      expect(t.children.map((c) => c.name), ['b', 'a']);
      expect(t.find('/home/dev/a/x')!.bytes, 100);
      expect(t.find('/elsewhere'), isNull);
      expect(b.count, 4);
    });

    test('history ring keeps the newest values', () {
      final h = MetricHistory<int>.window(const Duration(seconds: 10), const Duration(seconds: 2));
      expect(h.capacity, 5);
      for (var i = 0; i < 8; i++) {
        h.add(i);
      }
      expect(h.values, [3, 4, 5, 6, 7]);
      expect(h.last, 7);
    });

    test('sustained above: only once the samples cover the window', () {
      final t = DateTime(2026, 1, 1);
      List<(DateTime, double)> at(List<(int, double)> v) => [
        for (final (s, x) in v) (t.add(Duration(seconds: s)), x),
      ];
      const w = Duration(seconds: 60);
      expect(sustainedAbove(at([(0, 95), (30, 95), (60, 92)]), 90, w), isTrue);
      expect(sustainedAbove(at([(0, 95), (30, 80), (60, 92)]), 90, w), isFalse);
      expect(sustainedAbove(at([(30, 95), (60, 92)]), 90, w), isFalse);
      expect(sustainedAbove(const [], 90, w), isFalse);
    });
  });

  group('Cleanup safety', () {
    const home = '/home/dev';
    final roots = ['/home/dev/.cache'];
    final prot = protectedPaths(home, extra: ['/home/dev/.local/share/workpulse']);
    String? why(String p, {List<String>? allowed}) =>
        unsafeReason(p, allowedRoots: allowed ?? roots, home: home, protectedRoots: prot);

    test('inside the allowed root is fine', () {
      expect(why('/home/dev/.cache/pip'), isNull);
      expect(why('/home/dev/.cache/pip/./http/../wheels'), isNull);
    });

    test('escapes, home, root, git and protected folders are refused', () {
      expect(why('/home/dev/.cache/../.ssh'), isNotNull); // .ssh: protected
      expect(why('/home/dev/.cache/../Documents'), 'outside the allowed folders');
      expect(why('/home/dev'), isNotNull);
      expect(why('/'), isNotNull);
      expect(why('relative/path'), 'not an absolute path');
      expect(why('/home/dev/code/app/.git/objects', allowed: ['/home/dev/code']), 'inside a git folder');
      expect(
        why('/home/dev/.local/share/workpulse/db', allowed: ['/home/dev/.local']),
        startsWith('protected'),
      );
      // A parent of a protected folder is refused too.
      expect(why('/home/dev/.local/share', allowed: ['/home/dev/.local']), startsWith('protected'));
      // A symlink resolved to outside the root is refused by the caller
      // passing the resolved path:
      expect(why('/etc/passwd'), 'outside the allowed folders');
    });

    test('path helpers', () {
      expect(normalizePath('/a//b/./c/../d/'), '/a/b/d');
      expect(normalizePath('/../..'), '/');
      expect(isWithin('/a/b', '/a/b'), isTrue);
      expect(isWithin('/a/b', '/a/bc'), isFalse);
      expect(isWithin('/', '/x'), isTrue);
      expect(expandHome('~/.cache', home), '/home/dev/.cache');
      expect(expandHome('/var/x', home), '/var/x');
    });

    test('old Gradle versions keep the newest', () {
      expect(olderVersions(['8.5', '8.10.2', '7.6', 'transforms-3', 'modules-2']), ['7.6', '8.5']);
      expect(olderVersions(['8.5', 'jars-9']), isEmpty);
      expect(olderWrapperDists(['gradle-8.5-bin', 'gradle-8.10-all', 'gradle-7.6-bin']), [
        'gradle-8.5-bin',
        'gradle-7.6-bin',
      ]);
    });

    test('catalog: unique ids, roots only under home or system caches', () {
      final ids = cleanupCatalog.map((c) => c.id).toList();
      expect(ids.toSet(), hasLength(ids.length));
      for (final c in cleanupCatalog) {
        for (final p in c.paths) {
          expect(p.startsWith('~/') || p.startsWith('/var/'), isTrue, reason: '${c.id}: $p');
          expect(
            unsafeReason(
              expandHome(p, home),
              allowedRoots: [expandHome(p, home)],
              home: home,
              protectedRoots: prot,
            ),
            isNull,
            reason: p,
          );
        }
        if (c.risk == CleanupRisk.password) expect(c.helperSubcommand, isNotNull);
      }
      expect(cleanupCatalog.where((c) => c.automatic).every((c) => c.group != CleanupGroup.system), isTrue);
      expect(cleanupCategory('npm')!.command, isNotNull);
      expect(cleanupCategory('nope'), isNull);
    });

    test('stale and app names', () {
      final now = DateTime(2026, 12, 15);
      expect(isStale(DateTime(2026, 11, 1), now, 30), isTrue);
      expect(isStale(DateTime(2026, 12, 1), now, 30), isFalse);
      expect(appProcessNames('Code'), contains('code'));
      expect(appProcessNames('spotify'), {'spotify'});
      expect(appProcessNames('whatever'), {'whatever'});
    });
  });

  group('Fakes', () {
    test('system monitor fills CPU, battery and power', () async {
      final s = await FakeSystemMonitor().watch(Duration.zero).first;
      expect(s.cpuPercent, greaterThan(0));
      expect(s.battery!.percent, 78);
      expect(s.power!.source, PowerSource.battery);
      final desk = await FakeSystemMonitor(battery: false).watch(Duration.zero).first;
      expect(desk.battery, isNull);
      expect(desk.power!.source, PowerSource.rapl);
    });

    test('cleaner frees what it estimated', () async {
      final c = FakeDiskCleaner();
      const o = CleanupOptions();
      final est = await c.estimate(options: o);
      final npm = est.firstWhere((e) => e.category.id == 'npm');
      final r = await c.clean([npm], options: o);
      expect(r.freed, npm.bytes);
      expect((await c.estimate(options: o)).firstWhere((e) => e.category.id == 'npm').bytes, 0);
      final big = await c.findLargeFiles(
        root: '/home/dev',
        minBytes: 1 << 30,
        olderThan: const Duration(days: 90),
      );
      expect(big.first.path, endsWith('.iso'));
      expect((await c.trash([big.first.path])).valueOrNull, big.first.bytes);
    });

    test('scanner and details', () async {
      final last = await FakeDiskScanner().scan('/home/dev').last;
      expect(last.done, isTrue);
      expect(last.tree!.children.first.name, 'Videos');
      final d = await FakeSystemDetailsSource().watch(Duration.zero).first;
      expect(d.cores, hasLength(8));
      expect(d.mounts, hasLength(3));
    });
  });

  group('Alerts and schedule', () {
    final t0 = DateTime(2026, 12, 15, 10);

    test('low battery warns once while unplugged, re-arms after charging', () {
      final a = LowBatteryAlarm();
      AppNotification? at(int p, {bool dis = true, int th = 15}) => a.check(
        percent: p,
        discharging: dis,
        threshold: th,
        now: t0,
        timeLeft: const Duration(minutes: 25),
      );
      expect(at(40), isNull);
      final n = at(14)!;
      expect(n.title, 'Battery at 14%');
      expect(n.body, contains('25 min'));
      expect(n.category, NotificationCategory.system);
      expect(at(12), isNull);
      expect(at(10, dis: false), isNull); // plugged in: re-armed
      expect(at(9), isNotNull);
      expect(at(5, th: 0), isNull); // off
    });

    test('auto-clean slot and catch-up', () {
      // 2026-12-15 is a Tuesday.
      expect(lastAutoCleanSlot(t0, weekday: DateTime.sunday, hour: 3), DateTime(2026, 12, 13, 3));
      expect(
        lastAutoCleanSlot(DateTime(2026, 12, 13, 2), weekday: DateTime.sunday, hour: 3),
        DateTime(2026, 12, 6, 3),
      );
      expect(
        lastAutoCleanSlot(DateTime(2026, 12, 13, 3), weekday: DateTime.sunday, hour: 3),
        DateTime(2026, 12, 13, 3),
      );
      bool due(DateTime? last) => autoCleanDue(lastRun: last, now: t0, weekday: DateTime.sunday, hour: 3);
      expect(due(null), isFalse); // fresh install: no surprise clean
      expect(due(DateTime(2026, 12, 13, 4)), isFalse); // ran after the slot
      expect(due(DateTime(2026, 12, 6, 3, 5)), isTrue); // missed Sunday: catch up
      expect(autoCleanNotification(1 << 30, t0).title, 'Auto-clean freed 1.0 GB');
    });
  });
}
