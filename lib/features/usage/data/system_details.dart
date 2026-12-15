import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _log = Logger('usage');

/// Reads files and lists folders; [LocalFs] on the machine, a map in tests.
abstract interface class SysReader {
  /// The file's text, or null when it can't be read.
  Future<String?> read(String path);

  /// Names in [dir], or empty.
  Future<List<String>> list(String dir);
}

class LocalFs implements SysReader {
  const LocalFs();

  @override
  Future<String?> read(String path) async {
    try {
      return await File(path).readAsString();
    } on Object {
      return null;
    }
  }

  @override
  Future<List<String>> list(String dir) async {
    try {
      return [
        for (final e in Directory(dir).listSync(followLinks: false))
          e.path.substring(e.path.lastIndexOf('/') + 1),
      ];
    } on Object {
      return const [];
    }
  }
}

/// [SystemDetailsSource] for Linux, from `/proc` and `/sys`:
/// - per-core load from `/proc/stat`, frequency from cpufreq, temperature
///   from hwmon (else thermal zones), load and uptime;
/// - the busiest processes (`/proc/<pid>/stat`), each tagged with its Docker
///   compose project through its cgroup;
/// - mounted disks (`/proc/self/mounts` + `df`), re-read every [mountsEvery].
///
/// Clock ticks are taken as 100 Hz and pages as 4 KiB (Linux on x86 and
/// arm64).
class ProcDetailsSource implements SystemDetailsSource {
  ProcDetailsSource({
    this.fs = const LocalFs(),
    this.runDf = _runDf,
    this.dockerProjects,
    this.mountsEvery = const Duration(seconds: 30),
    this.maxProcesses = 40,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final SysReader fs;

  /// `df -P -B1 <mounts…>`.
  final Future<String> Function(List<String> mounts) runDf;

  /// Running container ids → compose project (Docker's API).
  final Future<Map<String, String>> Function()? dockerProjects;
  final Duration mountsEvery;
  final int maxProcesses;
  final DateTime Function() _clock;

  static const _hz = 100;
  static const _page = 4096;

  static Future<String> _runDf(List<String> mounts) async {
    final r = await Process.run('df', ['-P', '-B1', ...mounts]);
    return r.stdout as String;
  }

  ProcStat? _prevStat;
  Map<int, int> _prevTicks = const {};
  DateTime? _prevAt;
  List<MountUsage> _mounts = const [];
  DateTime? _mountsAt;
  final _containerOf = <int, String?>{};

  @override
  Stream<SystemDetails> watch(Duration every) async* {
    while (true) {
      yield await sample();
      if (every == Duration.zero) return;
      await Future<void>.delayed(every);
    }
  }

  Future<SystemDetails> sample() async {
    final now = _clock();
    final statText = await fs.read('/proc/stat');
    final stat = statText == null ? null : parseProcStat(statText);
    final prev = _prevStat;
    final cores = stat != null && prev != null ? coreLoads(prev, stat) : const <double>[];
    _prevStat = stat;

    final load = parseLoadavg(await fs.read('/proc/loadavg') ?? '');
    final uptime = parseUptime(await fs.read('/proc/uptime') ?? '');
    final (avg, max) = await _freq();
    final processes = await _processes(now, stat?.cores.length ?? 1);
    return SystemDetails(
      at: now,
      cores: cores,
      mhzAvg: avg,
      mhzMax: max,
      tempC: await _temp(),
      load1: load?.load1,
      load5: load?.load5,
      load15: load?.load15,
      uptime: uptime,
      processes: processes,
      mounts: await mounts(now: now),
    );
  }

  Future<(double?, double?)> _freq() async {
    final cpus = (await fs.list('/sys/devices/system/cpu')).where((n) => RegExp(r'^cpu\d+$').hasMatch(n));
    final khz = <double>[];
    for (final c in cpus) {
      final v = double.tryParse(
        (await fs.read('/sys/devices/system/cpu/$c/cpufreq/scaling_cur_freq'))?.trim() ?? '',
      );
      if (v != null) khz.add(v);
    }
    if (khz.isEmpty) return (null, null);
    return (khz.reduce((a, b) => a + b) / khz.length / 1000, khz.reduce((a, b) => a > b ? a : b) / 1000);
  }

  Future<double?> _temp() async {
    final sensors = <String, List<(String, double)>>{};
    for (final h in await fs.list('/sys/class/hwmon')) {
      final base = '/sys/class/hwmon/$h';
      final name = (await fs.read('$base/name'))?.trim();
      if (name == null) continue;
      for (final f in await fs.list(base)) {
        final m = RegExp(r'^temp(\d+)_input$').firstMatch(f);
        if (m == null) continue;
        final milli = int.tryParse((await fs.read('$base/$f'))?.trim() ?? '');
        if (milli == null) continue;
        final label = (await fs.read('$base/temp${m.group(1)}_label'))?.trim() ?? 'temp${m.group(1)}';
        (sensors[name] ??= []).add((label, milli / 1000));
      }
    }
    final zones = <double>[];
    if (sensors.isEmpty) {
      for (final z in await fs.list('/sys/class/thermal')) {
        if (!z.startsWith('thermal_zone')) continue;
        final milli = int.tryParse((await fs.read('/sys/class/thermal/$z/temp'))?.trim() ?? '');
        if (milli != null) zones.add(milli / 1000);
      }
    }
    return pickCpuTemp(sensors, fallback: zones);
  }

  Future<List<ProcessUsage>> _processes(DateTime now, int cores) async {
    final pids = [for (final n in await fs.list('/proc')) ?int.tryParse(n)];
    final stats = <int, PidStat>{};
    for (final pid in pids) {
      final text = await fs.read('/proc/$pid/stat');
      final s = text == null ? null : parsePidStat(text);
      if (s != null) stats[pid] = s; // a process that exited is skipped
    }
    final ticks = {for (final e in stats.entries) e.key: e.value.ticks};
    final prevAt = _prevAt;
    final cpu = prevAt == null
        ? const <int, double>{}
        : processCpuPercent(
            _prevTicks,
            ticks,
            elapsedTicks: now.difference(prevAt).inMicroseconds / 1e6 * _hz,
            cores: cores < 1 ? 1 : cores,
          );
    _prevTicks = ticks;
    _prevAt = now;
    _containerOf.removeWhere((pid, _) => !stats.containsKey(pid));

    final top = stats.values.where((s) => (cpu[s.pid] ?? 0) > 0 || s.rssPages > 0).toList()
      ..sort((a, b) {
        final c = (cpu[b.pid] ?? 0).compareTo(cpu[a.pid] ?? 0);
        return c != 0 ? c : b.rssPages.compareTo(a.rssPages);
      });
    final chosen = top.take(maxProcesses).toList();
    Map<String, String> projects = const {};
    if (dockerProjects != null) {
      try {
        projects = await dockerProjects!();
      } on Object catch (e) {
        _log.fine('docker projects: $e');
      }
    }
    final out = <ProcessUsage>[];
    for (final s in chosen) {
      final id = _containerOf.containsKey(s.pid)
          ? _containerOf[s.pid]
          : _containerOf[s.pid] = containerIdFromCgroup(await fs.read('/proc/${s.pid}/cgroup') ?? '');
      final project = id == null ? null : projects[id];
      out.add(
        ProcessUsage(
          pid: s.pid,
          name: s.comm,
          cpuPercent: cpu[s.pid] ?? 0,
          rssBytes: s.rssPages * _page,
          containerId: id,
          project: project == null || project.isEmpty ? null : project,
        ),
      );
    }
    return out;
  }

  /// Mounted disks, re-read at most every [mountsEvery].
  Future<List<MountUsage>> mounts({DateTime? now}) async {
    now ??= _clock();
    final at = _mountsAt;
    if (at != null && now.difference(at) < mountsEvery) return _mounts;
    _mountsAt = now;
    final entries = parseMounts(await fs.read('/proc/self/mounts') ?? '');
    if (entries.isEmpty) return _mounts = const [];
    try {
      final df = parseDf(await runDf([for (final e in entries) e.mount]));
      final byMount = {for (final d in df) d.mount: d};
      _mounts = [
        for (final e in entries)
          if (byMount[e.mount] case final d?)
            MountUsage(
              device: e.device,
              mount: e.mount,
              fstype: e.fstype,
              total: d.used + d.available,
              used: d.used,
              free: d.available,
            ),
      ];
    } on Object catch (e) {
      _log.fine('df: $e');
    }
    return _mounts;
  }
}
