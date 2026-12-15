import '../models/system.dart';

/// Parses a `/sys/class/power_supply/*/uevent` file
/// (`POWER_SUPPLY_CAPACITY=78` lines) into `capacity: 78`, keys lower-cased
/// without the prefix, like the per-attribute files next to it.
Map<String, String> parseUevent(String text) {
  final out = <String, String>{};
  for (final line in text.split('\n')) {
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    var key = line.substring(0, eq).trim();
    if (key.startsWith('POWER_SUPPLY_')) key = key.substring('POWER_SUPPLY_'.length);
    out[key.toLowerCase()] = line.substring(eq + 1).trim();
  }
  return out;
}

/// A battery from its uevent values, or null when [values] is not a
/// battery (mains adapters, USB peripherals with `scope=Device`).
///
/// Firmware reports either energy (`energy_*`, µWh) or charge (`charge_*`,
/// µAh); charge is turned into energy with the design voltage (or the
/// current one). Power is `power_now` (µW) or `current_now` × `voltage_now`.
BatteryCell? batteryFromUevent(String name, Map<String, String> values) {
  if (values['type'] != 'Battery') return null;
  if (values['scope']?.toLowerCase() == 'device') return null;
  if (values['present'] == '0') return null;
  int? num(String k) => int.tryParse(values[k] ?? '');
  final voltMicro = num('voltage_min_design') ?? num('voltage_now');
  final voltNow = num('voltage_now') ?? voltMicro;
  double? wh(String key) {
    final e = num('energy_$key');
    if (e != null) return e / 1e6;
    final c = num('charge_$key');
    if (c != null && voltMicro != null) return c / 1e6 * voltMicro / 1e6;
    return null;
  }

  final now = wh('now'), full = wh('full'), design = wh('full_design');
  var percent = num('capacity');
  if (percent == null && now != null && full != null && full > 0) percent = (now / full * 100).round();
  if (percent == null) return null;

  double? power;
  final p = num('power_now');
  final i = num('current_now');
  if (p != null) {
    power = p.abs() / 1e6;
  } else if (i != null && voltNow != null) {
    power = i.abs() / 1e6 * voltNow / 1e6;
  }
  final status = switch (values['status']?.toLowerCase()) {
    'charging' => BatteryStatus.charging,
    'discharging' => BatteryStatus.discharging,
    'full' => BatteryStatus.full,
    'not charging' => BatteryStatus.notCharging,
    _ => BatteryStatus.unknown,
  };
  final cycles = num('cycle_count');
  String? text(String k) {
    final v = values[k]?.trim();
    return v == null || v.isEmpty ? null : v;
  }

  return BatteryCell(
    name: name,
    percent: percent.clamp(0, 100),
    status: status,
    energyNowWh: now,
    energyFullWh: full,
    energyDesignWh: design,
    powerW: power == 0 && status != BatteryStatus.discharging ? null : power,
    cycles: cycles == null || cycles <= 0 ? null : cycles,
    model: text('model_name'),
    manufacturer: text('manufacturer'),
    technology: text('technology'),
  );
}

/// True when [values] is a mains adapter (or USB-C supply) that is plugged in.
bool isMainsOnline(Map<String, String> values) {
  final type = values['type'];
  return (type == 'Mains' || type == 'USB' || type == 'USB_C' || type == 'USB_PD') && values['online'] == '1';
}

/// Every battery among the uevents of `/sys/class/power_supply/*`, or null
/// when there is none.
BatteryInfo? batteryFromSupplies(Map<String, Map<String, String>> supplies) {
  final cells = [
    for (final e in (supplies.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
      ?batteryFromUevent(e.key, e.value),
  ];
  return cells.isEmpty ? null : BatteryInfo(cells);
}

/// Watts between two readings of a RAPL `energy_uj` counter, which wraps
/// at [maxRangeUj]. Null when no time passed.
double? raplWatts({
  required int prevUj,
  required DateTime prevAt,
  required int curUj,
  required DateTime curAt,
  int? maxRangeUj,
}) {
  final seconds = curAt.difference(prevAt).inMicroseconds / 1e6;
  if (seconds <= 0) return null;
  var delta = curUj - prevUj;
  if (delta < 0) {
    if (maxRangeUj == null || maxRangeUj <= 0) return null;
    delta += maxRangeUj;
  }
  return delta / 1e6 / seconds;
}

/// Picks the headline power figure: the battery while discharging (the
/// whole machine), else the CPU package; else why there is none.
PowerReading pickPower({BatteryInfo? battery, double? raplW, bool raplExists = false}) {
  final batteryW = battery != null && battery.discharging ? battery.powerW : null;
  if (batteryW != null) return PowerReading(source: PowerSource.battery, watts: batteryW, cpuWatts: raplW);
  if (raplW != null) return PowerReading(source: PowerSource.rapl, watts: raplW, cpuWatts: raplW);
  if (raplExists) return const PowerReading.none(PowerUnavailable.raplLocked);
  return PowerReading.none(battery == null ? PowerUnavailable.noSensor : PowerUnavailable.onAc);
}

/// Adds up energy from successive power readings (trapezoids). A gap longer
/// than [maxGap] (sleep, a missed reading) starts a new segment instead of
/// guessing what happened in between.
class EnergyMeter {
  EnergyMeter({this.maxGap = const Duration(minutes: 2)});
  final Duration maxGap;

  double _wh = 0;
  double? _lastW;
  DateTime? _lastAt;

  double get wattHours => _wh;

  void add(double? watts, DateTime at) {
    final lastW = _lastW, lastAt = _lastAt;
    if (watts != null && lastW != null && lastAt != null) {
      final d = at.difference(lastAt);
      if (d > Duration.zero && d <= maxGap) _wh += (lastW + watts) / 2 * d.inMicroseconds / 3.6e9;
    }
    _lastW = watts;
    _lastAt = at;
  }

  void reset() {
    _wh = 0;
    _lastW = null;
    _lastAt = null;
  }
}
