import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _log = Logger('usage');

/// [SystemMonitor] for Linux:
/// - RAM from `/proc/meminfo`;
/// - disk from `df` on the filesystem holding Docker's data root (or `/`);
/// - Docker's RAM from container stats, and its disk from `/system/df`
///   (slow on big hosts, so re-read every [dockerDiskEvery] only).
///
/// Every Docker read is optional: without Docker the meter shows the machine.
class ProcSystemMonitor implements SystemMonitor {
  ProcSystemMonitor({
    this.readMeminfo = _readMeminfo,
    this.runDf = _runDf,
    this.dockerMemory,
    this.dockerDisk,
    this.dockerRoot,
    this.dockerDiskEvery = const Duration(minutes: 1),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Future<String> Function() readMeminfo;

  /// Output of `df -P -B1 <path>`.
  final Future<String> Function(String path) runDf;
  final Future<int> Function()? dockerMemory;
  final Future<int> Function()? dockerDisk;
  final Future<String?> Function()? dockerRoot;
  final Duration dockerDiskEvery;
  final DateTime Function() _clock;

  static Future<String> _readMeminfo() => File('/proc/meminfo').readAsString();

  static Future<String> _runDf(String path) async {
    final r = await Process.run('df', ['-P', '-B1', path]);
    if (r.exitCode != 0) throw ProcessException('df', [path], '${r.stderr}', r.exitCode);
    return r.stdout as String;
  }

  int _diskDocker = 0;
  DateTime? _diskReadAt;
  String? _root;
  bool _rootRead = false;

  @override
  Stream<ResourceSnapshot> watch(Duration every) async* {
    while (true) {
      final snap = await sample();
      if (snap != null) yield snap;
      if (every == Duration.zero) return;
      await Future<void>.delayed(every);
    }
  }

  /// One reading; null when even `/proc/meminfo` can't be read.
  Future<ResourceSnapshot?> sample() async {
    final now = _clock();
    MemInfo mem;
    try {
      mem = parseMeminfo(await readMeminfo());
    } on Object catch (e) {
      _log.warning('meminfo: $e');
      return null;
    }
    if (!_rootRead) {
      _rootRead = true;
      _root = await _try<String?>(dockerRoot);
    }
    final disk = await _df(_root) ?? await _df('/');
    final memDocker = await _try(dockerMemory) ?? 0;
    final read = _diskReadAt;
    if (dockerDisk != null && (read == null || now.difference(read) >= dockerDiskEvery)) {
      _diskReadAt = now;
      _diskDocker = await _try(dockerDisk) ?? _diskDocker;
    }
    final diskTotal = disk == null ? 0 : disk.used + disk.available;
    final diskUsed = disk?.used ?? 0;
    return ResourceSnapshot(
      memTotal: mem.total,
      memUsed: mem.used,
      memDocker: memDocker.clamp(0, mem.used),
      diskTotal: diskTotal,
      diskUsed: diskUsed,
      diskDocker: _diskDocker.clamp(0, diskUsed),
      diskMount: disk?.mount ?? '/',
      at: now,
    );
  }

  Future<DfEntry?> _df(String? path) async {
    if (path == null) return null;
    try {
      return parseDf(await runDf(path)).firstOrNull;
    } on Object catch (e) {
      _log.fine('df $path: $e');
      return null;
    }
  }

  static Future<T?> _try<T>(Future<T> Function()? read) async {
    if (read == null) return null;
    try {
      return await read();
    } on Object catch (e) {
      _log.fine('docker read failed: $e');
      return null;
    }
  }
}
