import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/usage/data/auto_clean_scheduler.dart';
import 'package:workpulse/features/usage/data/disk_tools.dart';
import 'package:workpulse/features/usage/data/system_details.dart';
import 'package:workpulse/features/usage/data/system_monitor.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// `/proc` and `/sys` as a map: files by path, folders listed from the keys.
class MapFs implements SysReader {
  MapFs(this.files);
  final Map<String, String> files;

  @override
  Future<String?> read(String path) async => files[path];

  @override
  Future<List<String>> list(String dir) async => {
    for (final k in files.keys)
      if (k.startsWith('$dir/')) k.substring(dir.length + 1).split('/').first,
  }.toList();
}

const _meminfo = 'MemTotal: 16000000 kB\nMemAvailable: 6000000 kB\n';
String _df(String mount) =>
    'Filesystem 1-blocks Used Available Capacity Mounted on\n/dev/x 1000 600 300 67% $mount\n';

void main() {
  group('ProcSystemMonitor', () {
    test('CPU load from the second sample, battery and power from /sys', () async {
      var stat = 'cpu  100 0 100 800 0 0 0 0\n';
      var t = DateTime(2026, 12, 1, 10);
      var uj = 1000000;
      final m = ProcSystemMonitor(
        readMeminfo: () async => _meminfo,
        runDf: (p) async => _df(p),
        readProcStat: () async => stat,
        readPowerSupplies: () async => {
          'BAT0': parseUevent(
            'POWER_SUPPLY_TYPE=Battery\nPOWER_SUPPLY_STATUS=Discharging\nPOWER_SUPPLY_CAPACITY=55\n'
            'POWER_SUPPLY_POWER_NOW=12000000\nPOWER_SUPPLY_ENERGY_NOW=30000000\nPOWER_SUPPLY_ENERGY_FULL=50000000\n',
          ),
          'AC': parseUevent('POWER_SUPPLY_TYPE=Mains\nPOWER_SUPPLY_ONLINE=0\n'),
        },
        readRapl: () async => (exists: true, energyUj: uj, maxRangeUj: 262143328850),
        clock: () => t,
      );
      final first = (await m.sample())!;
      expect(first.cpu, isNull);
      expect(first.battery!.percent, 60); // energy_now / energy_full, finer than CAPACITY
      expect(first.power!.source, PowerSource.battery);
      expect(first.power!.watts, 12);
      expect(first.power!.cpuWatts, isNull); // no RAPL delta yet

      stat = 'cpu  200 0 200 900 0 0 0 0\n';
      t = t.add(const Duration(seconds: 2));
      uj += 10000000;
      final second = (await m.sample())!;
      expect(second.cpuPercent, closeTo(200 / 300 * 100, 1e-9));
      expect(second.power!.cpuWatts, closeTo(5, 1e-9));
    });

    test('desktop: no battery, RAPL locked → says why; failures never drop the sample', () async {
      final m = ProcSystemMonitor(
        readMeminfo: () async => _meminfo,
        runDf: (p) async => _df(p),
        readProcStat: () async => throw const FileSystemException('nope'),
        readPowerSupplies: () async => const {},
        readRapl: () async => (exists: true, energyUj: null, maxRangeUj: null),
      );
      final s = (await m.sample())!;
      expect(s.cpu, isNull);
      expect(s.battery, isNull);
      expect(s.power!.unavailable, PowerUnavailable.raplLocked);
    });

    test('reads power supplies and RAPL from folders', () async {
      final dir = await Directory.systemTemp.createTemp('wp-sys');
      addTearDown(() => dir.delete(recursive: true));
      await Directory('${dir.path}/BAT0').create();
      await File('${dir.path}/BAT0/uevent')
          .writeAsString('POWER_SUPPLY_TYPE=Battery\nPOWER_SUPPLY_CAPACITY=81\n');
      final supplies = await readSysPowerSupplies(root: dir.path);
      expect(supplies['BAT0']!['capacity'], '81');
      expect((await readRaplPackage(root: '${dir.path}/missing')).exists, isFalse);
      await Directory('${dir.path}/rapl').create();
      await File('${dir.path}/rapl/energy_uj').writeAsString('123\n');
      final r = await readRaplPackage(root: '${dir.path}/rapl');
      expect(r.exists, isTrue);
      expect(r.energyUj, 123);
    });
  });

  group('ProcDetailsSource', () {
    test('cores, freq, temp, processes tagged with their Docker project, mounts', () async {
      final id = 'b' * 64;
      final files = {
        '/proc/stat': 'cpu  100 0 100 800 0 0 0 0\ncpu0 50 0 50 400 0 0 0 0\ncpu1 50 0 50 400 0 0 0 0\n',
        '/proc/loadavg': '0.50 0.40 0.30 1/200 999\n',
        '/proc/uptime': '7200.5 1000\n',
        '/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq': '2000000\n',
        '/sys/devices/system/cpu/cpu1/cpufreq/scaling_cur_freq': '4000000\n',
        '/sys/class/hwmon/hwmon0/name': 'coretemp\n',
        '/sys/class/hwmon/hwmon0/temp1_input': '61000\n',
        '/sys/class/hwmon/hwmon0/temp1_label': 'Package id 0\n',
        '/proc/10/stat': '10 (node) S 1 1 1 0 -1 0 0 0 0 0 100 0 0 0 20 0 1 0 1 1 2560',
        '/proc/10/cgroup': '0::/system.slice/docker-$id.scope\n',
        '/proc/20/stat': '20 (chrome) S 1 1 1 0 -1 0 0 0 0 0 50 0 0 0 20 0 1 0 1 1 1000',
        '/proc/20/cgroup': '0::/user.slice\n',
        '/proc/self/mounts': '/dev/sda1 / ext4 rw 0 0\ntmpfs /run tmpfs rw 0 0\n',
      };
      var t = DateTime(2026, 12, 1, 10);
      final src = ProcDetailsSource(
        fs: MapFs(files),
        runDf: (mounts) async =>
            'Filesystem 1-blocks Used Available Capacity Mounted on\n/dev/sda1 1000 600 400 60% /\n',
        dockerProjects: () async => {id: 'acme'},
        clock: () => t,
      );
      final first = await src.sample();
      expect(first.cores, isEmpty); // no delta yet
      expect(first.mhzAvg, 3000);
      expect(first.mhzMax, 4000);
      expect(first.tempC, 61);
      expect(first.load1, .5);
      expect(first.uptime, const Duration(seconds: 7200, milliseconds: 500));
      expect(first.mounts.single.free, 400);

      files['/proc/stat'] =
          'cpu  200 0 100 900 0 0 0 0\ncpu0 100 0 50 450 0 0 0 0\ncpu1 100 0 50 450 0 0 0 0\n';
      files['/proc/10/stat'] = '10 (node) S 1 1 1 0 -1 0 0 0 0 0 150 0 0 0 20 0 1 0 1 1 2560';
      files.remove('/proc/20/stat'); // chrome exited between reads
      t = t.add(const Duration(seconds: 1)); // 100 ticks per core
      final second = await src.sample();
      expect(second.cores, [closeTo(.5, 1e-9), closeTo(.5, 1e-9)]);
      final node = second.processes.single;
      expect(node.name, 'node');
      expect(node.cpuPercent, closeTo(25, 1e-9)); // 50 ticks of 200 (2 cores)
      expect(node.rssBytes, 2560 * 4096);
      expect(node.project, 'acme');
    });
  });

  group('FsDiskCleaner', () {
    late Directory home;
    late FsDiskCleaner cleaner;
    late List<List<String>> ran;
    var gitIgnored = true;

    Future<ProcessResult> fakeRun(String exe, List<String> args) async {
      ran.add([exe, ...args]);
      if (exe == 'git' && args.contains('check-ignore')) return ProcessResult(0, gitIgnored ? 0 : 1, '', '');
      if (exe == 'git' && args.contains('log')) return ProcessResult(0, 0, '1700000000\n', ''); // Nov 2023
      if (exe == 'which') return ProcessResult(0, 1, '', '');
      return Process.run(exe, args);
    }

    Future<void> file(String rel, [int bytes = 4096]) async {
      final f = File('${home.path}/$rel');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(List.filled(bytes, 1));
    }

    setUp(() async {
      home = await Directory.systemTemp.createTemp('wp-home');
      ran = [];
      gitIgnored = true;
      cleaner = FsDiskCleaner(
        home: home.path,
        protectedExtra: ['${home.path}/.local/share/workpulse'],
        run: fakeRun,
        runningApps: () async => {'spotify'},
        clock: () => DateTime(2026, 12, 15),
      );
    });
    tearDown(() => home.delete(recursive: true));

    CleanupEstimate est(List<CleanupEstimate> l, String id) => l.firstWhere((e) => e.category.id == id);

    test('estimates and cleans caches; running apps and browsers are left alone', () async {
      await file('.cache/thumbnails/a.png', 8192);
      await file('.cache/pip/http/x', 8192);
      await file('.cache/someapp/blob', 8192);
      await file('.cache/spotify/data', 8192);
      await file('.cache/google-chrome/Default/Cache/x', 8192);
      final list = await cleaner.estimate(options: const CleanupOptions());
      final caches = est(list, 'app-caches');
      expect(caches.items.map((i) => i.path.split('/').last), ['someapp']);
      expect(caches.skippedItems, ['spotify: running']);
      expect(est(list, 'pip').bytes, greaterThan(0));
      expect(list.where((e) => e.category.id == 'npm'), isEmpty); // nothing there

      final r = await cleaner.clean([
        caches,
        est(list, 'thumbnails'),
        est(list, 'pip'),
      ], options: const CleanupOptions());
      expect(r.freed, caches.bytes + est(list, 'thumbnails').bytes + est(list, 'pip').bytes);
      expect(Directory('${home.path}/.cache/someapp').existsSync(), isFalse);
      expect(Directory('${home.path}/.cache/pip').existsSync(), isFalse);
      expect(Directory('${home.path}/.cache/spotify').existsSync(), isTrue);
      expect(Directory('${home.path}/.cache/google-chrome').existsSync(), isTrue);
    });

    test('a symlink out of the cache is removed as a link; its target is kept', () async {
      final outside = await Directory.systemTemp.createTemp('wp-outside');
      addTearDown(() => outside.delete(recursive: true));
      await File('${outside.path}/precious').writeAsString('keep me');
      await Directory('${home.path}/.cache').create(recursive: true);
      await Link('${home.path}/.cache/evil').create(outside.path);
      final list = await cleaner.estimate(options: const CleanupOptions());
      await cleaner.clean([est(list, 'app-caches')], options: const CleanupOptions());
      expect(Link('${home.path}/.cache/evil').existsSync(), isFalse);
      expect(File('${outside.path}/precious').readAsStringSync(), 'keep me');
    });

    test('a cache root that is itself a symlink to elsewhere is never emptied', () async {
      final outside = await Directory.systemTemp.createTemp('wp-outside');
      addTearDown(() => outside.delete(recursive: true));
      await File('${outside.path}/x').writeAsString('keep');
      await Directory('${home.path}/.cache').create(recursive: true);
      await Link('${home.path}/.cache/pip').create(outside.path);
      final list = await cleaner.estimate(options: const CleanupOptions());
      final pip = est(list, 'pip');
      await cleaner.clean([pip], options: const CleanupOptions());
      expect(File('${outside.path}/x').existsSync(), isTrue);
    });

    test('Trash: files and info emptied, the Trash folder kept', () async {
      await file('.local/share/Trash/files/old.iso', 10000);
      await file('.local/share/Trash/info/old.iso.trashinfo', 100);
      final list = await cleaner.estimate(options: const CleanupOptions());
      final trash = est(list, 'trash');
      expect(trash.items, hasLength(2));
      await cleaner.clean([trash], options: const CleanupOptions());
      expect(Directory('${home.path}/.local/share/Trash/files').listSync(), isEmpty);
      expect(Directory('${home.path}/.local/share/Trash').existsSync(), isTrue);
    });

    test('old Gradle versions go, the newest stays', () async {
      await file('.gradle/caches/7.6/x');
      await file('.gradle/caches/8.10/x');
      await file('.gradle/caches/modules-2/x');
      final list = await cleaner.estimate(options: const CleanupOptions());
      final g = est(list, 'gradle');
      expect(g.items.map((i) => i.path.split('/').last), ['7.6']);
      await cleaner.clean([g], options: const CleanupOptions());
      expect(Directory('${home.path}/.gradle/caches/8.10').existsSync(), isTrue);
      expect(Directory('${home.path}/.gradle/caches/modules-2').existsSync(), isTrue);
      expect(Directory('${home.path}/.gradle/caches/7.6').existsSync(), isFalse);
    });

    test('idle repos: only ignored build folders, never .git or tracked ones', () async {
      await file('code/old-site/.git/HEAD', 10);
      await file('code/old-site/node_modules/react/index.js');
      await file('code/old-site/packages/web/build/out.js');
      await file('code/old-site/src/main.js');
      final options = CleanupOptions(workspaceRoots: ['${home.path}/code']);
      var list = await cleaner.estimate(options: options);
      final stale = est(list, 'stale-builds');
      expect(
        stale.items.map((i) => i.label),
        unorderedEquals(['old-site · node_modules', 'old-site · packages/web/build']),
      );
      await cleaner.clean([stale], options: options);
      expect(Directory('${home.path}/code/old-site/node_modules').existsSync(), isFalse);
      expect(File('${home.path}/code/old-site/src/main.js').existsSync(), isTrue);
      expect(Directory('${home.path}/code/old-site/.git').existsSync(), isTrue);

      // Not ignored by git (tracked): left alone.
      gitIgnored = false;
      await file('code/old-site/build/tracked.js');
      list = await cleaner.estimate(options: options);
      expect(est(list, 'stale-builds').items, isEmpty);
    });

    test('a file moved to the Trash by the spec gets a .trashinfo', () async {
      await file('Downloads/big.iso', 2048);
      final err = await trashBySpec(
        '${home.path}/Downloads/big.iso',
        home: home.path,
        now: DateTime(2026, 12, 15, 9, 5),
      );
      expect(err, isNull);
      expect(File('${home.path}/.local/share/Trash/files/big.iso').existsSync(), isTrue);
      final info = File('${home.path}/.local/share/Trash/info/big.iso.trashinfo').readAsStringSync();
      expect(info, contains('DeletionDate=2026-12-15T09:05:00'));
      expect(info, contains('Path=${home.path}/Downloads/big.iso'));
    });

    test('trash refuses protected paths', () async {
      await file('.ssh/id_ed25519', 10);
      final r = await cleaner.trash(['${home.path}/.ssh/id_ed25519']);
      expect(r.isErr, isTrue);
      expect(File('${home.path}/.ssh/id_ed25519').existsSync(), isTrue);
    });

    test('system rows only with the helper; one password prompt for all', () async {
      final helper = FakePrivilegedHelper();
      final withHelper = FsDiskCleaner(home: home.path, run: fakeRun, helper: helper);
      final list = await withHelper.estimate(options: const CleanupOptions());
      final system = list.where((e) => e.category.risk == CleanupRisk.password).toList();
      expect(system.map((e) => e.category.id), containsAll(['apt', 'journal', 'snap', 'autoremove']));
      await withHelper.clean(system, options: const CleanupOptions(journalCapMb: 300));
      expect(helper.runs, hasLength(1));
      expect(helper.runs.single, anyElement(equals(['journal-vacuum', '300'])));
      final none = await cleaner.estimate(options: const CleanupOptions());
      expect(none.where((e) => e.category.risk == CleanupRisk.password), isEmpty);
    });
  });

  group('small parsers', () {
    test('journal usage, disabled snaps, helper args', () {
      expect(
        parseJournalUsage('Archived and active journals take up 1.5G in the file system.'),
        (1.5 * (1 << 30)).round(),
      );
      expect(parseJournalUsage('take up 96.0M in'), (96 * (1 << 20)).round());
      expect(parseJournalUsage('nothing'), isNull);
      const snaps =
          'Name  Version  Rev  Tracking  Publisher  Notes\n'
          'core22  2024  1380  latest/stable  canonical✓  base,disabled\n'
          'core22  2024  1564  latest/stable  canonical✓  base\n';
      expect(parseDisabledSnaps(snaps), [('core22', '1380')]);
      expect(
        helperArgs([
          ['apt-clean'],
          ['journal-vacuum', '200'],
        ]),
        ['apt-clean', '--', 'journal-vacuum', '200'],
      );
      expect(trashInfo('/home/a b/x', DateTime(2026, 1, 2, 3, 4, 5)), contains('Path=/home/a%20b/x'));
    });

    test('pkexec exit codes', () async {
      Future<AppResult<String>> runWith(int code) =>
          PkexecHelper(path: '/bin/true', exec: (exe, args) async => ProcessResult(0, code, '', 'boom')).run([
            ['apt-clean'],
          ]);
      expect((await runWith(0)).isOk, isTrue);
      expect((await runWith(126)).errorOrNull!.message, contains('closed'));
      expect((await runWith(127)).errorOrNull!.message, contains('not accepted'));
      expect((await runWith(1)).errorOrNull!.message, contains('boom'));
      expect(await PkexecHelper(path: '/nonexistent/helper').supported(), isEmpty);
    });
  });

  group('DuDiskScanner', () {
    test('streams progress, builds the tree, and kills du on cancel', () async {
      final fake = _FakeProcess();
      final scanner = DuDiskScanner(start: (exe, args) async => fake, every: 2);
      final seen = <DiskScanProgress>[];
      final done = Completer<void>();
      scanner.scan('/home/dev').listen(seen.add, onDone: done.complete);
      await Future<void>.delayed(Duration.zero);
      fake.out.add(utf8.encode('10\t/home/dev/a\n20\t/home/dev/b\n40\t/home/dev\n'));
      await fake.out.close();
      fake.exit.complete(0);
      await done.future;
      expect(seen.last.done, isTrue);
      expect(seen.last.tree!.children.first.name, 'b');
      expect(seen.any((p) => !p.done && p.dirs == 2), isTrue);

      final slow = _FakeProcess();
      final sub = DuDiskScanner(start: (exe, args) async => slow).scan('/').listen((_) {});
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(slow.killed, isTrue);
    });
  });

  group('AutoCleanScheduler', () {
    test('first start records; a missed slot is caught up with the Safe group only', () async {
      final cleaner = FakeDiskCleaner();
      DateTime? last;
      final posted = <AppNotification>[];
      var now = DateTime(2026, 12, 15, 10); // Tuesday
      final s = AutoCleanScheduler(
        cleaner: cleaner,
        enabled: () => true,
        weekday: () => DateTime.sunday,
        hour: () => 3,
        options: () => const CleanupOptions(),
        readLastRun: () async => last,
        writeLastRun: (at) async => last = at,
        post: (n) async => posted.add(n),
        clock: () => now,
      );
      expect(await s.check(), isNull);
      expect(last, now);
      expect(cleaner.cleaned, isEmpty);

      now = DateTime(2026, 12, 21, 9); // Monday after the Sunday slot
      final freed = await s.check();
      expect(freed, greaterThan(0));
      expect(cleaner.cleaned, isNot(contains('apt')));
      expect(cleaner.cleaned, isNot(contains('stale-builds'))); // Review, not Safe
      expect(cleaner.cleaned, contains('trash'));
      expect(posted.single.title, startsWith('Auto-clean freed'));
      expect(await s.check(), isNull); // already ran this week
    });

    test('off, or on low battery: nothing runs', () async {
      final cleaner = FakeDiskCleaner();
      final s = AutoCleanScheduler(
        cleaner: cleaner,
        enabled: () => true,
        weekday: () => DateTime.sunday,
        hour: () => 3,
        options: () => const CleanupOptions(),
        readLastRun: () async => DateTime(2026, 1, 1),
        writeLastRun: (_) async {},
        post: (_) async {},
        lowBattery: () => true,
        clock: () => DateTime(2026, 12, 15),
      );
      expect(await s.check(), isNull);
      expect(cleaner.cleaned, isEmpty);
    });
  });
}

class _FakeProcess implements Process {
  final out = StreamController<List<int>>();
  final exit = Completer<int>();
  bool killed = false;

  @override
  Stream<List<int>> get stdout => out.stream;

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  Future<int> get exitCode => exit.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    if (!exit.isCompleted) exit.complete(-15);
    unawaited(out.close());
    return true;
  }

  @override
  int get pid => 1;

  @override
  IOSink get stdin => throw UnimplementedError();
}
