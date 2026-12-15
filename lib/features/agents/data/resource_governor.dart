import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

/// No new agent step starts with less free memory than this.
const kMinFreeMemory = 1200 * 1024 * 1024;

/// No new agent step starts on battery below this percentage (when the
/// "pause on battery" setting is on).
const kMinBattery = 30;

/// With "pause when CPU busy" on, no new step starts while the CPU has been
/// above [kBusyCpuPercent] for [kBusyCpuWindow].
const kBusyCpuPercent = 90.0;
const kBusyCpuWindow = Duration(minutes: 1);

/// Runs agent commands at low priority: `nice -n 10`, `ionice -c3` (idle IO)
/// and, with `setsid`, in their own process group so a cancel kills the
/// tools they started too. Each part is used only when installed.
class CommandWrapper {
  const CommandWrapper({this.nice = false, this.ionice = false, this.setsid = false});

  static const none = CommandWrapper();

  /// What this machine has.
  factory CommandWrapper.detect([Map<String, String>? env]) {
    final e = env ?? Platform.environment;
    return CommandWrapper(
      nice: findOnPath('nice', e) != null,
      ionice: findOnPath('ionice', e) != null,
      setsid: findOnPath('setsid', e) != null,
    );
  }

  final bool nice;
  final bool ionice;
  final bool setsid;

  /// True when commands get their own process group (kill it with `-pid`).
  bool get ownSession => setsid;

  (String, List<String>) wrap(String executable, List<String> args) {
    final prefix = [
      if (setsid) 'setsid',
      if (nice) ...['nice', '-n', '10'],
      if (ionice) ...['ionice', '-c3'],
    ];
    if (prefix.isEmpty) return (executable, args);
    return (prefix.first, [...prefix.skip(1), executable, ...args]);
  }
}

/// The laptop's battery, from `/sys/class/power_supply`.
typedef BatteryState = ({int percent, bool discharging});

/// The first battery under [root], or null on a machine without one.
Future<BatteryState?> readBattery({String root = '/sys/class/power_supply'}) async {
  try {
    final dir = Directory(root);
    if (!dir.existsSync()) return null;
    for (final d in dir.listSync()) {
      final type = File(p.join(d.path, 'type'));
      if (!type.existsSync() || type.readAsStringSync().trim() != 'Battery') continue;
      final percent = int.tryParse(File(p.join(d.path, 'capacity')).readAsStringSync().trim());
      if (percent == null) continue;
      final status = File(p.join(d.path, 'status'));
      final discharging = status.existsSync() && status.readAsStringSync().trim() == 'Discharging';
      return (percent: percent, discharging: discharging);
    }
  } on FileSystemException {
    return null;
  }
  return null;
}

/// Keeps agents from making the laptop unusable:
/// - at most `agentConcurrency` coding steps at once (others wait their turn);
/// - one heavy job at a time: the repo's checks **or** the local model;
/// - no new step while free memory is below [kMinFreeMemory], the battery
///   is below [kMinBattery] and discharging, or the CPU has been busy for a
///   minute (each behind its setting).
class ResourceGovernor {
  ResourceGovernor({
    required int Function() concurrency,
    required bool Function() pauseLowRam,
    required bool Function() pauseOnBattery,
    bool Function()? pauseHighCpu,
    Stream<ResourceSnapshot>? resources,
    Future<BatteryState?> Function()? battery,
  }) : _concurrency = concurrency,
       _pauseLowRam = pauseLowRam,
       _pauseOnBattery = pauseOnBattery,
       _pauseHighCpu = pauseHighCpu ?? _never,
       _battery = battery ?? readBattery {
    _sub = resources?.listen(_onSnapshot, onError: (Object _) {});
  }

  static bool _never() => false;

  final int Function() _concurrency;
  final bool Function() _pauseLowRam;
  final bool Function() _pauseOnBattery;
  final bool Function() _pauseHighCpu;
  final _cpu = <(DateTime, double)>[];

  void _onSnapshot(ResourceSnapshot s) {
    _last = s;
    final cpu = s.cpuPercent;
    if (cpu == null) return;
    _cpu.add((s.at, cpu));
    // Keep just over one window of samples.
    while (_cpu.length > 2 && s.at.difference(_cpu[1].$1) >= kBusyCpuWindow) {
      _cpu.removeAt(0);
    }
  }

  final Future<BatteryState?> Function() _battery;
  StreamSubscription<ResourceSnapshot>? _sub;
  ResourceSnapshot? _last;

  var _coding = 0;
  final _codingWaiters = Queue<Completer<void>>();
  var _heavyBusy = false;
  final _heavyWaiters = Queue<Completer<void>>();

  /// Coding steps running now / waiting for a slot.
  int get activeCoding => _coding;
  int get waitingCoding => _codingWaiters.length;

  /// True while the checks or the local model run.
  bool get heavyBusy => _heavyBusy;

  /// Why a new step must wait, or null when it may start.
  Future<String?> pauseReason() async {
    final s = _last;
    if (_pauseLowRam() && s != null && s.memTotal > 0 && s.memTotal - s.memUsed < kMinFreeMemory) {
      return 'Paused: less than 1.2 GB of memory free';
    }
    if (_pauseOnBattery()) {
      final snap = s?.battery;
      final b = snap != null ? (percent: snap.percent, discharging: snap.discharging) : await _battery();
      if (b != null && b.discharging && b.percent < kMinBattery) {
        return 'Paused: battery below $kMinBattery%';
      }
    }
    if (_pauseHighCpu() && sustainedAbove(_cpu, kBusyCpuPercent, kBusyCpuWindow)) {
      return 'Paused: CPU above ${kBusyCpuPercent.round()}% for a minute';
    }
    return null;
  }

  /// Waits for a coding slot; call the returned function to give it back.
  Future<void Function()> codingSlot() async {
    if (_coding >= _concurrency().clamp(1, 4)) {
      final c = Completer<void>();
      _codingWaiters.add(c);
      await c.future;
    } else {
      _coding++;
    }
    var released = false;
    return () {
      if (released) return;
      released = true;
      _releaseCoding();
    };
  }

  void _releaseCoding() {
    // Hand the slot straight to the next waiter (the count stays the same)
    // unless the concurrency setting was lowered meanwhile.
    if (_codingWaiters.isNotEmpty && _coding <= _concurrency().clamp(1, 4)) {
      _codingWaiters.removeFirst().complete();
    } else {
      _coding--;
    }
  }

  /// Runs [job] when no other heavy job (checks, local model) is running.
  Future<T> heavy<T>(Future<T> Function() job) async {
    if (_heavyBusy) {
      final c = Completer<void>();
      _heavyWaiters.add(c);
      await c.future;
    }
    _heavyBusy = true;
    try {
      return await job();
    } finally {
      if (_heavyWaiters.isNotEmpty) {
        _heavyWaiters.removeFirst().complete();
      } else {
        _heavyBusy = false;
      }
    }
  }

  void dispose() => unawaited(_sub?.cancel());
}

/// The absolute path of [name] on `PATH` (plus `~/.local/bin` and
/// `~/.claude/local`, where the Claude Code installer puts `claude`), or null.
String? findOnPath(String name, Map<String, String> env) {
  if (name.contains('/')) return File(name).existsSync() ? name : null;
  final home = env['HOME'] ?? '';
  final dirs = [
    ...(env['PATH'] ?? '').split(':').where((d) => d.isNotEmpty),
    if (home.isNotEmpty) ...[p.join(home, '.local', 'bin'), p.join(home, '.claude', 'local')],
  ];
  for (final d in dirs) {
    final f = File(p.join(d, name));
    if (f.existsSync()) return f.path;
  }
  return null;
}
