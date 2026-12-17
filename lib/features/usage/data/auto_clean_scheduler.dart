import 'dart:async';

import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _log = Logger('cleanup');

/// Runs the Safe cleanup group weekly (Settings › System). It never runs a
/// category that needs a password or that you pick by hand. Checked when
/// the app starts and hourly after that, so a run missed while the laptop
/// slept or the app was closed is caught up.
class AutoCleanScheduler {
  AutoCleanScheduler({
    required this.cleaner,
    required this.enabled,
    required this.weekday,
    required this.hour,
    required this.options,
    required this.readLastRun,
    required this.writeLastRun,
    required this.post,
    this.lowBattery,
    this.checkEvery = const Duration(hours: 1),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final DiskCleaner cleaner;
  final bool Function() enabled;
  final int Function() weekday;
  final int Function() hour;
  final CleanupOptions Function() options;
  final Future<DateTime?> Function() readLastRun;
  final Future<void> Function(DateTime at) writeLastRun;
  final Future<void> Function(AppNotification n) post;

  /// True while on battery below the alert threshold: the run waits.
  final bool Function()? lowBattery;
  final Duration checkEvery;
  final DateTime Function() _clock;

  Timer? _timer;
  bool _running = false;

  void start() {
    unawaited(check());
    _timer = Timer.periodic(checkEvery, (_) => unawaited(check()));
  }

  void dispose() => _timer?.cancel();

  /// Cleans when a run is due; returns the bytes freed (null: nothing ran).
  Future<int?> check() async {
    if (_running || !enabled()) return null;
    _running = true;
    try {
      final now = _clock();
      final last = await readLastRun();
      if (last == null) {
        // First start with auto-clean on: start counting from now.
        await writeLastRun(now);
        return null;
      }
      if (!autoCleanDue(lastRun: last, now: now, weekday: weekday(), hour: hour())) return null;
      if (lowBattery?.call() ?? false) return null;
      final o = options();
      final safe = [
        for (final e in await cleaner.estimate(options: o))
          if (e.category.automatic && e.canClean) e,
      ];
      final r = await cleaner.clean(safe, options: o);
      await writeLastRun(now);
      _log.info('auto-clean freed ${r.freed} bytes');
      if (r.freed > 0) await post(autoCleanNotification(r.freed, now));
      return r.freed;
    } on Object catch (e) {
      _log.warning('auto-clean failed: $e');
      return null;
    } finally {
      _running = false;
    }
  }
}
