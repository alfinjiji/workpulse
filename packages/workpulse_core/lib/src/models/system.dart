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
