import 'dart:math' as math;

import 'package:meta/meta.dart';

/// How a runner host decides how many jobs it runs at once (config.json →
/// `capacity.slotsMode`).
enum SlotsMode {
  /// Exactly the configured slots, or [CapacityConfig.slots] when set.
  fixed,

  /// From the hardware: see [autoSlots].
  auto,
}

/// The `capacity` block of a runner host's config.json (schema 2): slot
/// sizing, the per-job resource budget and the live-load gate thresholds.
///
/// Every key is optional; missing keys take the defaults below and unknown
/// keys are ignored. Sizes are in GiB (like `free -g` / `df -h`).
@immutable
class CapacityConfig {
  const CapacityConfig({
    this.slotsMode = SlotsMode.fixed,
    this.slots,
    this.cpuPerJob = 2,
    this.ramPerJobGb = 4,
    this.reserveCpu = 1,
    this.reserveRamGb = 2,
    this.loadFactor = 0.8,
    this.maxMemoryUsedPercent = 85,
    this.minDiskFreeGb = 15,
  });

  final SlotsMode slotsMode;

  /// Host-wide slot count in [SlotsMode.fixed]; null = every configured slot.
  final int? slots;

  /// Per-job budget: cores and GiB a job may use (also the `--cpus` /
  /// `--memory` limits of its runner and dind containers).
  final double cpuPerJob;
  final double ramPerJobGb;

  /// Cores and GiB kept for the host itself.
  final double reserveCpu;
  final double reserveRamGb;

  /// Gate closes while the 1-minute load average is at least
  /// `loadFactor × cores`.
  final double loadFactor;

  /// Gate closes while used RAM (total minus available) is at least this.
  final double maxMemoryUsedPercent;

  /// Gate closes while free space on the Docker data root is at or below this.
  final double minDiskFreeGb;

  /// Parses the `capacity` object. Missing keys default, unknown keys are
  /// ignored; a present key with the wrong type or an out-of-range value
  /// throws a [FormatException] naming it.
  factory CapacityConfig.fromJson(Map<String, Object?> j) {
    const d = CapacityConfig();
    final modeRaw = j['slotsMode'];
    final SlotsMode mode;
    if (modeRaw == null) {
      mode = d.slotsMode;
    } else {
      mode = SlotsMode.values.firstWhere(
        (m) => m.name == modeRaw,
        orElse: () => throw FormatException('capacity.slotsMode must be "fixed" or "auto", got $modeRaw'),
      );
    }
    final slotsRaw = j['slots'];
    if (slotsRaw != null && (slotsRaw is! int || slotsRaw < 1)) {
      throw FormatException('capacity.slots must be an integer >= 1, got $slotsRaw');
    }
    double num_(String key, double def, {double min = 0, double? max, bool exclusiveMin = false}) {
      final v = j[key];
      if (v == null) return def;
      if (v is! num || v < min || (exclusiveMin && v == min) || (max != null && v > max)) {
        final range = '${exclusiveMin ? '>' : '>='} $min${max == null ? '' : ' and <= $max'}';
        throw FormatException('capacity.$key must be a number $range, got $v');
      }
      return v.toDouble();
    }

    return CapacityConfig(
      slotsMode: mode,
      slots: slotsRaw as int?,
      cpuPerJob: num_('cpuPerJob', d.cpuPerJob, exclusiveMin: true),
      ramPerJobGb: num_('ramPerJobGb', d.ramPerJobGb, exclusiveMin: true),
      reserveCpu: num_('reserveCpu', d.reserveCpu),
      reserveRamGb: num_('reserveRamGb', d.reserveRamGb),
      loadFactor: num_('loadFactor', d.loadFactor, exclusiveMin: true),
      maxMemoryUsedPercent: num_(
        'maxMemoryUsedPercent',
        d.maxMemoryUsedPercent,
        exclusiveMin: true,
        max: 100,
      ),
      minDiskFreeGb: num_('minDiskFreeGb', d.minDiskFreeGb),
    );
  }

  Map<String, Object?> toJson() => {
    'slotsMode': slotsMode.name,
    'slots': ?slots,
    'cpuPerJob': cpuPerJob,
    'ramPerJobGb': ramPerJobGb,
    'reserveCpu': reserveCpu,
    'reserveRamGb': reserveRamGb,
    'loadFactor': loadFactor,
    'maxMemoryUsedPercent': maxMemoryUsedPercent,
    'minDiskFreeGb': minDiskFreeGb,
  };

  /// Concurrent jobs the host runs; null = no host-wide cap (every configured
  /// slot). [SlotsMode.fixed] with [slots] wins over the hardware.
  int? slotLimit({required int cores, required double ramGb}) => switch (slotsMode) {
    SlotsMode.fixed => slots,
    SlotsMode.auto => autoSlots(cores: cores, ramGb: ramGb, config: this),
  };

  /// Per-job `--cpus`, capped at the host's [cores] (Docker rejects more).
  double jobCpus(int cores) => cores > 0 ? math.min(cpuPerJob, cores.toDouble()) : cpuPerJob;

  /// Per-job `--memory` in MiB.
  int get jobMemoryMb => (ramPerJobGb * 1024).round();
}

/// `max(1, floor(min((cores − reserveCpu) ÷ cpuPerJob, (ramGb − reserveRamGb) ÷ ramPerJobGb)))`.
int autoSlots({required int cores, required double ramGb, CapacityConfig config = const CapacityConfig()}) {
  final byCpu = (cores - config.reserveCpu) / config.cpuPerJob;
  final byRam = (ramGb - config.reserveRamGb) / config.ramPerJobGb;
  final n = math.min(byCpu, byRam);
  if (n.isNaN || n < 1) return 1;
  return n.floor();
}

/// Live host load the gate looks at; null values are unknown and never close
/// the gate.
@immutable
class LoadSample {
  const LoadSample({this.load1, this.memoryUsedPercent, this.diskFreeGb});
  final double? load1;
  final double? memoryUsedPercent;
  final double? diskFreeGb;
}

/// Why a host with [cores] must not start new jobs under [load], or null when
/// it may. Several reasons are joined with `; `.
String? gateReason({required int cores, required LoadSample load, required CapacityConfig config}) {
  final reasons = <String>[
    if (load.load1 case final l? when cores > 0 && l >= config.loadFactor * cores)
      'load ${_fmt(l)} >= ${_fmt(config.loadFactor * cores)} (${_fmt(config.loadFactor)} x $cores cores)',
    if (load.memoryUsedPercent case final m? when m >= config.maxMemoryUsedPercent)
      'memory ${_fmt(m)}% >= ${_fmt(config.maxMemoryUsedPercent)}%',
    if (load.diskFreeGb case final f? when f <= config.minDiskFreeGb)
      'disk free ${_fmt(f)} GB <= ${_fmt(config.minDiskFreeGb)} GB',
  ];
  return reasons.isEmpty ? null : reasons.join('; ');
}

/// Whether [gateReason] includes the disk threshold (triggers cleanup).
bool diskBelowThreshold(LoadSample load, CapacityConfig config) =>
    load.diskFreeGb != null && load.diskFreeGb! <= config.minDiskFreeGb;

String _fmt(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
