import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _log = Logger('cleanup');

/// Runs a program; [Process.run] on the machine, a fake in tests.
typedef ProcessRunner = Future<ProcessResult> Function(String executable, List<String> args);

Future<ProcessResult> _run(String exe, List<String> args) => Process.run(exe, args);

/// The `ionice -c3 nice -n19` prefix where installed, so scans don't make
/// the desktop sluggish.
(String, List<String>) lowPriority(String exe, List<String> args) {
  bool has(String n) => (Platform.environment['PATH'] ?? '/usr/bin:/bin')
      .split(':')
      .any((d) => d.isNotEmpty && File('$d/$n').existsSync());
  final prefix = [
    if (has('ionice')) ...['ionice', '-c3'],
    if (has('nice')) ...['nice', '-n19'],
  ];
  if (prefix.isEmpty) return (exe, args);
  return (prefix.first, [...prefix.skip(1), exe, ...args]);
}

/// [DiskScanner] running `du -x -B1 <root>` at low priority: one line per
/// folder, parsed as it arrives. Cancelling the subscription kills `du`.
class DuDiskScanner implements DiskScanner {
  DuDiskScanner({this.start = Process.start, this.every = 400});

  final Future<Process> Function(String exe, List<String> args) start;

  /// Report progress after this many folders.
  final int every;

  @override
  Stream<DiskScanProgress> scan(String root) {
    late final StreamController<DiskScanProgress> out;
    Process? proc;
    var cancelled = false;
    Future<void> run() async {
      final builder = DuTreeBuilder(root);
      try {
        final (exe, args) = lowPriority('du', ['-x', '-B1', root]);
        proc = await start(exe, args);
        if (cancelled) {
          proc!.kill();
          return;
        }
        unawaited(proc!.stderr.drain<void>());
        await for (final line in proc!.stdout.transform(utf8.decoder).transform(const LineSplitter())) {
          builder.add(line);
          if (builder.count % every == 0) out.add(DiskScanProgress(root: root, dirs: builder.count));
        }
        await proc!.exitCode; // du exits 1 when some folders were unreadable: still a result
        if (cancelled) return;
        out.add(DiskScanProgress(root: root, dirs: builder.count, tree: builder.build(), done: true));
      } on Object catch (e) {
        if (!cancelled) out.add(DiskScanProgress(root: root, done: true, error: '$e'));
      } finally {
        if (!out.isClosed) await out.close();
      }
    }

    out = StreamController<DiskScanProgress>(
      onListen: () => unawaited(run()),
      onCancel: () {
        cancelled = true;
        proc?.kill();
      },
    );
    return out.stream;
  }
}

/// [DiskCleaner] for this machine. Every deletion goes through [_delete],
/// which resolves symlinks and checks [unsafeReason] again right before
/// removing anything.
class FsDiskCleaner implements DiskCleaner {
  FsDiskCleaner({
    required this.home,
    this.protectedExtra = const [],
    this.run = _run,
    this.dockerReclaimable,
    this.dockerPrune,
    this.helper,
    this.runningApps,
    this.mountsText,
    this.uid,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final String home;

  /// App folders that must never be touched (WorkPulse's data and vault).
  final List<String> protectedExtra;
  final ProcessRunner run;

  /// Docker's safe reclaimable bytes, and its safe prune; null without Docker.
  final Future<int> Function()? dockerReclaimable;
  final Future<AppResult<int>> Function()? dockerPrune;
  final PrivilegedHelper? helper;

  /// Names of running processes (`/proc/*/comm`).
  final Future<Set<String>> Function()? runningApps;

  /// `/proc/self/mounts`, for Trash folders on other disks.
  final Future<String> Function()? mountsText;
  final Future<int?> Function()? uid;
  final DateTime Function() _clock;

  List<String> get _protected => protectedPaths(home, extra: protectedExtra);

  // --- sizes -----------------------------------------------------------------

  /// Disk usage of [path] (not following symlinks), 0 when missing.
  Future<int> sizeOf(String path) async {
    if (FileSystemEntity.typeSync(path, followLinks: false) == FileSystemEntityType.notFound) return 0;
    try {
      final r = await run('du', ['-sxB1', path]);
      final n = int.tryParse('${r.stdout}'.split('\t').first.trim());
      if (n != null) return n;
    } on Object catch (e) {
      _log.fine('du $path: $e');
    }
    var total = 0;
    try {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.file) return File(path).lengthSync();
      if (type != FileSystemEntityType.directory) return 0;
      for (final e in Directory(path).listSync(recursive: true, followLinks: false)) {
        if (e is File) total += e.statSync().size;
      }
    } on FileSystemException {
      // unreadable parts count as nothing
    }
    return total;
  }

  /// [path] with symlinks resolved. A symlink itself (or a missing path)
  /// is resolved up to its folder only: it is removed as a link, so its own
  /// location, not its target, must be inside the allowed folder.
  String _real(String path) {
    try {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.link || type == FileSystemEntityType.notFound) {
        return '${Directory(path).parent.resolveSymbolicLinksSync()}/${_name(path)}';
      }
      return Directory(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return path;
    }
  }

  String? _why(String path, List<String> roots) {
    final realRoots = [for (final r in roots) _real(r)];
    return unsafeReason(_real(path), allowedRoots: realRoots, home: home, protectedRoots: _protected);
  }

  // --- estimate --------------------------------------------------------------

  @override
  Future<List<CleanupEstimate>> estimate({required CleanupOptions options}) async {
    final running = await _running();
    final supported = await helper?.supported() ?? const <String>{};
    final out = <CleanupEstimate>[];
    for (final c in cleanupCatalog) {
      try {
        final e = await _estimate(c, options, running, supported);
        if (e != null) out.add(e);
      } on Object catch (e) {
        _log.warning('estimate ${c.id}: $e');
      }
    }
    return out;
  }

  Future<Set<String>> _running() async {
    try {
      return await runningApps?.call() ?? const {};
    } on Object {
      return const {};
    }
  }

  List<String> _roots(CleanupCategory c) => [for (final p in c.paths) expandHome(p, home)];

  Future<List<CleanupItem>> _items(List<String> paths, List<String> roots) async => [
    for (final p in paths)
      if (_why(p, roots) == null) CleanupItem(path: p, bytes: await sizeOf(p)),
  ];

  List<String> _children(String dir) {
    try {
      return [for (final e in Directory(dir).listSync(followLinks: false)) e.path];
    } on FileSystemException {
      return const [];
    }
  }

  String _name(String path) => path.substring(path.lastIndexOf('/') + 1);

  Future<CleanupEstimate?> _estimate(
    CleanupCategory c,
    CleanupOptions o,
    Set<String> running,
    Set<String> supported,
  ) async {
    final roots = _roots(c);
    CleanupEstimate est(List<CleanupItem> items, {List<String> skipped = const []}) => CleanupEstimate(
      category: c,
      bytes: items.fold(0, (a, b) => a + b.bytes),
      items: items,
      skippedItems: skipped,
    );
    switch (c.method) {
      case CleanupMethod.deletePaths:
        final existing = roots.where((p) => Directory(p).existsSync()).toList();
        if (existing.isEmpty) return null;
        return est(await _items(existing, roots));
      case CleanupMethod.childrenExceptNewest:
        final old = <String>[];
        for (final r in roots) {
          final names = [for (final p in _children(r)) _name(p)];
          final pick = r.endsWith('/dists') ? olderWrapperDists(names) : olderVersions(names);
          old.addAll([for (final n in pick) '$r/$n']);
        }
        if (old.isEmpty) return null;
        return est(await _items(old, roots));
      case CleanupMethod.cacheChildren:
        final claimed = {
          ...c.exclude,
          for (final other in cleanupCatalog)
            for (final p in other.paths)
              if (p.startsWith('~/.cache/')) p.substring('~/.cache/'.length).split('/').first,
        };
        final paths = <String>[];
        final skipped = <String>[];
        for (final r in roots) {
          for (final p in _children(r)) {
            final name = _name(p);
            if (claimed.contains(name)) continue;
            if (appProcessNames(name).any(running.contains)) {
              skipped.add('$name: running');
              continue;
            }
            paths.add(p);
          }
        }
        if (paths.isEmpty && skipped.isEmpty) return null;
        return est(await _items(paths, roots), skipped: skipped);
      case CleanupMethod.trash:
        final trashRoots = await _trashRoots();
        final items = <CleanupItem>[];
        for (final t in trashRoots) {
          for (final sub in const ['files', 'info', 'expunged']) {
            items.addAll(await _items(_children('$t/$sub'), trashRoots));
          }
        }
        return est(items);
      case CleanupMethod.dockerSafe:
        final read = dockerReclaimable;
        if (read == null) return null;
        return CleanupEstimate(category: c, bytes: await read());
      case CleanupMethod.staleBuildDirs:
        if (o.workspaceRoots.isEmpty) return null;
        return est(await _staleBuildItems(o));
      case CleanupMethod.helper:
        final sub = c.helperSubcommand;
        if (helper == null || sub == null || !supported.contains(sub)) return null;
        final size = await _systemSize(c, o);
        return CleanupEstimate(category: c, bytes: size ?? 0, sizeKnown: size != null);
    }
  }

  Future<List<String>> _trashRoots() async {
    final roots = ['$home/.local/share/Trash'];
    final id = await uid?.call();
    if (id != null && mountsText != null) {
      try {
        for (final m in parseMounts(await mountsText!())) {
          if (m.mount == '/' || isWithin(m.mount, home)) continue;
          final t = '${m.mount}/.Trash-$id';
          if (Directory(t).existsSync()) roots.add(t);
        }
      } on Object catch (e) {
        _log.fine('mounts: $e');
      }
    }
    return roots;
  }

  /// Ignored build folders in git repos under the workspace roots whose
  /// newest commit is older than the setting.
  Future<List<CleanupItem>> _staleBuildItems(CleanupOptions o) async {
    final items = <CleanupItem>[];
    for (final repo in _repos(o.workspaceRoots)) {
      final last = await _lastTouched(repo);
      if (last == null || !isStale(last, _clock(), o.staleBuildDays)) continue;
      for (final dir in _buildDirs(repo)) {
        final ignored = await run('git', ['-C', repo, 'check-ignore', '-q', dir]);
        if (ignored.exitCode != 0) continue; // tracked or not ignored: never touched
        if (_why(dir, [repo]) != null) continue;
        items.add(
          CleanupItem(
            path: dir,
            bytes: await sizeOf(dir),
            label: '${_name(repo)} · ${dir.substring(repo.length + 1)}',
          ),
        );
      }
    }
    items.sort((a, b) => b.bytes.compareTo(a.bytes));
    return items;
  }

  Iterable<String> _repos(List<String> roots) sync* {
    for (final r in roots) {
      final root = expandHome(r, home);
      if (Directory('$root/.git').existsSync()) {
        yield root;
        continue;
      }
      for (final child in _children(root)) {
        if (Directory('$child/.git').existsSync()) {
          yield child;
        } else if (FileSystemEntity.isDirectorySync(child)) {
          for (final grand in _children(child)) {
            if (Directory('$grand/.git').existsSync()) yield grand;
          }
        }
      }
    }
  }

  Future<DateTime?> _lastTouched(String repo) async {
    try {
      final r = await run('git', ['-C', repo, 'log', '-1', '--format=%ct']);
      final s = int.tryParse('${r.stdout}'.trim());
      if (s != null) return DateTime.fromMillisecondsSinceEpoch(s * 1000);
    } on Object {
      // fall back to the folder's own time
    }
    try {
      return Directory(repo).statSync().modified;
    } on FileSystemException {
      return null;
    }
  }

  /// Build folders up to three levels down, not looking inside them.
  List<String> _buildDirs(String repo, {int depth = 3}) {
    final out = <String>[];
    void walk(String dir, int d) {
      for (final p in _children(dir)) {
        if (FileSystemEntity.isLinkSync(p) || !FileSystemEntity.isDirectorySync(p)) continue;
        final name = _name(p);
        if (name == '.git') continue;
        if (kBuildDirNames.contains(name)) {
          out.add(p);
        } else if (d < depth) {
          walk(p, d + 1);
        }
      }
    }

    walk(repo, 1);
    return out;
  }

  Future<int?> _systemSize(CleanupCategory c, CleanupOptions o) async {
    switch (c.helperSubcommand) {
      case 'apt-clean':
        var total = 0;
        for (final p in _children('/var/cache/apt/archives')) {
          if (p.endsWith('.deb')) total += File(p).lengthSync();
        }
        return total;
      case 'journal-vacuum':
        try {
          final r = await run('journalctl', ['--disk-usage']);
          final used = parseJournalUsage('${r.stdout}');
          if (used == null) return null;
          return (used - o.journalCapMb * 1024 * 1024).clamp(0, used);
        } on Object {
          return null;
        }
      case 'snap-prune':
        try {
          final r = await run('snap', ['list', '--all']);
          var total = 0;
          for (final (name, rev) in parseDisabledSnaps('${r.stdout}')) {
            final f = File('/var/lib/snapd/snaps/${name}_$rev.snap');
            if (f.existsSync()) total += f.lengthSync();
          }
          return total;
        } on Object {
          return null;
        }
      default:
        return null;
    }
  }

  // --- clean -----------------------------------------------------------------

  @override
  Future<CleanupResult> clean(
    List<CleanupEstimate> selected, {
    required CleanupOptions options,
    void Function(CleanupProgress progress)? onProgress,
  }) async {
    var freed = 0;
    final by = <String, int>{};
    final skipped = <String, String>{};
    final system = <CleanupEstimate>[];
    for (final e in selected) {
      final c = e.category;
      if (c.method == CleanupMethod.helper) {
        system.add(e);
        continue;
      }
      onProgress?.call(CleanupProgress(categoryId: c.id, done: false));
      var got = 0;
      try {
        switch (c.method) {
          case CleanupMethod.dockerSafe:
            switch (await dockerPrune?.call()) {
              case Ok(:final value):
                got = value;
              case Err(:final error):
                skipped[c.id] = error.message;
              case null:
                skipped[c.id] = 'Docker is not available';
            }
          case CleanupMethod.deletePaths when c.command != null && await _has(c.command!.first):
            final before = await _sumSizes(_roots(c));
            final r = await run(c.command!.first, c.command!.sublist(1));
            if (r.exitCode != 0) skipped[c.id] = '${c.command!.join(' ')} failed';
            got = (before - await _sumSizes(_roots(c))).clamp(0, before);
          default:
            final roots = c.method == CleanupMethod.trash
                ? await _trashRoots()
                : c.method == CleanupMethod.staleBuildDirs
                ? [for (final i in e.items) i.path]
                : _roots(c);
            for (final item in e.items) {
              final why = await _delete(item.path, roots);
              if (why == null) {
                got += item.bytes;
              } else {
                skipped[c.id] = '${_name(item.path)}: $why';
              }
            }
        }
      } on Object catch (err) {
        skipped[c.id] = '$err';
      }
      by[c.id] = got;
      freed += got;
      onProgress?.call(CleanupProgress(categoryId: c.id, done: true, freed: got));
    }
    if (system.isNotEmpty) {
      for (final e in system) {
        onProgress?.call(CleanupProgress(categoryId: e.category.id, done: false));
      }
      final steps = [
        for (final e in system)
          [
            e.category.helperSubcommand!,
            if (e.category.helperSubcommand == 'journal-vacuum') '${options.journalCapMb}',
          ],
      ];
      final r = await helper!.run(steps);
      for (final e in system) {
        final got = r is Ok ? e.bytes : 0;
        if (r case Err(:final error)) skipped[e.category.id] = error.message;
        by[e.category.id] = got;
        freed += got;
        onProgress?.call(CleanupProgress(categoryId: e.category.id, done: true, freed: got));
      }
    }
    return CleanupResult(freed: freed, freedBy: by, skipped: skipped);
  }

  Future<int> _sumSizes(List<String> paths) async {
    var t = 0;
    for (final p in paths) {
      t += await sizeOf(p);
    }
    return t;
  }

  Future<bool> _has(String tool) async {
    try {
      return (await run('which', [tool])).exitCode == 0;
    } on Object {
      return false;
    }
  }

  /// Removes [path] (a symlink is removed as a link, never followed) after
  /// checking it again. Returns why it was left alone, or null.
  Future<String?> _delete(String path, List<String> roots) async {
    final why = _why(path, roots);
    if (why != null) {
      _log.warning('refused to delete $path: $why');
      return why;
    }
    try {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      switch (type) {
        case FileSystemEntityType.notFound:
          return null;
        case FileSystemEntityType.link:
          await Link(path).delete();
        case FileSystemEntityType.directory:
          await Directory(path).delete(recursive: true);
        default:
          await File(path).delete();
      }
      return null;
    } on FileSystemException catch (e) {
      return e.osError?.message ?? e.message;
    }
  }

  // --- large files -----------------------------------------------------------

  @override
  Future<List<LargeFile>> findLargeFiles({
    required String root,
    required int minBytes,
    required Duration olderThan,
  }) async {
    final cutoff = _clock().subtract(olderThan);
    final (exe, args) = lowPriority('find', [
      root, '-xdev', //
      '(', '-name', '.git', '-o', '-path', '$home/.local/share/Trash', ')', '-prune', '-o',
      '-type', 'f', '-size', '+${(minBytes / 1024).floor()}k', '-printf', r'%s\t%A@\t%p\n',
    ]);
    final r = await run(exe, args);
    final out = <LargeFile>[];
    for (final line in '${r.stdout}'.split('\n')) {
      final parts = line.split('\t');
      if (parts.length < 3) continue;
      final bytes = int.tryParse(parts[0]);
      final at = double.tryParse(parts[1]);
      final path = parts.sublist(2).join('\t');
      if (bytes == null || at == null || bytes < minBytes) continue;
      final opened = DateTime.fromMillisecondsSinceEpoch((at * 1000).round());
      if (opened.isAfter(cutoff)) continue;
      if (_protected.any((p) => isWithin(p, path))) continue;
      out.add(LargeFile(path: path, bytes: bytes, lastOpened: opened));
    }
    out.sort((a, b) => b.bytes.compareTo(a.bytes));
    return out;
  }

  @override
  Future<AppResult<int>> trash(List<String> paths) async {
    var bytes = 0;
    for (final p in paths) {
      if (_why(p, [home]) case final why?) return Err(UnknownFailure('Not moved to Trash: $p ($why)'));
      final size = File(p).existsSync() ? File(p).lengthSync() : 0;
      try {
        final r = await run('gio', ['trash', p]);
        if (r.exitCode != 0) throw ProcessException('gio', ['trash', p], '${r.stderr}', r.exitCode);
      } on Object {
        final moved = await trashBySpec(p, home: home, now: _clock());
        if (moved != null) return Err(UnknownFailure('Not moved to Trash: $moved'));
      }
      bytes += size;
    }
    return Ok(bytes);
  }
}

/// Moves [path] into `~/.local/share/Trash` as the freedesktop.org spec
/// says (a `files/` entry and an `info/<name>.trashinfo`). Returns an error
/// message, or null on success. Only works on the home folder's disk.
Future<String?> trashBySpec(String path, {required String home, required DateTime now}) async {
  final trash = '$home/.local/share/Trash';
  try {
    await Directory('$trash/files').create(recursive: true);
    await Directory('$trash/info').create(recursive: true);
    final base = path.substring(path.lastIndexOf('/') + 1);
    var name = base;
    for (
      var i = 2;
      File('$trash/files/$name').existsSync() || File('$trash/info/$name.trashinfo').existsSync();
      i++
    ) {
      name = '$base.$i';
    }
    await File('$trash/info/$name.trashinfo').writeAsString(trashInfo(path, now));
    await File(path).rename('$trash/files/$name');
    return null;
  } on FileSystemException catch (e) {
    return e.osError?.message ?? e.message;
  }
}

/// The `.trashinfo` text for [path] deleted at [at].
String trashInfo(String path, DateTime at) {
  String two(int n) => n.toString().padLeft(2, '0');
  final date =
      '${at.year}-${two(at.month)}-${two(at.day)}T${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
  final encoded = path.split('/').map(Uri.encodeComponent).join('/');
  return '[Trash Info]\nPath=$encoded\nDeletionDate=$date\n';
}

/// Bytes from `journalctl --disk-usage` ("…take up 1.2G in the file system.").
int? parseJournalUsage(String text) {
  final m = RegExp(r'take up ([\d.]+)\s*([KMGT]?)B?', caseSensitive: false).firstMatch(text);
  if (m == null) return null;
  final v = double.tryParse(m.group(1)!);
  if (v == null) return null;
  const mult = {'': 1, 'K': 1 << 10, 'M': 1 << 20, 'G': 1 << 30, 'T': 1 << 40};
  return (v * mult[m.group(2)!.toUpperCase()]!).round();
}

/// Disabled revisions in `snap list --all` (name, revision).
List<(String, String)> parseDisabledSnaps(String text) => [
  for (final line in text.split('\n').skip(1))
    if (line.contains('disabled'))
      if (line.trim().split(RegExp(r'\s+')) case [final name, _, final rev, ...]) (name, rev),
];

/// Names of running processes, from `/proc/*/comm`.
Future<Set<String>> runningProcessNames() async {
  final out = <String>{};
  for (final e in Directory('/proc').listSync(followLinks: false)) {
    final name = e.path.substring(e.path.lastIndexOf('/') + 1);
    if (int.tryParse(name) == null) continue;
    try {
      out.add(File('${e.path}/comm').readAsStringSync().trim().toLowerCase());
    } on FileSystemException {
      continue;
    }
  }
  return out;
}

/// This user's id, from `/proc/self/status`.
Future<int?> currentUid() async {
  try {
    final m = RegExp(
      r'^Uid:\s+(\d+)',
      multiLine: true,
    ).firstMatch(await File('/proc/self/status').readAsString());
    return m == null ? null : int.parse(m.group(1)!);
  } on Object {
    return null;
  }
}

/// [PrivilegedHelper] running `/usr/lib/workpulse/wp-system-helper` (from
/// the `.deb`) through `pkexec`. The helper takes subcommand names only,
/// several separated by `--`, so one password prompt covers a whole run.
class PkexecHelper implements PrivilegedHelper {
  PkexecHelper({
    this.path = kHelperPath,
    this.exec = _run,
    this.raplFile = '/sys/class/powercap/intel-rapl:0/energy_uj',
  });

  final String path;
  final ProcessRunner exec;
  final String raplFile;

  @override
  Future<Set<String>> supported() async {
    if (!File(path).existsSync()) return const {};
    try {
      final r = await exec(path, ['supported']);
      if (r.exitCode != 0) return const {};
      return '${r.stdout}'.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toSet();
    } on Object {
      return const {};
    }
  }

  @override
  Future<AppResult<String>> run(List<List<String>> steps) async {
    if (steps.isEmpty) return const Ok('');
    final args = helperArgs(steps);
    try {
      final r = await exec('pkexec', [path, ...args]);
      return switch (r.exitCode) {
        0 => Ok('${r.stdout}'),
        126 => const Err(AuthFailure('Not run: the password prompt was closed.')),
        127 => const Err(AuthFailure('Not run: the administrator password was not accepted.')),
        _ => Err(UnknownFailure('System cleanup failed: ${'${r.stderr}'.trim().split('\n').last}')),
      };
    } on ProcessException {
      return const Err(UnknownFailure('pkexec is not installed.'));
    }
  }

  @override
  Future<bool> raplReadable() async {
    try {
      File(raplFile).readAsStringSync();
      return true;
    } on FileSystemException {
      return false;
    }
  }
}

const kHelperPath = '/usr/lib/workpulse/wp-system-helper';

/// `[[apt-clean], [journal-vacuum, 200]]` → `apt-clean -- journal-vacuum 200`.
List<String> helperArgs(List<List<String>> steps) => [
  for (final (i, s) in steps.indexed) ...[if (i > 0) '--', ...s],
];
