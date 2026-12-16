import 'dart:async';

import '../failures.dart';
import '../models/cleanup.dart';
import '../models/system.dart';
import '../ports/ports.dart';
import '../result.dart';
import '../system/cleanup_rules.dart';

const _gb = 1024 * 1024 * 1024;
const _mb = 1024 * 1024;

/// Eight cores, a handful of processes (two in a Docker project) and three
/// disks, one of them nearly full.
class FakeSystemDetailsSource implements SystemDetailsSource {
  FakeSystemDetailsSource({this.cores = 8});
  final int cores;

  @override
  Stream<SystemDetails> watch(Duration every) async* {
    var tick = 0;
    while (true) {
      yield SystemDetails(
        at: DateTime.now(),
        cores: [for (var i = 0; i < cores; i++) ((i * 37 + tick * 11) % 80) / 100],
        mhzAvg: 2900,
        mhzMax: 4700,
        tempC: 61,
        load1: 1.84,
        load5: 1.52,
        load15: 1.2,
        uptime: const Duration(days: 4, hours: 6),
        processes: const [
          ProcessUsage(pid: 2101, name: 'chrome', cpuPercent: 5.1, rssBytes: 900 * _mb),
          ProcessUsage(pid: 2102, name: 'chrome', cpuPercent: 4.1, rssBytes: 1200 * _mb),
          ProcessUsage(
            pid: 3301,
            name: 'node',
            cpuPercent: 6.0,
            rssBytes: 410 * _mb,
            containerId: 'c1',
            project: 'nestofar',
          ),
          ProcessUsage(
            pid: 3302,
            name: 'postgres',
            cpuPercent: 1.8,
            rssBytes: 220 * _mb,
            containerId: 'c2',
            project: 'nestofar',
          ),
          ProcessUsage(pid: 4400, name: 'claude', cpuPercent: 3.1, rssBytes: 380 * _mb),
          ProcessUsage(pid: 5100, name: 'code', cpuPercent: 2.4, rssBytes: 1300 * _mb),
          ProcessUsage(pid: 1200, name: 'gnome-shell', cpuPercent: 1.9, rssBytes: 520 * _mb),
        ],
        mounts: const [
          MountUsage(
            device: '/dev/nvme0n1p2',
            mount: '/',
            fstype: 'ext4',
            total: 256 * _gb,
            used: 182 * _gb,
            free: 74 * _gb,
          ),
          MountUsage(
            device: '/dev/nvme0n1p3',
            mount: '/home',
            fstype: 'ext4',
            total: 512 * _gb,
            used: 302 * _gb,
            free: 210 * _gb,
          ),
          MountUsage(
            device: '/dev/sda1',
            mount: '/media/backup',
            fstype: 'exfat',
            total: 1000 * _gb,
            used: 939 * _gb,
            free: 61 * _gb,
          ),
        ],
      );
      tick++;
      if (every == Duration.zero) return;
      await Future<void>.delayed(every);
    }
  }
}

/// A home folder: `/home/dev` with a few big folders.
class FakeDiskScanner implements DiskScanner {
  FakeDiskScanner({this.home = '/home/dev'});
  final String home;

  DirNode tree(String root) {
    DirNode n(String name, double gb, [List<DirNode> kids = const []]) =>
        DirNode(path: '$root/$name', bytes: (gb * _gb).round(), children: kids);
    final kids = [
      n('Videos', 58.2),
      n('.cache', 14.6, [
        DirNode(path: '$root/.cache/pip', bytes: (2.1 * _gb).round()),
        DirNode(path: '$root/.cache/thumbnails', bytes: (0.9 * _gb).round()),
      ]),
      n('code', 12.1),
      n('.local', 9.4),
      n('Downloads', 7.8),
      n('.gradle', 4.3),
    ];
    return DirNode(path: root, bytes: kids.fold(0, (a, b) => a + b.bytes), children: kids);
  }

  @override
  Stream<DiskScanProgress> scan(String root) async* {
    yield DiskScanProgress(root: root, dirs: 1200);
    await Future<void>.delayed(Duration.zero);
    yield DiskScanProgress(root: root, dirs: 2400, tree: tree(root), done: true);
  }
}

/// Sizes for most categories; cleaning frees them (a second estimate shows
/// zero). Large files and Trash work on an in-memory list.
class FakeDiskCleaner implements DiskCleaner {
  FakeDiskCleaner({Map<String, int>? sizes, this.home = '/home/dev'})
    : _sizes =
          sizes ??
          {
            'thumbnails': (0.9 * _gb).round(),
            'trash': (3.4 * _gb).round(),
            'app-caches': (2.1 * _gb).round(),
            'npm': (1.2 * _gb).round(),
            'pip': (0.8 * _gb).round(),
            'go-build': (0.6 * _gb).round(),
            'docker': (3.4 * _gb).round(),
            'stale-builds': (5.8 * _gb).round(),
            'apt': (0.9 * _gb).round(),
            'journal': (0.6 * _gb).round(),
            'snap': (0.2 * _gb).round(),
          };
  final Map<String, int> _sizes;
  final String home;
  final cleaned = <String>[];
  final trashed = <String>[];

  late final List<LargeFile> _large = [
    LargeFile(
      path: '$home/Videos/screen-recording-2026-03.mkv',
      bytes: (4.2 * _gb).round(),
      lastOpened: DateTime(2026, 3, 2),
    ),
    LargeFile(
      path: '$home/Downloads/ubuntu-24.04.iso',
      bytes: (5.7 * _gb).round(),
      lastOpened: DateTime(2026, 5, 11),
    ),
    LargeFile(
      path: '$home/Downloads/dataset.tar.gz',
      bytes: (1.3 * _gb).round(),
      lastOpened: DateTime(2026, 6, 20),
    ),
  ];

  @override
  Future<List<CleanupEstimate>> estimate({required CleanupOptions options}) async {
    await Future<void>.delayed(Duration.zero);
    return [
      for (final c in cleanupCatalog)
        if (_sizes.containsKey(c.id))
          CleanupEstimate(
            category: c,
            bytes: _sizes[c.id]!,
            items: c.id == 'stale-builds' && _sizes[c.id]! > 0
                ? [
                    CleanupItem(
                      path: '$home/projects/old-site/node_modules',
                      bytes: (3.1 * _gb).round(),
                      label: 'old-site · node_modules',
                    ),
                    CleanupItem(
                      path: '$home/projects/rust-cli/target',
                      bytes: (2.7 * _gb).round(),
                      label: 'rust-cli · target',
                    ),
                  ]
                : const [],
          ),
    ];
  }

  @override
  Future<CleanupResult> clean(
    List<CleanupEstimate> selected, {
    required CleanupOptions options,
    void Function(CleanupProgress progress)? onProgress,
  }) async {
    var freed = 0;
    final by = <String, int>{};
    for (final e in selected) {
      onProgress?.call(CleanupProgress(categoryId: e.category.id, done: false));
      await Future<void>.delayed(Duration.zero);
      final b = _sizes[e.category.id] ?? 0;
      _sizes[e.category.id] = 0;
      cleaned.add(e.category.id);
      by[e.category.id] = b;
      freed += b;
      onProgress?.call(CleanupProgress(categoryId: e.category.id, done: true, freed: b));
    }
    return CleanupResult(freed: freed, freedBy: by);
  }

  @override
  Future<List<LargeFile>> findLargeFiles({
    required String root,
    required int minBytes,
    required Duration olderThan,
  }) async {
    await Future<void>.delayed(Duration.zero);
    final cutoff = DateTime.now().subtract(olderThan);
    return [
      for (final f in _large)
        if (f.bytes >= minBytes && f.lastOpened.isBefore(cutoff) && f.path.startsWith(root)) f,
    ]..sort((a, b) => b.bytes.compareTo(a.bytes));
  }

  @override
  Future<AppResult<int>> trash(List<String> paths) async {
    await Future<void>.delayed(Duration.zero);
    var bytes = 0;
    for (final p in paths) {
      final i = _large.indexWhere((f) => f.path == p);
      if (i < 0) return Err(NotFoundFailure('Not found: $p'));
      bytes += _large.removeAt(i).bytes;
      trashed.add(p);
    }
    return Ok(bytes);
  }
}

/// A helper that is installed and supports everything; [run] records steps.
class FakePrivilegedHelper implements PrivilegedHelper {
  FakePrivilegedHelper({this.installed = true, this.cancel = false});
  final bool installed;

  /// Simulates a cancelled password prompt.
  final bool cancel;
  bool rapl = false;
  final runs = <List<List<String>>>[];

  @override
  Future<Set<String>> supported() async =>
      installed ? {'apt-clean', 'journal-vacuum', 'snap-prune', 'autoremove', 'rapl-readable'} : {};

  @override
  Future<AppResult<String>> run(List<List<String>> steps) async {
    await Future<void>.delayed(Duration.zero);
    if (cancel) return const Err(UnknownFailure('Not run: password prompt cancelled'));
    runs.add(steps);
    for (final s in steps) {
      if (s.first == 'rapl-readable') rapl = s.length > 1 && s[1] == 'on';
    }
    return const Ok('');
  }

  @override
  Future<bool> raplReadable() async => rapl;
}
