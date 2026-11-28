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
  });
  final int memTotal;
  final int memUsed;
  final int memDocker;
  final int diskTotal;
  final int diskUsed;
  final int diskDocker;
  final DateTime at;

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
