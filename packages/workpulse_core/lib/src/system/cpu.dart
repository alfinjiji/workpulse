import 'package:meta/meta.dart';

import '../models/system.dart';

/// Jiffies from one `cpu` line of `/proc/stat`.
@immutable
class CpuTimes {
  const CpuTimes({
    this.user = 0,
    this.nice = 0,
    this.system = 0,
    this.idle = 0,
    this.iowait = 0,
    this.irq = 0,
    this.softirq = 0,
    this.steal = 0,
  });
  final int user;
  final int nice;
  final int system;
  final int idle;
  final int iowait;
  final int irq;
  final int softirq;
  final int steal;

  /// Guest time is already counted in user, so it is left out.
  int get total => user + nice + system + idle + iowait + irq + softirq + steal;
  int get idleAll => idle + iowait;
}

/// `/proc/stat`'s CPU lines: the machine, then each logical core.
@immutable
class ProcStat {
  const ProcStat({required this.total, this.cores = const []});
  final CpuTimes total;
  final List<CpuTimes> cores;
}

/// Parses `/proc/stat`; null when there is no `cpu` line.
ProcStat? parseProcStat(String text) {
  CpuTimes? total;
  final cores = <int, CpuTimes>{};
  for (final line in text.split('\n')) {
    if (!line.startsWith('cpu')) continue;
    final cols = line.trim().split(RegExp(r'\s+'));
    if (cols.length < 5) continue;
    int at(int i) => i < cols.length ? int.tryParse(cols[i]) ?? 0 : 0;
    final t = CpuTimes(
      user: at(1),
      nice: at(2),
      system: at(3),
      idle: at(4),
      iowait: at(5),
      irq: at(6),
      softirq: at(7),
      steal: at(8),
    );
    if (cols[0] == 'cpu') {
      total = t;
    } else {
      final n = int.tryParse(cols[0].substring(3));
      if (n != null) cores[n] = t;
    }
  }
  if (total == null) return null;
  final keys = cores.keys.toList()..sort();
  return ProcStat(total: total, cores: [for (final k in keys) cores[k]!]);
}

/// The load between two readings of the same CPU line; null when no time
/// passed (or the counters went backwards, e.g. a CPU came back online).
CpuLoad? cpuLoad(CpuTimes prev, CpuTimes cur) {
  final dt = cur.total - prev.total;
  if (dt <= 0) return null;
  double part(int a, int b) => ((a - b) / dt).clamp(0.0, 1.0);
  final idle = part(cur.idleAll, prev.idleAll);
  return CpuLoad(
    total: (1 - idle).clamp(0.0, 1.0),
    user: part(cur.user + cur.nice, prev.user + prev.nice),
    system: part(cur.system + cur.irq + cur.softirq, prev.system + prev.irq + prev.softirq),
    iowait: part(cur.iowait, prev.iowait),
  );
}

/// Per-core loads between two `/proc/stat` readings (cores that appeared
/// or went offline in between count as 0).
List<double> coreLoads(ProcStat prev, ProcStat cur) => [
  for (var i = 0; i < cur.cores.length; i++)
    i < prev.cores.length ? cpuLoad(prev.cores[i], cur.cores[i])?.total ?? 0 : 0,
];

/// One process from `/proc/<pid>/stat`.
@immutable
class PidStat {
  const PidStat({required this.pid, required this.comm, required this.ticks, required this.rssPages});
  final int pid;
  final String comm;

  /// utime + stime, in clock ticks.
  final int ticks;
  final int rssPages;
}

/// Parses `/proc/<pid>/stat`. The name sits in parentheses and may itself
/// hold spaces and parentheses, so the fields after the last `)` are used.
PidStat? parsePidStat(String text) {
  final open = text.indexOf('('), close = text.lastIndexOf(')');
  if (open < 0 || close < open) return null;
  final pid = int.tryParse(text.substring(0, open).trim());
  if (pid == null) return null;
  final rest = text.substring(close + 1).trim().split(RegExp(r'\s+'));
  // rest[0] is field 3 (state); utime = 14, stime = 15, rss = 24.
  int f(int field) => field - 3 < rest.length ? int.tryParse(rest[field - 3]) ?? 0 : 0;
  return PidStat(pid: pid, comm: text.substring(open + 1, close), ticks: f(14) + f(15), rssPages: f(24));
}

/// The Docker container id in `/proc/<pid>/cgroup`, or null. Matches cgroup
/// v2 (`0::/system.slice/docker-<id>.scope`) and v1 (`…:/docker/<id>`).
String? containerIdFromCgroup(String text) {
  final m = RegExp(r'(?:docker[-/]|/docker/)([0-9a-f]{64})').firstMatch(text);
  return m?.group(1);
}

/// CPU share (all cores = 100%) of each process between two readings, for
/// [elapsedTicks] of wall time in clock ticks across [cores] cores. Processes
/// new since the last reading are left out (no baseline yet).
Map<int, double> processCpuPercent(
  Map<int, int> prevTicks,
  Map<int, int> curTicks, {
  required double elapsedTicks,
  required int cores,
}) {
  final out = <int, double>{};
  if (elapsedTicks <= 0 || cores <= 0) return out;
  for (final e in curTicks.entries) {
    final before = prevTicks[e.key];
    if (before == null) continue;
    final d = e.value - before;
    out[e.key] = d <= 0 ? 0 : (d / (elapsedTicks * cores) * 100).clamp(0, 100).toDouble();
  }
  return out;
}

/// Seconds since boot from `/proc/uptime` (`3500.12 13000.40`).
Duration? parseUptime(String text) {
  final s = double.tryParse(text.trim().split(RegExp(r'\s+')).first);
  return s == null ? null : Duration(milliseconds: (s * 1000).round());
}

/// The temperature to show from hwmon sensors: the CPU package sensor of a
/// known CPU driver (coretemp's "Package id 0", k10temp's "Tctl"), else the
/// hottest CPU sensor, else the hottest of [fallback] (thermal zones).
/// [sensors] maps a driver name (`hwmon*/name`) to (label, °C) pairs.
double? pickCpuTemp(Map<String, List<(String, double)>> sensors, {List<double> fallback = const []}) {
  const cpuDrivers = ['coretemp', 'k10temp', 'zenpower', 'cpu_thermal', 'k8temp'];
  final cpu = [
    for (final e in sensors.entries)
      if (cpuDrivers.contains(e.key)) ...e.value,
  ];
  for (final (label, c) in cpu) {
    final l = label.toLowerCase();
    if (l.startsWith('package') || l == 'tctl' || l == 'tdie') return c;
  }
  if (cpu.isNotEmpty) return cpu.map((e) => e.$2).reduce((a, b) => a > b ? a : b);
  final valid = fallback.where((c) => c > 0 && c < 150);
  return valid.isEmpty ? null : valid.reduce((a, b) => a > b ? a : b);
}
