import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/sync/drive_app_file.dart';

/// The synced settings file in Drive's `appDataFolder`.
class DriveConfigRemote implements ConfigSyncRemote {
  DriveConfigRemote(Future<http.Client> Function() client)
    : _file = DriveAppDataFile(client, name: fileName, label: 'settings sync');

  static const fileName = 'workpulse-config.json';
  final DriveAppDataFile _file;
  var _justWrote = false;

  @override
  Future<String?> read() {
    // Looked up each time (two devices may have created one at once), except
    // when checking a write: Drive's list can lag behind a new file.
    if (!_justWrote) _file.forget();
    _justWrote = false;
    return _file.read();
  }

  @override
  Future<void> write(String text) async {
    await _file.write(text);
    _justWrote = true;
  }
}

/// Runs [ConfigSync] when the vault unlocks, a few seconds after a local
/// edit, every few minutes, and on demand.
class ConfigSyncScheduler {
  ConfigSyncScheduler(
    this._sync, {
    required Stream<void> localChanges,
    required Stream<bool> vaultUnlocked,
    this.debounce = const Duration(seconds: 5),
    this.every = const Duration(minutes: 5),
  }) {
    _subs = [
      localChanges.listen((_) {
        _debounce?.cancel();
        _debounce = Timer(debounce, () => unawaited(syncNow()));
      }),
      // Also on lock, so the status says what is waiting.
      vaultUnlocked.listen((_) => unawaited(syncNow())),
    ];
    _periodic = Timer.periodic(every, (_) => unawaited(syncNow()));
  }

  final ConfigSync _sync;
  final Duration debounce;
  final Duration every;
  late final List<StreamSubscription<Object?>> _subs;
  late final Timer _periodic;
  Timer? _debounce;
  final status = ValueStream<ConfigSyncStatus>(const ConfigSyncing());
  DateTime? _last;
  Future<void>? _running;
  var _again = false;
  var _disposed = false;

  /// Completes once everything changed before the call has been tried.
  Future<void> syncNow() {
    if (_running != null) _again = true;
    return _running ??= _run().whenComplete(() => _running = null);
  }

  Future<void> _run() async {
    do {
      _again = false;
      if (_disposed) return;
      status.value = ConfigSyncing(last: _last);
      final result = await _sync.sync();
      if (_disposed) return;
      status.value = switch (result) {
        ConfigSynced(:final at, :final warning) => ConfigSynced(_last = at, warning: warning),
        ConfigSyncFailed(:final message) => ConfigSyncFailed(message, last: _last),
        _ => result,
      };
    } while (_again);
  }

  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _periodic.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
  }
}
