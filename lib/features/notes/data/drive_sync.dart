import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/sync/drive_app_file.dart';

final _log = Logger('notes-sync');

/// The notes sync file in Drive's hidden `appDataFolder`.
class DriveNotesRemote implements NotesSyncRemote {
  DriveNotesRemote(Future<http.Client> Function() client)
    : _file = DriveAppDataFile(client, name: fileName, label: 'notes sync');

  static const fileName = 'workpulse-notes.json';
  final DriveAppDataFile _file;

  @override
  Future<NotesSyncFile?> read() async {
    final body = await _file.read();
    if (body == null || body.trim().isEmpty) return null;
    try {
      return NotesSyncFile.decode(body);
    } on FormatException catch (e) {
      _log.warning('unreadable sync file, starting over: $e');
      return null;
    }
  }

  @override
  Future<void> write(NotesSyncFile file) => _file.write(file.encode());
}

/// Runs [NotesSync] at start, a few seconds after local edits, every few
/// minutes, and on demand.
class NotesSyncScheduler {
  NotesSyncScheduler(
    this._sync, {
    required Stream<void> localChanges,
    this.debounce = const Duration(seconds: 5),
    this.every = const Duration(minutes: 5),
  }) {
    _changesSub = localChanges.listen((_) {
      _debounce?.cancel();
      _debounce = Timer(debounce, () => unawaited(syncNow()));
    });
    _periodic = Timer.periodic(every, (_) => unawaited(syncNow()));
  }

  final NotesSync _sync;
  final Duration debounce;
  final Duration every;
  late final StreamSubscription<void> _changesSub;
  late final Timer _periodic;
  Timer? _debounce;
  final status = ValueStream<NotesSyncStatus>(const NotesSyncing());
  DateTime? _last;

  Future<void> syncNow() async {
    status.value = NotesSyncing(last: _last);
    try {
      final r = await _sync.sync();
      _last = r.at;
      status.value = NotesSynced(r.at, conflicts: r.conflicts, warning: r.warning);
    } on AppFailure catch (f) {
      status.value = NotesSyncError(f.message, last: _last);
    } on Object catch (e) {
      _log.warning('notes sync failed: $e');
      status.value = NotesSyncError('Sync failed: $e', last: _last);
    }
  }

  void dispose() {
    _debounce?.cancel();
    _periodic.cancel();
    unawaited(_changesSub.cancel());
  }
}
