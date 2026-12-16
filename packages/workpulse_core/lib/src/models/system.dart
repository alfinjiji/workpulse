import 'package:meta/meta.dart';

/// Machine RAM and disk, with Docker's share (bytes), plus the cheap
/// always-on readings: CPU load, battery and power draw. Each of the last
/// three is null when this machine can't report it.
@immutable
class ResourceSnapshot {
  const ResourceSnapshot({
    required this.memTotal,
    required this.memUsed,
    required this.memDocker,
    required this.diskTotal,
    required this.diskUsed,
    required this.diskDocker,
    required this.at,
    this.diskMount = '/',
    this.cpu,
    this.battery,
    this.power,
  });
  final int memTotal;
  final int memUsed;
  final int memDocker;
  final int diskTotal;
  final int diskUsed;
  final int diskDocker;
  final DateTime at;

  /// The filesystem the disk figures are for (the one holding Docker's data).
  final String diskMount;

  /// CPU load since the previous sample; null on the first one.
  final CpuLoad? cpu;

  /// Null on a machine without a battery.
  final BatteryInfo? battery;

  /// Null when power was not read at all (see [PowerReading.source] for
  /// "read, but not available").
  final PowerReading? power;

  double? get cpuPercent => cpu == null ? null : cpu!.total * 100;

  double get memDockerFraction => memTotal == 0 ? 0 : memDocker / memTotal;
  double get memOtherFraction => memTotal == 0 ? 0 : (memUsed - memDocker) / memTotal;
  double get diskDockerFraction => diskTotal == 0 ? 0 : diskDocker / diskTotal;
  double get diskOtherFraction => diskTotal == 0 ? 0 : (diskUsed - diskDocker) / diskTotal;
  double get diskFreeFraction => diskTotal == 0 ? 0 : 1 - diskUsed / diskTotal;
}

/// CPU time spent between two samples, as fractions (0–1) of all time.
@immutable
class CpuLoad {
  const CpuLoad({required this.total, this.user = 0, this.system = 0, this.iowait = 0});
  final double total;
  final double user;
  final double system;
  final double iowait;

  @override
  bool operator ==(Object other) =>
      other is CpuLoad &&
      other.total == total &&
      other.user == user &&
      other.system == system &&
      other.iowait == iowait;

  @override
  int get hashCode => Object.hash(total, user, system, iowait);

  @override
  String toString() => 'CpuLoad(${(total * 100).toStringAsFixed(1)}%)';
}

enum BatteryStatus { charging, discharging, full, notCharging, unknown }

/// One battery (`/sys/class/power_supply/BAT0`). Energy in Wh, power in W.
@immutable
class BatteryCell {
  const BatteryCell({
    required this.name,
    required this.percent,
    this.status = BatteryStatus.unknown,
    this.energyNowWh,
    this.energyFullWh,
    this.energyDesignWh,
    this.powerW,
    this.cycles,
    this.model,
    this.manufacturer,
    this.technology,
  });
  final String name;
  final int percent;
  final BatteryStatus status;
  final double? energyNowWh;
  final double? energyFullWh;
  final double? energyDesignWh;
  final double? powerW;
  final int? cycles;
  final String? model;
  final String? manufacturer;
  final String? technology;

  /// Full charge capacity against design capacity (0–100), or null when the
  /// firmware doesn't report both.
  double? get healthPercent {
    final full = energyFullWh, design = energyDesignWh;
    if (full == null || design == null || design <= 0) return null;
    return (full / design * 100).clamp(0, 100).toDouble();
  }
}

/// All batteries together (most laptops have one; some ThinkPads two).
@immutable
class BatteryInfo {
  const BatteryInfo(this.cells);
  final List<BatteryCell> cells;

  /// Energy-weighted charge when energies are known, else the average.
  int get percent {
    if (cells.isEmpty) return 0;
    final now = cells.map((c) => c.energyNowWh);
    final full = cells.map((c) => c.energyFullWh);
    if (now.every((e) => e != null) && full.every((e) => e != null)) {
      final f = full.fold<double>(0, (a, b) => a + b!);
      if (f > 0) return (now.fold<double>(0, (a, b) => a + b!) / f * 100).round().clamp(0, 100);
    }
    return (cells.fold<int>(0, (a, c) => a + c.percent) / cells.length).round();
  }

  /// Discharging if any battery is; charging if any is; else full when all are.
  BatteryStatus get status {
    final s = cells.map((c) => c.status).toSet();
    if (s.contains(BatteryStatus.discharging)) return BatteryStatus.discharging;
    if (s.contains(BatteryStatus.charging)) return BatteryStatus.charging;
    if (s.isNotEmpty && s.every((x) => x == BatteryStatus.full)) return BatteryStatus.full;
    if (s.contains(BatteryStatus.notCharging)) return BatteryStatus.notCharging;
    return s.contains(BatteryStatus.full) ? BatteryStatus.full : BatteryStatus.unknown;
  }

  bool get discharging => status == BatteryStatus.discharging;

  /// Sum of what the batteries report, or null when none does.
  double? get powerW {
    final w = cells.map((c) => c.powerW).whereType<double>();
    return w.isEmpty ? null : w.fold<double>(0, (a, b) => a + b);
  }

  double? get energyNowWh => _sum((c) => c.energyNowWh);
  double? get energyFullWh => _sum((c) => c.energyFullWh);
  double? get energyDesignWh => _sum((c) => c.energyDesignWh);

  double? _sum(double? Function(BatteryCell) f) {
    final v = cells.map(f);
    if (v.isEmpty || v.any((e) => e == null)) return null;
    return v.fold<double>(0, (a, b) => a + b!);
  }

  double? get healthPercent {
    final full = energyFullWh, design = energyDesignWh;
    if (full == null || design == null || design <= 0) return null;
    return (full / design * 100).clamp(0, 100).toDouble();
  }

  /// Time to empty while discharging, or to full while charging, from the
  /// current power draw. Null when it can't be worked out.
  Duration? get timeLeft {
    final w = powerW, now = energyNowWh, full = energyFullWh;
    if (w == null || w < 0.5 || now == null) return null;
    final hours = switch (status) {
      BatteryStatus.discharging => now / w,
      BatteryStatus.charging when full != null => (full - now).clamp(0, full) / w,
      _ => null,
    };
    if (hours == null || hours > 72) return null;
    return Duration(seconds: (hours * 3600).round());
  }
}

/// Where a power figure comes from.
enum PowerSource {
  /// The battery's discharge rate: the whole machine.
  battery,

  /// The CPU package counter (Intel/AMD RAPL): CPU only.
  rapl,

  /// Nothing can be read; see [PowerReading.unavailable].
  none,
}

/// Why there is no power figure.
enum PowerUnavailable {
  /// Plugged in, and no CPU counter to read instead.
  onAc,

  /// No battery and no CPU counter on this machine.
  noSensor,

  /// The CPU counter exists but only root can read it (kernel default since
  /// 2020, CVE-2020-8694).
  raplLocked,
}

/// The best power figure this machine gives, labelled with its source.
@immutable
class PowerReading {
  const PowerReading({required this.source, this.watts, this.cpuWatts, this.unavailable});

  const PowerReading.none(PowerUnavailable reason, {bool raplLocked = false})
    : source = PowerSource.none,
      watts = null,
      cpuWatts = null,
      unavailable = raplLocked ? PowerUnavailable.raplLocked : reason;

  final PowerSource source;

  /// The headline figure (whole machine on battery, else CPU package).
  final double? watts;

  /// The CPU package figure when RAPL is readable (also on battery).
  final double? cpuWatts;
  final PowerUnavailable? unavailable;

  bool get available => watts != null;
}

/// A process, for the CPU tab and Overview.
@immutable
class ProcessUsage {
  const ProcessUsage({
    required this.pid,
    required this.name,
    required this.cpuPercent,
    required this.rssBytes,
    this.containerId,
    this.project,
  });
  final int pid;
  final String name;

  /// Share of one whole machine (all cores = 100%).
  final double cpuPercent;
  final int rssBytes;

  /// The Docker container it runs in, if any.
  final String? containerId;

  /// The compose project of that container.
  final String? project;
}

/// One mounted filesystem.
@immutable
class MountUsage {
  const MountUsage({
    required this.device,
    required this.mount,
    required this.fstype,
    required this.total,
    required this.used,
    required this.free,
  });
  final String device;
  final String mount;
  final String fstype;

  /// Space users can fill (used + free, like `df`'s Use%).
  final int total;
  final int used;
  final int free;

  double get freeFraction => total <= 0 ? 1 : free / total;
}

/// The detailed readings, read only while the System page is open.
@immutable
class SystemDetails {
  const SystemDetails({
    required this.at,
    this.cores = const [],
    this.mhzAvg,
    this.mhzMax,
    this.tempC,
    this.load1,
    this.load5,
    this.load15,
    this.uptime,
    this.processes = const [],
    this.mounts = const [],
  });
  final DateTime at;

  /// Load per logical core (0–1); empty on the first sample.
  final List<double> cores;
  final double? mhzAvg;
  final double? mhzMax;

  /// CPU package (or hottest CPU sensor) temperature.
  final double? tempC;
  final double? load1;
  final double? load5;
  final double? load15;
  final Duration? uptime;

  /// Busiest first.
  final List<ProcessUsage> processes;
  final List<MountUsage> mounts;
}

/// How the process list is grouped.
enum ProcessGrouping { app, project, none }

/// Processes added up under one label.
@immutable
class ProcessGroup {
  const ProcessGroup({
    required this.label,
    required this.count,
    required this.cpuPercent,
    required this.rssBytes,
    this.project,
  });
  final String label;
  final int count;
  final double cpuPercent;
  final int rssBytes;

  /// Set when the group is a Docker compose project.
  final String? project;
}

/// Adds [processes] up by app name or by Docker project, busiest first.
/// With [ProcessGrouping.project], processes outside Docker keep their app
/// grouping.
List<ProcessGroup> groupProcesses(List<ProcessUsage> processes, ProcessGrouping by) {
  if (by == ProcessGrouping.none) {
    return [
      for (final p in [...processes]..sort((a, b) => b.cpuPercent.compareTo(a.cpuPercent)))
        ProcessGroup(
          label: p.name,
          count: 1,
          cpuPercent: p.cpuPercent,
          rssBytes: p.rssBytes,
          project: p.project,
        ),
    ];
  }
  final groups = <String, (int, double, int, String?)>{};
  for (final p in processes) {
    final project = by == ProcessGrouping.project ? p.project : null;
    final key = project != null ? 'docker:$project' : p.name;
    final g = groups[key] ?? (0, 0.0, 0, project);
    groups[key] = (g.$1 + 1, g.$2 + p.cpuPercent, g.$3 + p.rssBytes, project);
  }
  return [
    for (final e in groups.entries)
      ProcessGroup(
        label: e.value.$4 != null ? '${e.value.$4} · Docker' : e.key,
        count: e.value.$1,
        cpuPercent: e.value.$2,
        rssBytes: e.value.$3,
        project: e.value.$4,
      ),
  ]..sort((a, b) => b.cpuPercent.compareTo(a.cpuPercent));
}

/// `14.2 W`, `850 mW`.
String formatWatts(double w) => w < 1 ? '${(w * 1000).round()} mW' : '${w.toStringAsFixed(1)} W';

/// `3 h 10 m`, `45 m`.
String formatHoursMinutes(Duration d) {
  final m = d.inMinutes;
  if (m < 60) return '$m m';
  return '${m ~/ 60} h ${(m % 60).toString().padLeft(2, '0')} m';
}

/// Formats bytes as e.g. `9.8 GB`.
String formatBytes(int bytes, {int decimals = 1}) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = unit == 0 ? value.toStringAsFixed(0) : value.toStringAsFixed(decimals);
  return '$text ${units[unit]}';
}

/// A compact elapsed time: `21s`, `1m 05s`, `2h 03m`, then `4d 1h` from one
/// day on. Never negative.
String formatElapsed(Duration d) {
  final s = d.isNegative ? 0 : d.inSeconds;
  String two(int n) => n.toString().padLeft(2, '0');
  if (s < 60) return '${s}s';
  if (s < 3600) return '${s ~/ 60}m ${two(s % 60)}s';
  if (s < 86400) return '${s ~/ 3600}h ${two(s % 3600 ~/ 60)}m';
  final h = s % 86400 ~/ 3600;
  return h == 0 ? '${s ~/ 86400}d' : '${s ~/ 86400}d ${h}h';
}

/// The same time spelled out, for a tooltip: `1 day 2 hours 47 minutes`,
/// `5 minutes 3 seconds`, `21 seconds`. Seconds are left out from one hour on.
String formatElapsedLong(Duration d) {
  final s = d.isNegative ? 0 : d.inSeconds;
  String unit(int n, String name) => '$n $name${n == 1 ? '' : 's'}';
  final days = s ~/ 86400, hours = s % 86400 ~/ 3600, minutes = s % 3600 ~/ 60, seconds = s % 60;
  final parts = [
    if (days > 0) unit(days, 'day'),
    if (hours > 0) unit(hours, 'hour'),
    if (minutes > 0) unit(minutes, 'minute'),
    if (s < 3600 && (seconds > 0 || s < 60)) unit(seconds, 'second'),
  ];
  return parts.join(' ');
}

/// `just now`, `4m ago`, `2h ago`, `3d ago`, then a date.
String formatRelative(DateTime time, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(time);
  if (d.inSeconds < 45) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes < 1 ? 1 : d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  if (d.inDays < 30) return '${d.inDays}d ago';
  final t = time.toLocal();
  return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}
