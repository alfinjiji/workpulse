import 'package:meta/meta.dart';

/// RAM from `/proc/meminfo`, in bytes.
@immutable
class MemInfo {
  const MemInfo({required this.total, required this.available});
  final int total;
  final int available;

  /// What apps hold: total minus `MemAvailable` (page cache that the kernel
  /// can drop does not count, like `free`'s "used").
  int get used => total - available;
}

/// Parses `/proc/meminfo` (`MemTotal:  16303612 kB` lines). Kernels before
/// 3.14 have no `MemAvailable`; then free + buffers + cache is used.
MemInfo parseMeminfo(String text) {
  final kb = <String, int>{};
  for (final line in text.split('\n')) {
    final colon = line.indexOf(':');
    if (colon <= 0) continue;
    final parts = line.substring(colon + 1).trim().split(RegExp(r'\s+'));
    final value = int.tryParse(parts.first);
    if (value == null) continue;
    final unit = parts.length > 1 ? parts[1].toLowerCase() : '';
    kb[line.substring(0, colon).trim()] = unit == 'kb' ? value : value ~/ 1024;
  }
  final total = kb['MemTotal'] ?? 0;
  final available =
      kb['MemAvailable'] ??
      (kb['MemFree'] ?? 0) + (kb['Buffers'] ?? 0) + (kb['Cached'] ?? 0) + (kb['SReclaimable'] ?? 0);
  final clamped = available.clamp(0, total);
  return MemInfo(total: total * 1024, available: clamped * 1024);
}

/// One filesystem from `df`, in bytes.
@immutable
class DfEntry {
  const DfEntry({required this.size, required this.used, required this.available, required this.mount});
  final int size;
  final int used;
  final int available;
  final String mount;

  /// Free space as a fraction of what users can fill (size minus the root
  /// reserve, like `df`'s Use%).
  double get freeFraction => used + available == 0 ? 1 : available / (used + available);
}

/// Parses `df -P -B1 <paths…>` (POSIX format: header, then
/// `Filesystem 1-blocks Used Available Capacity Mounted-on`).
/// Mount points with spaces are kept whole. For `df -Pk` (busybox has no
/// `-B1`) pass [blockSize] 1024.
List<DfEntry> parseDf(String text, {int blockSize = 1}) {
  final out = <DfEntry>[];
  for (final line in text.split('\n').skip(1)) {
    final cols = line.trim().split(RegExp(r'\s+'));
    if (cols.length < 6) continue;
    final size = int.tryParse(cols[1]), used = int.tryParse(cols[2]), avail = int.tryParse(cols[3]);
    if (size == null || used == null || avail == null) continue;
    out.add(
      DfEntry(
        size: size * blockSize,
        used: used * blockSize,
        available: avail * blockSize,
        mount: cols.sublist(5).join(' '),
      ),
    );
  }
  return out;
}

/// Load averages from `/proc/loadavg` (`0.81 0.50 0.40 1/200 1234`).
@immutable
class LoadAvg {
  const LoadAvg({required this.load1, required this.load5, required this.load15});
  final double load1;
  final double load5;
  final double load15;
}

/// Parses `/proc/loadavg`; null when it doesn't look like one.
LoadAvg? parseLoadavg(String text) {
  final cols = text.trim().split(RegExp(r'\s+'));
  if (cols.length < 3) return null;
  final l1 = double.tryParse(cols[0]), l5 = double.tryParse(cols[1]), l15 = double.tryParse(cols[2]);
  if (l1 == null || l5 == null || l15 == null) return null;
  return LoadAvg(load1: l1, load5: l5, load15: l15);
}

/// Logical CPUs in `/proc/cpuinfo` (one `processor : n` block each); 0 when
/// there are none (e.g. an empty or foreign file).
int parseCpuCount(String cpuinfo) => RegExp(r'^processor\s*:', multiLine: true).allMatches(cpuinfo).length;
