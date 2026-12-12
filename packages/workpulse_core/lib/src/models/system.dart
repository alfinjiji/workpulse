import 'package:meta/meta.dart';

/// Machine RAM and disk, with Docker's share. All values in bytes.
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

  double get memDockerFraction => memTotal == 0 ? 0 : memDocker / memTotal;
  double get memOtherFraction => memTotal == 0 ? 0 : (memUsed - memDocker) / memTotal;
  double get diskDockerFraction => diskTotal == 0 ? 0 : diskDocker / diskTotal;
  double get diskOtherFraction => diskTotal == 0 ? 0 : (diskUsed - diskDocker) / diskTotal;
  double get diskFreeFraction => diskTotal == 0 ? 0 : 1 - diskUsed / diskTotal;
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
