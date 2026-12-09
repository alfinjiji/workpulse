import 'package:flutter/foundation.dart' show immutable;
import 'package:workpulse_core/workpulse_core.dart';

/// The load at which a host stops taking new jobs (its gate). The host
/// card draws each resource bar against these.
@immutable
class HostThresholds {
  const HostThresholds({this.loadPerCore = 0.8, this.memoryPercent = 85, this.minDiskFreeGb = 15});

  /// 1-minute load average per CPU.
  final double loadPerCore;

  /// RAM in use, 0–100.
  final double memoryPercent;

  /// Free disk below this closes the gate.
  final double minDiskFreeGb;

  static const defaults = HostThresholds();

  /// The thresholds [status]'s agent gates on. The only place they come
  /// from: once `status.json` carries the agent's `capacity` block, read it
  /// here (falling back to [defaults] for anything it leaves out).
  static HostThresholds of(HostStatus status) => defaults;
}

/// One resource bar on a host card.
@immutable
class ResourceReading {
  const ResourceReading({
    required this.label,
    required this.value,
    required this.limit,
    this.fraction,
    this.threshold,
    this.over = false,
  });

  final String label;

  /// e.g. `2.4 load · 8 cores`, or `not reported`.
  final String value;

  /// e.g. `gate at 6.4`.
  final String limit;

  /// How full the bar is (0–1); null: unknown, empty track.
  final double? fraction;

  /// Where the threshold tick sits (0–1); null: no tick.
  final double? threshold;

  /// Past the threshold: the bar turns red.
  final bool over;
}

String _num(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

/// The CPU, RAM and disk bars for [status], against [t].
List<ResourceReading> resourceReadings(HostStatus status, HostThresholds t) {
  final cap = status.capability;
  final load = status.load;
  final cores = cap.cpus;
  final cpuLimit = cores * t.loadPerCore;
  final cpu = switch (load.load1) {
    final l? when cores > 0 => ResourceReading(
      label: 'CPU',
      value: 'load ${_num(l)} · $cores cores',
      limit: 'gate at ${_num(cpuLimit)}',
      fraction: (l / cores).clamp(0, 1).toDouble(),
      threshold: t.loadPerCore.clamp(0, 1).toDouble(),
      over: l > cpuLimit,
    ),
    _ => ResourceReading(label: 'CPU', value: 'not reported', limit: 'gate at ${_num(t.loadPerCore)}×cores'),
  };
  final ram = switch (load.memoryUsedPercent) {
    final m? => ResourceReading(
      label: 'RAM',
      value: ['${m.round()}% used', if (cap.memoryMb > 0) 'of ${(cap.memoryMb / 1024).round()} GB'].join(' '),
      limit: 'gate at ${_num(t.memoryPercent)}%',
      fraction: (m / 100).clamp(0, 1).toDouble(),
      threshold: (t.memoryPercent / 100).clamp(0, 1).toDouble(),
      over: m > t.memoryPercent,
    ),
    _ => ResourceReading(label: 'RAM', value: 'not reported', limit: 'gate at ${_num(t.memoryPercent)}%'),
  };
  final total = cap.diskTotalGb;
  final disk = switch (load.diskFreeGb) {
    final free? => ResourceReading(
      label: 'Disk',
      value: [
        '${_num(free.roundToDouble())} GB free',
        if (total != null && total > 0) 'of ${_num(total.roundToDouble())} GB',
      ].join(' '),
      limit: 'gate under ${_num(t.minDiskFreeGb)} GB',
      fraction: total != null && total > 0 ? (1 - free / total).clamp(0, 1).toDouble() : null,
      threshold: total != null && total > 0 ? (1 - t.minDiskFreeGb / total).clamp(0, 1).toDouble() : null,
      over: free < t.minDiskFreeGb,
    ),
    _ => ResourceReading(
      label: 'Disk',
      value: 'not reported',
      limit: 'gate under ${_num(t.minDiskFreeGb)} GB',
    ),
  };
  return [cpu, ram, disk];
}
