import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _log = Logger('usage');

/// A RAPL reading: [exists] is false on machines without the counter;
/// [energyUj] is null when it exists but only root can read it.
typedef RaplSample = ({bool exists, int? energyUj, int? maxRangeUj});

/// [SystemMonitor] for Linux:
/// - RAM from `/proc/meminfo`;
/// - disk from `df` on the filesystem holding Docker's data root (or `/`);
/// - Docker's RAM from container stats, and its disk from `/system/df`
///   (slow on big hosts, so re-read every [dockerDiskEvery] only);
/// - CPU load from `/proc/stat` (since the previous sample);
/// - batteries from `/sys/class/power_supply/*/uevent`;
/// - CPU package power from RAPL (`/sys/class/powercap/intel-rapl:0`, also
///   on AMD since kernel 5.8), readable by root only unless enabled.
///
/// Every read but `/proc/meminfo` is optional: a failure leaves its field
/// empty and never drops the sample.
class ProcSystemMonitor implements SystemMonitor {
  ProcSystemMonitor({
    this.readMeminfo = _readMeminfo,
    this.runDf = _runDf,
    this.readProcStat = _readProcStat,
    this.readPowerSupplies = readSysPowerSupplies,
    this.readRapl = readRaplPackage,
    this.dockerMemory,
    this.dockerDisk,
    this.dockerRoot,
    this.dockerDiskEvery = const Duration(minutes: 1),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Future<String> Function() readMeminfo;

  /// Output of `df -P -B1 <path>`.
  final Future<String> Function(String path) runDf;
  final Future<String> Function()? readProcStat;

  /// Uevent values per supply name (`BAT0`, `AC`).
  final Future<Map<String, Map<String, String>>> Function()? readPowerSupplies;
  final Future<RaplSample> Function()? readRapl;
  final Future<int> Function()? dockerMemory;
  final Future<int> Function()? dockerDisk;
  final Future<String?> Function()? dockerRoot;
  final Duration dockerDiskEvery;
  final DateTime Function() _clock;

  static Future<String> _readMeminfo() => File('/proc/meminfo').readAsString();
  static Future<String> _readProcStat() => File('/proc/stat').readAsString();

  static Future<String> _runDf(String path) async {
    final r = await Process.run('df', ['-P', '-B1', path]);
    if (r.exitCode != 0) throw ProcessException('df', [path], '${r.stderr}', r.exitCode);
    return r.stdout as String;
  }

  int _diskDocker = 0;
  DateTime? _diskReadAt;
  String? _root;
  bool _rootRead = false;
  ProcStat? _prevStat;
  (int, DateTime)? _prevRapl;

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
    final battery = await _battery();
    return ResourceSnapshot(
      memTotal: mem.total,
      memUsed: mem.used,
      memDocker: memDocker.clamp(0, mem.used),
      diskTotal: diskTotal,
      diskUsed: diskUsed,
      diskDocker: _diskDocker.clamp(0, diskUsed),
      diskMount: disk?.mount ?? '/',
      at: now,
      cpu: await _cpu(),
      battery: battery,
      power: readRapl == null && readPowerSupplies == null ? null : await _power(battery, now),
    );
  }

  Future<CpuLoad?> _cpu() async {
    final text = await _try(readProcStat);
    final cur = text == null ? null : parseProcStat(text);
    if (cur == null) return null;
    final prev = _prevStat;
    _prevStat = cur;
    return prev == null ? null : cpuLoad(prev.total, cur.total);
  }

  Future<BatteryInfo?> _battery() async {
    final supplies = await _try(readPowerSupplies);
    return supplies == null ? null : batteryFromSupplies(supplies);
  }

  Future<PowerReading> _power(BatteryInfo? battery, DateTime now) async {
    final r = await _try(readRapl);
    double? watts;
    final uj = r?.energyUj;
    if (uj != null) {
      final prev = _prevRapl;
      if (prev != null) {
        watts = raplWatts(prevUj: prev.$1, prevAt: prev.$2, curUj: uj, curAt: now, maxRangeUj: r?.maxRangeUj);
      }
      _prevRapl = (uj, now);
    }
    return pickPower(battery: battery, raplW: watts, raplExists: r?.exists ?? false);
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
      _log.fine('read failed: $e');
      return null;
    }
  }
}

/// The uevent of every supply under [root].
Future<Map<String, Map<String, String>>> readSysPowerSupplies({
  String root = '/sys/class/power_supply',
}) async {
  final dir = Directory(root);
  if (!dir.existsSync()) return const {};
  final out = <String, Map<String, String>>{};
  for (final d in dir.listSync()) {
    final f = File('${d.path}/uevent');
    try {
      out[d.uri.pathSegments.lastWhere((s) => s.isNotEmpty)] = parseUevent(await f.readAsString());
    } on FileSystemException {
      continue;
    }
  }
  return out;
}

/// The CPU package counter under [root].
Future<RaplSample> readRaplPackage({String root = '/sys/class/powercap/intel-rapl:0'}) async {
  final dir = Directory(root);
  if (!dir.existsSync()) return (exists: false, energyUj: null, maxRangeUj: null);
  int? read(String name) {
    try {
      return int.tryParse(File('$root/$name').readAsStringSync().trim());
    } on FileSystemException {
      return null;
    }
  }

  return (exists: true, energyUj: read('energy_uj'), maxRangeUj: read('max_energy_range_uj'));
}
